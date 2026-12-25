//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AppIntents
import CoreTransferable
import Foundation
import ReadiumNavigator
import ReadiumShared
import UIKit
import UniformTypeIdentifiers

// MARK: - Intent Errors

enum PagePilotIntentError: Error, CustomLocalizedStringResourceConvertible, Equatable {
    case appUnavailable, noBooksAvailable, bookNotFound, noHighlightsAvailable, bookLimitReached
    case importFailed(String)
    case openFailed(String)

    var localizedStringResource: LocalizedStringResource {
        let message: String = switch self {
        case .appUnavailable: NSLocalizedString("intent_error_app_unavailable", comment: "")
        case .noBooksAvailable: NSLocalizedString("intent_error_no_books", comment: "")
        case .bookNotFound: NSLocalizedString("intent_error_book_not_found", comment: "")
        case .noHighlightsAvailable: NSLocalizedString("intent_error_no_highlights", comment: "")
        case .bookLimitReached: NSLocalizedString("intent_error_book_limit", comment: "")
        case let .importFailed(reason): String(format: NSLocalizedString("intent_error_import_failed", comment: ""), reason)
        case let .openFailed(reason): String(format: NSLocalizedString("intent_error_open_failed", comment: ""), reason)
        }
        return LocalizedStringResource(stringLiteral: message)
    }
}

// MARK: - Foreground Navigation Coordinator

@MainActor
final class AppIntentNavigationCoordinator {
    enum Destination: Equatable {
        case openBook(bookId: Book.Id)
        case openJournal
        case openProStatus
        case openTrialCancelOffer
    }

    static let shared = AppIntentNavigationCoordinator()

    private(set) var pendingDestination: Destination?
    private(set) var hasClaimedExplicitNavigation = false
    private var pendingContinuation: CheckedContinuation<Void, Error>?
    private var pendingTimeoutTask: Task<Void, Never>?
    private var autoResumeTask: Task<Void, Never>?

    var hasPendingDestination: Bool { pendingDestination != nil }

    func cancelAutoResume() {
        hasClaimedExplicitNavigation = true
        autoResumeTask?.cancel()
        autoResumeTask = nil
    }

