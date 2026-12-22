//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import SwiftUI

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Moods & Models

enum BookRecommendationMood: String, CaseIterable, Identifiable, Sendable {
    case fromHistory = "from_history"
    case surprise = "surprise"
    case bedtimeLight = "bedtime_light"
    case scifi = "scifi"
    case philosophy = "philosophy"
    case history = "history"
    case unreadShelf = "unread_shelf"

    var id: String { rawValue }
    var localizedTitle: String { NSLocalizedString("public_library_ai_mood_\(rawValue)", comment: "") }

    static func visibleMoods(hasRealHistory: Bool, hasUnreadShelfBooks: Bool) -> [BookRecommendationMood] {
        (hasRealHistory ? [.fromHistory] : [])
            + [.surprise, .bedtimeLight, .scifi, .philosophy, .history]
            + (hasUnreadShelfBooks ? [.unreadShelf] : [])
    }
}

struct ReaderHistoryEntry: Equatable, Sendable {
    let title: String
    let author: String?
    let progression: Double
    let readingSeconds: Int
    var isFinished: Bool { progression >= 0.90 }
}

struct ReaderHistoryProfile: Equatable, Sendable {
    let books: [ReaderHistoryEntry]
    let highlightSnippets: [String]
    var hasRealHistory: Bool { !books.isEmpty || !highlightSnippets.isEmpty }
    static let empty = ReaderHistoryProfile(books: [], highlightSnippets: [])

    static func build(
        localBooks: [Book],
        dailyStats: [DailyReadingStat],
        highlightSnippets: [String] = []
    ) -> ReaderHistoryProfile {
        let secondsByID = Dictionary(
            uniqueKeysWithValues: ReadingPeriod.reading(since: .distantPast, in: dailyStats).books.map { ($0.id, $0.seconds) }
        )
        let entries = localBooks
            .filter { !OnboardingSamplePublication.isSampleBook($0) }
            .map { book in
                ReaderHistoryEntry(
                    title: book.title,
                    author: book.authors,
                    progression: book.progression,
                    readingSeconds: book.id.flatMap { secondsByID[String($0.rawValue)] } ?? 0
                )
            }
            .sorted {
                if $0.readingSeconds != $1.readingSeconds { return $0.readingSeconds > $1.readingSeconds }
                if $0.progression != $1.progression { return $0.progression > $1.progression }
                return $0.title < $1.title
            }
            .prefix(8)

        let snippets = highlightSnippets
            .map { ReadingContextBudget.trimToBudget($0, maxUnits: 48) }
            .filter { !$0.isEmpty }
            .prefix(5)
        return ReaderHistoryProfile(books: Array(entries), highlightSnippets: Array(snippets))
    }

    func promptSummary() -> String {
        var sections: [String] = []
        if !books.isEmpty {
            let bookLines = books.map { entry -> String in
                let author = entry.author.flatMap { $0.isEmpty ? nil : " by \($0)" } ?? ""
                let status = entry.isFinished ? "finished"
                    : entry.readingSeconds >= 600 ? "\(entry.readingSeconds / 60) min read"
                    : entry.progression > 0.02 ? "\(Int(entry.progression * 100))% read"
                    : "on shelf"
                return "- \(entry.title)\(author) (\(status))"
            }
            sections.append("Books the reader knows:\n" + bookLines.joined(separator: "\n"))
        }
        if !highlightSnippets.isEmpty {
            sections.append("Saved highlights:\n" + highlightSnippets.map { "- \"\($0)\"" }.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n")
    }
}

enum BookRecommendationCandidate: Identifiable, Equatable {
    case catalog(PublicCatalogBook)
    case localUnread(Book)

    var id: String {
        switch self {
        case .catalog(let b): "catalog:\(b.gutenbergID)"
        case .localUnread(let b): "local:\(b.syncID)"
        }
    }

    var title: String {
        switch self {
        case .catalog(let b): b.title
        case .localUnread(let b): b.title
        }
    }

    var author: String? {
        switch self {
        case .catalog(let b): b.author
        case .localUnread(let b): b.authors
        }
    }

    var catalogBook: PublicCatalogBook? { if case .catalog(let b) = self { return b }; return nil }
    var localBook: Book? { if case .localUnread(let b) = self { return b }; return nil }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.title == rhs.title }
}

struct BookRecommendationResult: Equatable {
    let candidate: BookRecommendationCandidate
    let reason: String
    let mood: BookRecommendationMood
    let groundedInHistory: Bool
    let candidatePoolSize: Int
    let usedAppleIntelligence: Bool
}

// MARK: - Two-Stage Query Planner & Candidate Pool Merger

enum BookRecommendationQueryPlanner {
    static let maxCandidatesForModel = 24
    static let deepOffsets = [1, 26, 51, 76, 101]