    func scheduleAutoResumeIfUnclaimed(
        delaySeconds: Double = 0.18,
        action: @escaping @MainActor (_ shouldStillOpen: @escaping @MainActor () -> Bool) async -> Void
    ) {
        guard !hasClaimedExplicitNavigation, pendingDestination == nil else { return }
        autoResumeTask?.cancel()
        autoResumeTask = Task { @MainActor [weak self] in
            if delaySeconds > 0 { try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000)) }
            let canOpen: @MainActor () -> Bool = { [weak self] in
                guard let self else { return false }
                return !Task.isCancelled && !self.hasClaimedExplicitNavigation && self.pendingDestination == nil
            }
            guard canOpen() else { return }
            await action(canOpen)
        }
    }

    func request(_ destination: Destination) {
        cancelAutoResume()
        replacePending(with: nil, resumingPreviousWith: .success(()))
        if isUIReady {
            Task { @MainActor in try? await self.execute(destination) }
        } else {
            pendingDestination = destination
        }
    }

    func requestOpenBook(_ book: Book, coldLaunchTimeoutSeconds: Double = 10) async throws {
        guard let bookId = book.id else { throw PagePilotIntentError.bookNotFound }
        do {
            if book.driveFile == nil && !CloudSyncAccessPolicy.isActive { try book.requireAvailablePublicationFile() }
        } catch {
            throw PagePilotIntentError.openFailed(UserError(error).message)
        }

        cancelAutoResume()
        let destination = Destination.openBook(bookId: bookId)
        if isUIReady {
            replacePending(with: nil, resumingPreviousWith: .success(()))
            try await execute(destination)
            return
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            replacePending(with: destination, continuation: continuation)
            pendingTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, coldLaunchTimeoutSeconds) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.replacePending(with: nil, resumingPreviousWith: .failure(PagePilotIntentError.appUnavailable))
            }
        }
    }

    @discardableResult
    func consumePendingIfReady() -> Bool {
        guard isUIReady, let destination = pendingDestination else { return false }
        let continuation = pendingContinuation
        pendingDestination = nil
        pendingContinuation = nil
        pendingTimeoutTask?.cancel()
        pendingTimeoutTask = nil

        Task { @MainActor in
            do {
                try await self.execute(destination)
                continuation?.resume(returning: ())
            } catch {
                continuation?.resume(throwing: error)
            }
        }
        return true
    }

    func reset() {
        autoResumeTask?.cancel()
        autoResumeTask = nil
        hasClaimedExplicitNavigation = false
        replacePending(with: nil, resumingPreviousWith: .failure(PagePilotIntentError.appUnavailable))
    }

    private var isUIReady: Bool {
        AppModule.shared?.tabBarController?.viewIfLoaded?.window != nil
    }

    private func replacePending(
        with newDestination: Destination?,
        continuation newContinuation: CheckedContinuation<Void, Error>? = nil,
        resumingPreviousWith result: Result<Void, Error> = .success(())
    ) {
        let oldContinuation = pendingContinuation
        pendingTimeoutTask?.cancel()
        pendingTimeoutTask = nil
        pendingDestination = newDestination
        pendingContinuation = newContinuation
        oldContinuation?.resume(with: result)
    }

    private func execute(_ destination: Destination) async throws {
        guard let app = AppModule.shared else { throw PagePilotIntentError.appUnavailable }
        await dismissPresentedModalsIfNeeded(from: app.tabBarController)
        switch destination {
        case let .openBook(bookId):
            guard let book = try? await app.books.get(bookId) else { throw PagePilotIntentError.bookNotFound }
            do {
                try await app.openBookAndAwait(book)
            } catch let error as PagePilotIntentError {
                throw error
            } catch {
                throw PagePilotIntentError.openFailed(UserError(error).message)
            }
        case .openJournal: app.selectTab(.journal)
        case .openProStatus: app.showProStatus()
        case .openTrialCancelOffer: app.showTrialCancelOffer()
        }
    }

    private func dismissPresentedModalsIfNeeded(from root: UIViewController?) async {
        guard let root, root.presentedViewController != nil else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            root.dismiss(animated: false) { continuation.resume() }
        }
    }
}

// MARK: - Testable Intent Store Abstraction

protocol PagePilotIntentStore: Sendable {
    func fetchAllBooks() async throws -> [Book]
    func fetchBook(entityID: String) async throws -> Book?
    func fetchBook(id: Book.Id) async throws -> Book?
    func lastReadBookIds() -> [Int64]
    func fetchHighlights(bookId: Book.Id?) async throws -> [Highlight]
    func todayReadingSeconds() -> Int
    func currentStreakDays() -> Int
    func dailyGoalMinutes() -> Int
    @discardableResult func setDailyGoalMinutes(_ minutes: Int) -> Int
    func applyPaperPreset(_ preset: ReaderPaperPreset) async throws
    func importBook(from fileURL: URL) async throws -> Book
    func openBook(_ book: Book) async throws
    func openJournal() async
}

enum PagePilotIntentEnvironment {
    static var store: any PagePilotIntentStore = LivePagePilotIntentStore()
}

struct LivePagePilotIntentStore: PagePilotIntentStore {
    private func resolveAppModule() throws -> AppModule {
        guard let app = AppModule.shared else { throw PagePilotIntentError.appUnavailable }
        return app
    }

    func fetchAllBooks() async throws -> [Book] { try await resolveAppModule().books.allOnce() }

    func fetchBook(entityID: String) async throws -> Book? {
        let books = try resolveAppModule().books
        if let localId = BookAppEntity.localRowID(from: entityID) { return try await books.get(localId) }
        return try await books.get(syncID: entityID)
    }