    static func deepStartIndex(round: Int) -> Int {
        round > 0 ? deepOffsets[round % deepOffsets.count] : 1
    }

    static func baselineQueries(
        mood: BookRecommendationMood,
        language: AppLanguage,
        round: Int
    ) -> [(query: String, startIndex: Int)] {
        let offset = deepStartIndex(round: round)
        let next1 = deepStartIndex(round: round + 1)
        let next2 = deepStartIndex(round: round + 2)
        let langPrefix: String? = [.simplifiedChinese: "l.zh", .german: "l.de", .french: "l.fr", .spanish: "l.es"][language]

        switch mood {
        case .fromHistory:
            return langPrefix.map { [($0, offset), ("short stories", next1)] } ?? [("fiction", offset), ("essays", next1)]
        case .surprise:
            let pool = ["short stories", "travel", "mystery", "essays", "adventure", "poetry", "biography"]
            let picked = pool[round % pool.count]
            return langPrefix.map { [($0, next1), (picked, offset)] } ?? [(picked, offset), ("fiction", next2)]
        case .bedtimeLight:
            let pool = ["short stories", "poetry", "essays", "fairy tales", "fables"]
            let picked = pool[round % pool.count]
            if language == .simplifiedChinese {
                let zh = ["l.zh 詩", "l.zh 記", "l.zh 傳", "l.zh"][round % 4]
                return [(zh, zh == "l.zh" ? offset : 1), (picked, offset)]
            }
            return langPrefix.map { [($0, offset), (picked, offset)] } ?? [(picked, offset), ("short stories", next1)]
        case .scifi: return [("science fiction", offset), ("fantasy", next1)]
        case .philosophy: return language == .simplifiedChinese ? [("philosophy", offset), ("l.zh", next1)] : [("philosophy", offset), ("stoicism", 1)]
        case .history: return language == .simplifiedChinese ? [("l.zh", next2), ("history", offset)] : [("history", offset), ("biography", next1)]
        case .unreadShelf: return []
        }
    }

    static func historyFallbackQueries(from history: ReaderHistoryProfile, round: Int) -> [(query: String, startIndex: Int)] {
        let ignored = Set(["unknown", "anonymous", "未知", "佚名"])
        var seen = Set<String>()
        let authors = history.books.compactMap { entry -> String? in
            guard let raw = entry.author?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (2...40).contains(raw.count),
                  !ignored.contains(raw.lowercased()),
                  seen.insert(raw.lowercased()).inserted else { return nil }
            return raw
        }
        guard !authors.isEmpty else { return [] }
        return [(authors[round % authors.count], 1)]
    }

    static func sanitizeAIQueries(_ rawQueries: [String], maxCount: Int = 2) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawQueries {
            let trimmed = raw.replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "'", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...48).contains(trimmed.count), seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
            if result.count >= maxCount { break }
        }
        return result
    }

    static func mergeCandidates(
        buckets: [[PublicCatalogBook]],
        ownedBooks: [Book],
        excludedCatalogIDs: Set<Int>,
        limit: Int = maxCandidatesForModel
    ) -> [PublicCatalogBook] {
        let ownedTitles = Set(ownedBooks.map { normalize($0.title) })
        let ownedIDs = Set(ownedBooks.compactMap { $0.identifier.flatMap(GutenbergOPDSParser.extractGutenbergID) })
        var seenIDs = Set<Int>(), seenTitles = Set<String>(), merged: [PublicCatalogBook] = []

        for index in 0..<(buckets.map(\.count).max() ?? 0) {
            for bucket in buckets where index < bucket.count {
                let book = bucket[index]
                let title = normalize(book.title)
                guard !title.isEmpty,
                      !excludedCatalogIDs.contains(book.gutenbergID),
                      !ownedIDs.contains(book.gutenbergID),
                      !ownedTitles.contains(title),
                      seenIDs.insert(book.gutenbergID).inserted,
                      seenTitles.insert(title).inserted
                else { continue }
                merged.append(book)
                if merged.count >= limit { return merged }
            }
        }
        return merged
    }

    static func resolveCandidateIndex(pickedNumber: Int, candidateCount: Int) -> Int {
        (1...max(1, candidateCount)).contains(pickedNumber) ? pickedNumber - 1 : 0
    }

    static func unreadShelfCandidates(localBooks: [Book], excludedSyncIDs: Set<String>) -> [Book] {
        localBooks.filter { !OnboardingSamplePublication.isSampleBook($0) && $0.progression < 0.05 && !excludedSyncIDs.contains($0.syncID) }
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "  ", with: " ")
    }
}

// MARK: - Apple Intelligence Structured Output (@Generable)

#if canImport(FoundationModels)
@available(iOS 26.0, macCatalyst 26.0, *)
@Generable
private struct BookSearchPlanOutput {
    @Guide(description: "1 to 2 concise Project Gutenberg OPDS search queries (author name, genre, or keyword; use English terms or 'l.zh' for Chinese classics) tailored to the reader's history or mood.")
    var queries: [String]
}

@available(iOS 26.0, macCatalyst 26.0, *)
@Generable
private struct BookPickDecisionOutput {
    @Guide(description: "1-based index number of the single best book from the numbered candidate list.")
    var pickedNumber: Int

    @Guide(description: "One concise, warm literary sentence (around 18-28 Chinese characters or 14-22 English words) in the reader's language explaining why this exact book fits tonight. Plain text only, no hashtags, no markdown, no bullet points.")
    var reason: String
}
#endif

enum BookRecommendationError: LocalizedError, Equatable {
    case noMatchingBooks
    var errorDescription: String? { NSLocalizedString("public_library_ai_empty", comment: "") }
}

// MARK: - On-Device Apple Intelligence Book Recommender

actor BookRecommendationService {
    static let shared = BookRecommendationService()
    private let catalogService: PublicLibraryCatalogService

    init(catalogService: PublicLibraryCatalogService = .shared) {
        self.catalogService = catalogService
    }

    func recommend(
        mood: BookRecommendationMood,
        history: ReaderHistoryProfile,
        ownedBooks: [Book],
        excludedCatalogIDs: Set<Int>,
        excludedLocalSyncIDs: Set<String>,
        skippedTitles: [String],
        round: Int,
        language: AppLanguage,
        availability: ReadingIntelligenceAvailability
    ) async throws -> BookRecommendationResult {
        if mood == .unreadShelf {
            var unread = BookRecommendationQueryPlanner.unreadShelfCandidates(localBooks: ownedBooks, excludedSyncIDs: excludedLocalSyncIDs)
            if unread.isEmpty { unread = BookRecommendationQueryPlanner.unreadShelfCandidates(localBooks: ownedBooks, excludedSyncIDs: []) }
            guard !unread.isEmpty else { throw BookRecommendationError.noMatchingBooks }
            let candidates = unread.prefix(BookRecommendationQueryPlanner.maxCandidatesForModel).map(BookRecommendationCandidate.localUnread)
            return try await pickOne(from: candidates, mood: mood, history: history, skippedTitles: skippedTitles, language: language, availability: availability)
        }

        func merge(_ buckets: [[PublicCatalogBook]], excluding: Set<Int>) -> [PublicCatalogBook] {
            BookRecommendationQueryPlanner.mergeCandidates(buckets: buckets, ownedBooks: ownedBooks, excludedCatalogIDs: excluding)
        }

        let aiQueries = await generateSearchQueries(mood: mood, history: history, skippedTitles: skippedTitles, language: language, availability: availability)
        let historyQueries = (mood == .fromHistory && aiQueries.isEmpty)
            ? BookRecommendationQueryPlanner.historyFallbackQueries(from: history, round: round)
            : []
        let baseline = BookRecommendationQueryPlanner.baselineQueries(mood: mood, language: language, round: round)
        var merged = merge(
            await fetchCandidateBuckets(requests: aiQueries.map { ($0, 1) } + historyQueries + baseline),
            excluding: excludedCatalogIDs
        )

        if merged.isEmpty {
            let cached = await catalogService.allCachedBooks()
            if !cached.isEmpty {
                merged = merge([cached], excluding: excludedCatalogIDs)
                if merged.isEmpty { merged = merge([cached], excluding: []) }
            }
        }
        if merged.isEmpty {
            merged = merge(await fetchCandidateBuckets(requests: [(language == .simplifiedChinese ? "l.zh" : "fiction", 1)]), excluding: [])
        }
        guard !merged.isEmpty else { throw BookRecommendationError.noMatchingBooks }

        return try await pickOne(
            from: merged.map(BookRecommendationCandidate.catalog),
            mood: mood, history: history, skippedTitles: skippedTitles, language: language, availability: availability
        )
    }

    private func generateSearchQueries(
        mood: BookRecommendationMood,
        history: ReaderHistoryProfile,
        skippedTitles: [String],
        language: AppLanguage,
        availability: ReadingIntelligenceAvailability
    ) async -> [String] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macCatalyst 26.0, *), availability == .available {
            let instructions = """
            You are a quiet bookstore curator searching Project Gutenberg's 70,000+ public-domain catalog.
            Return 1–2 concise search queries (classic author names, literary subjects, or short phrases) that yield great public-domain books matching the reader.
            Avoid copyrighted modern books that do not exist in Project Gutenberg.
            """
            let historyText = (mood == .fromHistory && history.hasRealHistory)
                ? history.promptSummary() : "No reading history required; pick purely by mood."
            let skippedText = skippedTitles.isEmpty
                ? "" : "\nRecently skipped (try a noticeably different angle): " + skippedTitles.suffix(5).joined(separator: ", ")
            let prompt = """
            Reader app language: \(language.rawValue)
            Requested mood: \(mood.rawValue)
            \(historyText)\(skippedText)

            Propose 1–2 targeted Project Gutenberg search queries.
            """
            do {
                let response = try await LanguageModelSession(model: .default, instructions: instructions)
                    .respond(to: prompt, generating: BookSearchPlanOutput.self)
                return BookRecommendationQueryPlanner.sanitizeAIQueries(response.content.queries)
            } catch {
                print("BookRecommendationService: search plan fell back to local planner: \(error)")
            }
        }
        #endif
        return []
    }

    private func fetchCandidateBuckets(requests: [(query: String, startIndex: Int)]) async -> [[PublicCatalogBook]] {
        guard !requests.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, [PublicCatalogBook]).self) { group in
            for (index, req) in requests.enumerated() {
                group.addTask { [catalogService] in
                    (index, (try? await catalogService.search(query: req.query, startIndex: req.startIndex, timeout: 8).books) ?? [])
                }
            }
            var ordered = Array(repeating: [PublicCatalogBook](), count: requests.count)
            for await (index, books) in group { ordered[index] = books }
            return ordered
        }
    }

    private func pickOne(
        from candidates: [BookRecommendationCandidate],
        mood: BookRecommendationMood,
        history: ReaderHistoryProfile,
        skippedTitles: [String],
        language: AppLanguage,
        availability: ReadingIntelligenceAvailability
    ) async throws -> BookRecommendationResult {
        let groundedInHistory = (mood == .fromHistory || mood == .unreadShelf) && history.hasRealHistory
        var picked = candidates[0]
        var customReason = ""
        var usedAI = false

        #if canImport(FoundationModels)
        if #available(iOS 26.0, macCatalyst 26.0, *), availability == .available {
            let numberedList = candidates.enumerated().map { idx, c in
                let author = c.author.flatMap { $0.isEmpty ? nil : " — \($0)" } ?? ""
                return "\(idx + 1). \(c.title)\(author)"
            }.joined(separator: "\n")
            let historySection = groundedInHistory
                ? "\nReader's recent reading history:\n\(history.promptSummary())\n"
                : "\nDo not assume any prior reading history; focus on tonight's mood.\n"
            let skippedSection = skippedTitles.isEmpty
                ? "" : "\nBooks just skipped by the reader (pick something with a fresh tone): \(skippedTitles.suffix(5).joined(separator: ", "))\n"
            let prompt = """
            Requested mood: \(mood.rawValue)
            \(historySection)\(skippedSection)
            Real candidate books available right now:
            \(numberedList)

            Pick exactly ONE book from the numbered list above by returning its 1-based `pickedNumber`, and write `reason` in \(ReadingIntelligencePromptBuilder.languageDisplayName(language)): ONE crisp, warm literary sentence (about 18-28 Chinese characters or 14-22 English words) explaining why this book fits tonight (reference their reading history only when history is provided above). Keep it brief so it fits cleanly in 2-3 short lines beside the book cover.
            """
            do {
                let response = try await LanguageModelSession(model: .default, instructions: ReadingIntelligencePromptBuilder.systemInstructions(for: language))
                    .respond(to: prompt, generating: BookPickDecisionOutput.self)
                let index = BookRecommendationQueryPlanner.resolveCandidateIndex(pickedNumber: response.content.pickedNumber, candidateCount: candidates.count)
                picked = candidates[index]
                customReason = response.content.reason.trimmingCharacters(in: .whitespacesAndNewlines)
                usedAI = true
            } catch {
                print("BookRecommendationService: pick decision fell back to local curation: \(error)")
            }
        }
        #endif

        if availability == .simulated { try? await Task.sleep(for: .milliseconds(380)) }
        let reason = customReason.isEmpty
            ? Self.editorialFallbackReason(for: picked, mood: mood, history: history, language: language)
            : customReason
        return BookRecommendationResult(
            candidate: picked, reason: reason, mood: mood,
            groundedInHistory: groundedInHistory, candidatePoolSize: candidates.count,
            usedAppleIntelligence: usedAI
        )
    }

    static func editorialFallbackReason(
        for candidate: BookRecommendationCandidate,
        mood: BookRecommendationMood,
        history: ReaderHistoryProfile,
        language: AppLanguage,
        bundle: Bundle = .main
    ) -> String {
        let langBundle = bundle.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? bundle
        let text: (String) -> String = { langBundle.localizedString(forKey: $0, value: nil, table: nil) }
        if mood == .fromHistory {
            if let title = history.books.first?.title, !title.isEmpty {
                return String(format: text("public_library_ai_reason_history_format"), title)
            }
            return text("public_library_ai_reason_history_generic")
        }
        let suffix = mood == .bedtimeLight ? "bedtime" : mood == .unreadShelf ? "unread" : mood.rawValue
        return text("public_library_ai_reason_\(suffix)")
    }
}