    func fetchBook(id: Book.Id) async throws -> Book? { try await resolveAppModule().books.get(id) }
    func lastReadBookIds() -> [Int64] { LastReadBooks.orderedIds }
    func fetchHighlights(bookId: Book.Id?) async throws -> [Highlight] { try await resolveAppModule().highlightRepository.allOnce(for: bookId) }
    func todayReadingSeconds() -> Int { ReadingStatsStore.shared.todayReadingSeconds() }
    func currentStreakDays() -> Int { ReadingStatsStore.shared.snapshot(for: .summary).currentStreakDays }
    func dailyGoalMinutes() -> Int { ReadingPreferences.dailyGoalMinutes }

    @discardableResult
    func setDailyGoalMinutes(_ minutes: Int) -> Int {
        ReadingPreferences.dailyGoalMinutes = minutes
        return ReadingPreferences.dailyGoalMinutes
    }

    func applyPaperPreset(_ preset: ReaderPaperPreset) async throws {
        let store = UserDefaultsUserPreferencesStore<EPUBPreferences>()
        let placeholderBookId = Book.Id(rawValue: 0)
        var sharedPreferences = try await store.preferences(for: placeholderBookId)
        preset.apply(to: &sharedPreferences)
        try await store.savePreferences(sharedPreferences.filterSharedPreferences(), of: placeholderBookId)
    }

    func importBook(from fileURL: URL) async throws -> Book {
        let app = try resolveAppModule()
        guard let absoluteURL = fileURL.anyURL.absoluteURL else {
            throw PagePilotIntentError.importFailed(fileURL.lastPathComponent)
        }
        do {
            return try await app.library.service.importPublication(from: absoluteURL, sender: nil)
        } catch LibraryError.bookLimitReached {
            throw PagePilotIntentError.bookLimitReached
        } catch {
            throw PagePilotIntentError.importFailed(UserError(error).message)
        }
    }

    func openBook(_ book: Book) async throws { try await AppIntentNavigationCoordinator.shared.requestOpenBook(book) }
    func openJournal() async { await MainActor.run { AppIntentNavigationCoordinator.shared.request(.openJournal) } }
}

// MARK: - Formatting & Ordering Helpers

struct NotesExportBookGroup {
    let title: String
    let authors: String?
    let highlights: [Highlight]
}

enum NotesExportFormat: String, CaseIterable {
    case markdown
    case csv
    case json

    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .csv: return "csv"
        case .json: return "json"
        }
    }
}

enum BookHighlightsMarkdownFormatter {
    private static let exportDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let isoDateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func colorKey(_ color: HighlightColor) -> String {
        switch color {
        case .red: return "red"
        case .green: return "green"
        case .blue: return "blue"
        case .yellow: return "yellow"
        }
    }

    private static func locationLabel(for highlight: Highlight) -> String? {
        if let position = highlight.locator.locations.position {
            return "p. \(position)"
        }
        if let progression = highlight.progression ?? highlight.locator.locations.totalProgression {
            return "\(Int((progression * 100).rounded()))%"
        }
        return nil
    }