// MARK: - ViewModel for Inline 「✦ 为你挑」 inside PublicLibraryView

@MainActor
final class BookRecommendationViewModel: ObservableObject {
    @Published var selectedMood: BookRecommendationMood = .surprise
    @Published private(set) var availableMoods = BookRecommendationMood.visibleMoods(hasRealHistory: false, hasUnreadShelfBooks: false)
    @Published private(set) var currentPick: BookRecommendationResult?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var localBooks: [Book] = []
    private var excludedCatalogIDs: Set<Int> = []
    private var excludedLocalSyncIDs: Set<String> = []
    private var skippedTitles: [String] = []
    private var roundByMood: [BookRecommendationMood: Int] = [:]
    private var hasInitializedDefaultMood = false
    private var recommendTask: Task<Void, Never>?

    private let bookRepository: BookRepository
    private let service: BookRecommendationService
    private var cancellables = Set<AnyCancellable>()

    init(bookRepository: BookRepository, service: BookRecommendationService = .shared) {
        self.bookRepository = bookRepository
        self.service = service
        bookRepository.all()
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] in self?.updateLocalBooks($0) })
            .store(in: &cancellables)
    }

    func updateLocalBooks(_ books: [Book]) {
        localBooks = books
        let profile = buildProfile(highlightSnippets: [])
        let hasUnread = !BookRecommendationQueryPlanner.unreadShelfCandidates(localBooks: books, excludedSyncIDs: []).isEmpty
        availableMoods = BookRecommendationMood.visibleMoods(hasRealHistory: profile.hasRealHistory, hasUnreadShelfBooks: hasUnread)
        if !hasInitializedDefaultMood {
            hasInitializedDefaultMood = true
            selectedMood = profile.hasRealHistory ? .fromHistory : .surprise
        } else if !availableMoods.contains(selectedMood) {
            selectedMood = availableMoods.first ?? .surprise
        }
    }

    func loadInitialIfNeeded() {
        guard currentPick == nil, !isLoading else { return }
        requestPick(mood: selectedMood, advanceRound: false)
    }

    func selectMood(_ mood: BookRecommendationMood) {
        guard mood != selectedMood || currentPick == nil else { return }
        selectedMood = mood
        requestPick(mood: mood, advanceRound: false)
    }

    func pickAnother() {
        if let current = currentPick {
            skippedTitles.append(current.candidate.title)
            if let catalog = current.candidate.catalogBook { excludedCatalogIDs.insert(catalog.gutenbergID) }
            if let local = current.candidate.localBook { excludedLocalSyncIDs.insert(local.syncID) }
            Analytics.shared.log(.aiBookRecommendationAction(action: "swap", mood: selectedMood.rawValue))
        }
        requestPick(mood: selectedMood, advanceRound: true)
    }

    func retry() { requestPick(mood: selectedMood, advanceRound: false) }

    func handleLanguageChange(reloadIfActive: Bool) {
        recommendTask?.cancel()
        recommendTask = nil
        currentPick = nil
        errorMessage = nil
        isLoading = false
        excludedCatalogIDs.removeAll()
        skippedTitles.removeAll()
        roundByMood.removeAll()
        if reloadIfActive { requestPick(mood: selectedMood, advanceRound: false) }
    }

    private func requestPick(mood: BookRecommendationMood, advanceRound: Bool) {
        recommendTask?.cancel()
        isLoading = true
        errorMessage = nil

        let nextRound = (roundByMood[mood] ?? 0) + (advanceRound ? 1 : 0)
        roundByMood[mood] = nextRound
        let (booksSnapshot, excludedCatalog, excludedLocal, skipped) = (localBooks, excludedCatalogIDs, excludedLocalSyncIDs, skippedTitles)
        let language = AppAppearancePreferences.language
        ReadingIntelligenceEngine.shared.refreshAvailability(prewarm: true)
        let availability = ReadingIntelligenceEngine.shared.effectiveAvailability

        recommendTask = Task { [weak self] in
            guard let self else { return }
            let snippets = await self.loadRecentHighlightSnippets(for: booksSnapshot)
            guard !Task.isCancelled else { return }
            do {
                let result = try await self.service.recommend(
                    mood: mood,
                    history: self.buildProfile(highlightSnippets: snippets),
                    ownedBooks: booksSnapshot,
                    excludedCatalogIDs: excludedCatalog,
                    excludedLocalSyncIDs: excludedLocal,
                    skippedTitles: skipped,
                    round: nextRound,
                    language: language,
                    availability: availability
                )
                guard !Task.isCancelled else { return }
                self.currentPick = result
                self.isLoading = false
                Analytics.shared.log(.aiBookRecommended(
                    mood: mood.rawValue, groundedInHistory: result.groundedInHistory, candidatePoolSize: result.candidatePoolSize
                ))
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func buildProfile(highlightSnippets: [String]) -> ReaderHistoryProfile {
        ReaderHistoryProfile.build(
            localBooks: localBooks,
            dailyStats: ReadingStatsStore.shared.snapshot(for: .summary).dailyStats,
            highlightSnippets: highlightSnippets
        )
    }

    private func loadRecentHighlightSnippets(for books: [Book]) async -> [String] {
        guard let highlightRepo = AppModule.shared?.highlightRepository else { return [] }
        var snippets: [String] = []
        for book in books.filter({ !OnboardingSamplePublication.isSampleBook($0) }).prefix(6) {
            guard let bookId = book.id else { continue }
            var firstBatch: [Highlight]?
            do {
                for try await batch in highlightRepo.all(for: bookId).values { firstBatch = batch; break }
            } catch {}
            for hl in (firstBatch ?? []).prefix(2) {
                let raw = hl.locator.text.highlight?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !raw.isEmpty { snippets.append(raw) }
                if snippets.count >= 5 { return snippets }
            }
        }
        return snippets
    }
}