    private static func yamlEscaped(_ value: String) -> String {
        let cleaned = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(cleaned)\""
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    static func format(book: Book, highlights: [Highlight]) -> String {
        format(title: book.title, authors: book.authors, highlights: highlights)
    }

    static func format(
        title: String,
        authors: String?,
        highlights: [Highlight],
        includeFrontmatter: Bool = false
    ) -> String {
        let validHighlights = highlights.filter {
            !($0.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var lines: [String] = []
        if includeFrontmatter {
            lines.append("---")
            lines.append("title: \(yamlEscaped(title))")
            if let authors = authors?.trimmingCharacters(in: .whitespacesAndNewlines), !authors.isEmpty {
                lines.append("author: \(yamlEscaped(authors))")
            }
            lines.append("highlights: \(validHighlights.count)")
            lines.append("exported: \(exportDayFormatter.string(from: Date()))")
            lines.append("source: PagePilot")
            lines.append("tags:")
            lines.append("  - reading")
            lines.append("  - highlights")
            lines.append("---")
            lines.append("")
        }

        lines.append("# \(title)")
        if let authors = authors?.trimmingCharacters(in: .whitespacesAndNewlines), !authors.isEmpty {
            lines.append("_\(authors)_")
        }
        lines.append("")

        var lastChapter: String?
        for highlight in validHighlights {
            let quote = (highlight.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let chapter = highlight.locator.title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !chapter.isEmpty,
               chapter != lastChapter {
                lines.append("## \(chapter)")
                lines.append("")
                lastChapter = chapter
            }
            lines.append("> \(quote.replacingOccurrences(of: "\n", with: "\n> "))")

            var metaParts: [String] = []
            if let loc = locationLabel(for: highlight) {
                metaParts.append(loc)
            }
            metaParts.append(exportDayFormatter.string(from: highlight.created))
            if !metaParts.isEmpty {
                lines.append("")
                lines.append("_\(metaParts.joined(separator: " · "))_")
            }

            if let note = highlight.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                lines.append("")
                lines.append(note)
            }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func formatJournal(
        grouped: [(title: String, authors: String?, highlights: [Highlight])],
        includeFrontmatter: Bool = false
    ) -> String {
        let nonEmptyGroups = grouped.compactMap { group -> NotesExportBookGroup? in
            let valid = group.highlights.filter {
                !($0.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !valid.isEmpty else { return nil }
            return NotesExportBookGroup(title: group.title, authors: group.authors, highlights: valid)
        }
        guard !nonEmptyGroups.isEmpty else { return "" }

        if nonEmptyGroups.count == 1 {
            let only = nonEmptyGroups[0]
            return format(
                title: only.title,
                authors: only.authors,
                highlights: only.highlights,
                includeFrontmatter: includeFrontmatter
            )
        }

        let totalHighlights = nonEmptyGroups.reduce(0) { $0 + $1.highlights.count }
        var sections: [String] = []
        if includeFrontmatter {
            sections.append(
                [
                    "---",
                    "title: \"PagePilot Reading Notes\"",
                    "books: \(nonEmptyGroups.count)",
                    "highlights: \(totalHighlights)",
                    "exported: \(exportDayFormatter.string(from: Date()))",
                    "source: PagePilot",
                    "tags:",
                    "  - reading",
                    "  - highlights",
                    "---",
                ].joined(separator: "\n")
            )
        }

        let body = nonEmptyGroups
            .map { format(title: $0.title, authors: $0.authors, highlights: $0.highlights, includeFrontmatter: false) }
            .joined(separator: "\n\n---\n\n")
        sections.append(body)
        return sections.joined(separator: "\n\n")
    }

    /// Readwise / Notion / Excel-compatible UTF-8 CSV (with BOM for Excel CJK compatibility).
    static func formatCSV(grouped: [(title: String, authors: String?, highlights: [Highlight])]) -> String {
        var rows: [String] = ["\u{FEFF}Highlight,Title,Author,Chapter,Note,Location,Color,Date"]
        var hasRow = false

        for group in grouped {
            let author = group.authors?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            for highlight in group.highlights {
                let quote = (highlight.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !quote.isEmpty else { continue }
                hasRow = true
                let chapter = highlight.locator.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let note = highlight.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let location = locationLabel(for: highlight) ?? ""
                let color = colorKey(highlight.color)
                let date = exportDayFormatter.string(from: highlight.created)
                let cols = [quote, group.title, author, chapter, note, location, color, date].map(csvField)
                rows.append(cols.joined(separator: ","))
            }
        }
        return hasRow ? rows.joined(separator: "\n") : ""
    }

    /// Structured JSON export for power-user backups, scripts, and external knowledge bases.
    static func formatJSON(grouped: [(title: String, authors: String?, highlights: [Highlight])]) -> String {
        struct ExportHighlight: Encodable {
            let quote: String
            let note: String?
            let chapter: String?
            let location: String?
            let progression: Double?
            let color: String
            let createdAt: String
        }
        struct ExportBook: Encodable {
            let title: String
            let authors: String?
            let highlights: [ExportHighlight]
        }
        struct ExportPayload: Encodable {
            let app: String
            let exportedAt: String
            let totalBooks: Int
            let totalHighlights: Int
            let books: [ExportBook]
        }

        let books: [ExportBook] = grouped.compactMap { group in
            let items: [ExportHighlight] = group.highlights.compactMap { hl in
                let quote = (hl.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !quote.isEmpty else { return nil }
                let note = hl.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                let chapter = hl.locator.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                return ExportHighlight(
                    quote: quote,
                    note: (note?.isEmpty == false) ? note : nil,
                    chapter: (chapter?.isEmpty == false) ? chapter : nil,
                    location: locationLabel(for: hl),
                    progression: hl.progression ?? hl.locator.locations.totalProgression,
                    color: colorKey(hl.color),
                    createdAt: isoDateFormatter.string(from: hl.created)
                )
            }
            guard !items.isEmpty else { return nil }
            let authors = group.authors?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ExportBook(
                title: group.title,
                authors: (authors?.isEmpty == false) ? authors : nil,
                highlights: items
            )
        }
        guard !books.isEmpty else { return "" }

        let payload = ExportPayload(
            app: "PagePilot",
            exportedAt: isoDateFormatter.string(from: Date()),
            totalBooks: books.count,
            totalHighlights: books.reduce(0) { $0 + $1.highlights.count },
            books: books
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload), let json = String(data: data, encoding: .utf8) else {
            return ""
        }
        return json
    }

    static func sanitizedFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = raw
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "PagePilot-Notes" : String(cleaned.prefix(64))
    }

    static func exportTemporaryFile(
        content: String,
        suggestedName: String,
        format: NotesExportFormat
    ) -> URL? {
        let filename = "\(sanitizedFilename(suggestedName)).\(format.fileExtension)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    static func exportTemporaryMarkdownFile(content: String, suggestedName: String) -> URL? {
        exportTemporaryFile(content: content, suggestedName: suggestedName, format: .markdown)
    }
}

struct MarkdownExportDocument: Transferable {
    let filename: String
    let content: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { document in
            guard let url = BookHighlightsMarkdownFormatter.exportTemporaryFile(
                content: document.content,
                suggestedName: document.filename,
                format: .markdown
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return SentTransferredFile(url)
        }
    }
}

struct CSVExportDocument: Transferable {
    let filename: String
    let content: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { document in
            guard let url = BookHighlightsMarkdownFormatter.exportTemporaryFile(
                content: document.content,
                suggestedName: document.filename,
                format: .csv
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return SentTransferredFile(url)
        }
    }
}

struct JSONExportDocument: Transferable {
    let filename: String
    let content: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { document in
            guard let url = BookHighlightsMarkdownFormatter.exportTemporaryFile(
                content: document.content,
                suggestedName: document.filename,
                format: .json
            ) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return SentTransferredFile(url)
        }
    }
}

enum BookEntityOrdering {
    static func sortForSuggestions(books: [Book], lastReadIds: [Int64]) -> [Book] {
        var rankById: [Int64: Int] = [:]
        for (index, rawId) in lastReadIds.enumerated() where rankById[rawId] == nil { rankById[rawId] = index }
        return books.sorted { lhs, rhs in
            switch (lhs.id.flatMap { rankById[$0.rawValue] }, rhs.id.flatMap { rankById[$0.rawValue] }) {
            case let (l?, r?): l < r
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): lhs.created > rhs.created
            }
        }
    }

    static func matches(book: Book, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return book.title.localizedStandardContains(trimmed)
            || (book.authors?.localizedStandardContains(trimmed) ?? false)
    }
}
