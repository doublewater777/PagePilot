//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import Observation
import ReadiumShared
import SwiftUI
import UIKit

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Availability State

enum ReadingIntelligenceUnavailableKind: Equatable {
    case deviceNotEligible
    case notEnabled
    case modelNotReady
    case osUnsupported
    case unknown
}

enum ReadingIntelligenceAvailability: Equatable {
    case available, simulated
    case unavailable(reason: String)

    var isUsable: Bool { self == .available || self == .simulated }
    var isSimulated: Bool { self == .simulated }
}

// MARK: - Quote Sample & Intelligence Tasks

struct ReadingQuoteSample: Equatable, Sendable {
    let text: String
    let note: String?
    let bookTitle: String
    let chapterTitle: String?
}

enum ReadingIntelligenceTask: Equatable, Sendable {
    case explainSelection(text: String, bookTitle: String, chapterTitle: String?)
    case translateSelection(text: String, targetLanguage: AppLanguage, bookTitle: String)
    case recap(bookTitle: String, chapterTitle: String?, priorExcerpt: String)
    case chapterSummary(bookTitle: String, chapterTitle: String?, chapterExcerpt: String)
    case quoteInsights(quotes: [ReadingQuoteSample])

    var localizedTitle: String {
        let key: String = switch self {
        case .explainSelection: "ai_explain_title"
        case .translateSelection: "ai_translate_title"
        case .recap: "ai_recap_title"
        case .chapterSummary: "ai_chapter_summary_title"
        case .quoteInsights: "ai_quote_insights_title"
        }
        return NSLocalizedString(key, comment: "")
    }

    var iconName: String {
        switch self {
        case .explainSelection: "sparkles"
        case .translateSelection: "character.bubble"
        case .recap: "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case .chapterSummary: "text.document"
        case .quoteInsights: "lightbulb.max"
        }
    }
}

// MARK: - Token-Safe Context Window Budget

enum ReadingContextBudget {
    private static let sentenceTerminators: Set<Character> = ["。", "！", "？", ".", "!", "?", "\n"]

    static func estimatedUnits(for text: String) -> Int {
        Int(ceil(text.unicodeScalars.reduce(0.0) { $0 + ($1.value >= 0x2E80 ? 1.45 : 0.34) }))
    }

    static func trimToBudget(_ raw: String, maxUnits: Int, keepTail: Bool = false) -> String {
        let cleaned = normalizeWhitespace(raw)
        guard !cleaned.isEmpty, maxUnits > 0 else { return "" }
        if estimatedUnits(for: cleaned) <= maxUnits { return cleaned }

        let chars = Array(cleaned)
        var acc = 0.0
        if keepTail {
            var start = chars.count
            for idx in stride(from: chars.count - 1, through: 0, by: -1) {
                acc += unitWeight(chars[idx])
                if Int(ceil(acc)) > maxUnits { break }
                start = idx
            }
            return snapStartToBoundary(String(chars[start...]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var end = 0
        for idx in 0..<chars.count {
            acc += unitWeight(chars[idx])
            if Int(ceil(acc)) > maxUnits { break }
            end = idx + 1
        }
        return snapEndToBoundary(String(chars[..<end]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func sampleChapter(_ raw: String, maxUnits: Int = 2400) -> String {
        let cleaned = normalizeWhitespace(raw)
        guard !cleaned.isEmpty else { return "" }
        if estimatedUnits(for: cleaned) <= maxUnits { return cleaned }

        let chars = Array(cleaned)
        let count = chars.count
        let partBudget = max(200, maxUnits / 3)
        let head = trimToBudget(String(chars[..<min(count, count / 2)]), maxUnits: partBudget, keepTail: false)
        let midStart = max(0, count / 2 - count / 6), midEnd = min(count, count / 2 + count / 6)
        let middle = trimToBudget(String(chars[midStart..<midEnd]), maxUnits: partBudget, keepTail: false)
        let tail = trimToBudget(String(chars[max(0, count / 2)...]), maxUnits: partBudget, keepTail: true)
        return [head, "[...]", middle, "[...]", tail].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func normalizeWhitespace(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unitWeight(_ char: Character) -> Double {
        char.unicodeScalars.contains { $0.value >= 0x2E80 } ? 1.45 : 0.34
    }

    private static func snapEndToBoundary(_ text: String) -> String {
        guard let lastIdx = text.lastIndex(where: { sentenceTerminators.contains($0) }),
              text.distance(from: text.startIndex, to: lastIdx) > text.count / 2
        else { return text }
        return String(text[...lastIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func snapStartToBoundary(_ text: String) -> String {
        guard let firstIdx = text.firstIndex(where: { sentenceTerminators.contains($0) }) else { return text }
        let nextIdx = text.index(after: firstIdx)
        guard nextIdx < text.endIndex, text.distance(from: text.startIndex, to: firstIdx) < text.count / 3 else {
            return text
        }
        return String(text[nextIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Prompt Builder

enum ReadingIntelligencePromptBuilder {
    static func systemInstructions(for language: AppLanguage) -> String {
        switch language {
        case .simplifiedChinese:
            "你是 PagePilot 的端侧静谧阅读助手。回答需克制、清晰、忠于原文，使用简体中文输出，避免冗长客套话，不使用 Markdown 代码块。"
        case .english:
            "You are PagePilot's calm on-device reading companion. Respond concisely, clearly, and faithfully to the passage in English, without filler or markdown code blocks."
        case .spanish:
            "Eres el asistente sereno de lectura de PagePilot. Responde con claridad, concisión y fidelidad al texto en español, sin rellenos ni bloques de código."
        case .french:
            "Vous êtes le compagnon de lecture apaisé de PagePilot. Répondez clairement, avec concision et fidélité au texte en français, sans remplissage."
        case .german:
            "Du bist der ruhige Lesebegleiter von PagePilot. Antworte klar, prägnant und textgetreu auf Deutsch, ohne Füllwörter."
        }
    }

    static func userPrompt(for task: ReadingIntelligenceTask, responseLanguage: AppLanguage) -> String {
        switch task {
        case let .explainSelection(text, bookTitle, chapterTitle):
            let safe = ReadingContextBudget.trimToBudget(text, maxUnits: 1400)
            let chapterNote = chapterTitle.map { " (\($0))" } ?? ""
            return """
            Book: \(bookTitle)\(chapterNote)
            Selected passage:
            \"\(safe)\"

            Explain this passage in \(languageDisplayName(responseLanguage)):
            1. Core meaning in plain, vivid words (2–3 sentences).
            2. Context, subtext, or notable term/allusion if any (1–2 concise bullets).
            """

        case let .translateSelection(text, targetLanguage, bookTitle):
            let safe = ReadingContextBudget.trimToBudget(text, maxUnits: 1400)
            return """
            Book: \(bookTitle)
            Passage:
            \"\(safe)\"

            Translate the passage naturally into \(languageDisplayName(targetLanguage)), preserving its literary tone. Then add 1–2 short notes on any key idioms or nuances.
            """

        case let .recap(bookTitle, chapterTitle, priorExcerpt):
            let safe = ReadingContextBudget.trimToBudget(priorExcerpt, maxUnits: 2100, keepTail: true)
            let chapterNote = chapterTitle.map { " — \($0)" } ?? ""
            return """
            Book: \(bookTitle)\(chapterNote)
            Text just before the reader's current position:
            \(safe)

            Write a spoiler-free "Story / Context So Far" recap in \(languageDisplayName(responseLanguage)) in exactly 3 concise bullet points so the reader can pick up effortlessly. Only reference events or ideas present in the excerpt above.
            """

        case let .chapterSummary(bookTitle, chapterTitle, chapterExcerpt):
            let safe = ReadingContextBudget.sampleChapter(chapterExcerpt, maxUnits: 2300)
            let chapterNote = chapterTitle.map { " — \($0)" } ?? ""
            return """
            Book: \(bookTitle)\(chapterNote)
            Chapter text:
            \(safe)

            Provide a calm chapter overview in \(languageDisplayName(responseLanguage)):
            - Start with a 1-sentence core takeaway.
            - Follow with 3 concise bullet points covering the main arguments, turning points, or motifs.
            """

        case let .quoteInsights(quotes):
            let formatted = quotes.prefix(12).enumerated().map { idx, quote -> String in
                let trimmed = ReadingContextBudget.trimToBudget(quote.text, maxUnits: 160)
                let notePart = quote.note.flatMap { $0.isEmpty ? nil : " [Note: \($0)]" } ?? ""
                return "\(idx + 1). [\(quote.bookTitle)] \"\(trimmed)\"\(notePart)"
            }.joined(separator: "\n")
            let safeQuotes = ReadingContextBudget.trimToBudget(formatted, maxUnits: 2200)
            return """
            Reader's highlighted excerpts:
            \(safeQuotes)

            Synthesize these highlights in \(languageDisplayName(responseLanguage)):
            - Identify 2–3 recurring themes or threads connecting these passages.
            - Offer one quiet reflection question to carry into future reading.
            """
        }
    }

    static func languageDisplayName(_ lang: AppLanguage) -> String {
        switch lang {
        case .simplifiedChinese: "Simplified Chinese"
        case .english: "English"
        case .spanish: "Spanish"
        case .french: "French"
        case .german: "German"
        }
    }
}

// MARK: - Publication Excerpt Extractor (Readium)

enum ReadingExcerptExtractor {
    static func extractPriorContext(from publication: Publication, currentLocator: Locator?, maxUnits: Int = 2100) async -> String {
        guard let locator = currentLocator, let content = publication.content(from: locator) else {
            return await extractCurrentChapter(from: publication, currentLocator: currentLocator, maxUnits: maxUnits)
        }
        let iterator = content.iterator()
        var reversedChunks: [String] = []
        var accumulatedUnits = 0
        for _ in 0..<120 where accumulatedUnits < maxUnits {
            guard let element = try? await iterator.previous() else { break }
            if let text = (element as? TextualContentElement)?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                reversedChunks.append(text)
                accumulatedUnits += ReadingContextBudget.estimatedUnits(for: text)
            }
        }
        if !reversedChunks.isEmpty {
            return ReadingContextBudget.trimToBudget(reversedChunks.reversed().joined(separator: "\n\n"), maxUnits: maxUnits, keepTail: true)
        }
        return await extractCurrentChapter(from: publication, currentLocator: currentLocator, maxUnits: min(1400, maxUnits))
    }

    static func extractCurrentChapter(from publication: Publication, currentLocator: Locator?, maxUnits: Int = 2400) async -> String {
        let targetHref = currentLocator?.href ?? publication.readingOrder.first?.url()
        let startLocator = targetHref.map { href -> Locator in
            let link = publication.readingOrder.first { $0.url().isEquivalentTo(href) }
            return Locator(href: href, mediaType: link?.mediaType ?? currentLocator?.mediaType ?? .html)
        } ?? currentLocator

        guard let content = publication.content(from: startLocator) else { return "" }
        let iterator = content.iterator()
        var chunks: [String] = []
        var totalChars = 0
        for _ in 0..<450 where totalChars < 36_000 {
            guard let element = try? await iterator.next() else { break }
            if let targetHref, !element.locator.href.isEquivalentTo(targetHref), !chunks.isEmpty { break }
            if let text = (element as? TextualContentElement)?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                chunks.append(text)
                totalChars += text.count
            }
        }
        return ReadingContextBudget.sampleChapter(chunks.joined(separator: "\n\n"), maxUnits: maxUnits)
    }
}

// MARK: - Reading Intelligence Engine

@MainActor
final class ReadingIntelligenceEngine: ObservableObject {
    static let shared = ReadingIntelligenceEngine()
    static let simulationPreferenceKey = "debug_simulate_apple_intelligence"
    static let launchArgumentSimulate = "-SimulateAppleIntelligence"

    @Published private(set) var simulationEnabled: Bool
    @Published private(set) var nativeAvailability: ReadingIntelligenceAvailability = .unavailable(reason: "")
    @Published private(set) var nativeUnavailableKind: ReadingIntelligenceUnavailableKind?

    private let defaults: UserDefaults
    private let isDeveloperModeProvider: () -> Bool
    private var cancellables = Set<AnyCancellable>()
    private var hasPrewarmedDefaultSession = false

    init(
        defaults: UserDefaults = .standard,
        isDeveloperModeProvider: @escaping () -> Bool = { ProPurchaseManager.shared.isDeveloperModeEnabled }
    ) {
        self.defaults = defaults
        self.isDeveloperModeProvider = isDeveloperModeProvider
        self.simulationEnabled = defaults.bool(forKey: Self.simulationPreferenceKey)
        refreshAvailability(prewarm: false)
        startObservingSystemAvailability()
    }

    var isSimulationActive: Bool {
        ProcessInfo.processInfo.arguments.contains(Self.launchArgumentSimulate)
            || (isDeveloperModeProvider() && simulationEnabled)
    }

    func setSimulationEnabled(_ enabled: Bool) {
        simulationEnabled = enabled
        defaults.set(enabled, forKey: Self.simulationPreferenceKey)
        objectWillChange.send()
    }

    func refreshAvailability(prewarm: Bool = false) {
        let (resolved, kind) = Self.evaluateNativeAvailability()
        if nativeAvailability != resolved { nativeAvailability = resolved }
        if nativeUnavailableKind != kind { nativeUnavailableKind = kind }
        if prewarm, resolved == .available {
            prewarmDefaultModelIfNeeded()
        }
    }

    private func prewarmDefaultModelIfNeeded() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macCatalyst 26.0, *), !hasPrewarmedDefaultSession {
            hasPrewarmedDefaultSession = true
            LanguageModelSession(model: .default).prewarm()
        }
        #endif
    }

    private func startObservingSystemAvailability() {
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAvailability(prewarm: false) }
            .store(in: &cancellables)
        observeSystemModelChanges()
    }

    private func observeSystemModelChanges() {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            withObservationTracking {
                _ = SystemLanguageModel.default.availability
            } onChange: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshAvailability(prewarm: false)
                    self.observeSystemModelChanges()
                }
            }
        }
        #endif
    }

    private static func evaluateNativeAvailability() -> (ReadingIntelligenceAvailability, ReadingIntelligenceUnavailableKind?) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (.available, nil)
            case .unavailable(let reason):
                let (key, kind): (String, ReadingIntelligenceUnavailableKind) = switch reason {
                case .deviceNotEligible: ("ai_status_device_not_eligible", .deviceNotEligible)
                case .appleIntelligenceNotEnabled: ("ai_status_not_enabled", .notEnabled)
                case .modelNotReady: ("ai_status_model_not_ready", .modelNotReady)
                @unknown default: ("ai_status_unavailable", .unknown)
                }
                return (.unavailable(reason: NSLocalizedString(key, comment: "")), kind)
            }
        }
        #endif
        return (.unavailable(reason: NSLocalizedString("ai_status_os_unsupported", comment: "")), .osUnsupported)
    }

    var effectiveAvailability: ReadingIntelligenceAvailability {
        let native = nativeAvailability
        if native == .available { return .available }
        return isSimulationActive ? .simulated : native
    }

    var isFeatureAvailable: Bool { effectiveAvailability.isUsable }

    func stream(
        task: ReadingIntelligenceTask,
        responseLanguage: AppLanguage = AppAppearancePreferences.language
    ) -> AsyncThrowingStream<String, Error> {
        let availability = effectiveAvailability
        if availability == .simulated { return simulatedStream(for: task, language: responseLanguage) }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macCatalyst 26.0, *), availability == .available {
            return foundationModelsStream(for: task, language: responseLanguage)
        }
        #endif
        return AsyncThrowingStream { $0.finish(throwing: ReadingIntelligenceError.unavailable) }
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macCatalyst 26.0, *)
    private func foundationModelsStream(for task: ReadingIntelligenceTask, language: AppLanguage) -> AsyncThrowingStream<String, Error> {
        let instructions = ReadingIntelligencePromptBuilder.systemInstructions(for: language)
        let prompt = ReadingIntelligencePromptBuilder.userPrompt(for: task, responseLanguage: language)
        return AsyncThrowingStream { continuation in
            let runner = Task {
                do {
                    let session = LanguageModelSession(model: .default, instructions: instructions)
                    for try await snapshot in session.streamResponse(to: prompt) {
                        if Task.isCancelled { break }
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch let error as LanguageModelSession.GenerationError {
                    continuation.finish(throwing: Self.mapGenerationError(error))
                } catch {
                    continuation.finish(throwing: ReadingIntelligenceError.failed(error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in runner.cancel() }
        }
    }

    @available(iOS 26.0, macCatalyst 26.0, *)
    private static func mapGenerationError(_ error: LanguageModelSession.GenerationError) -> ReadingIntelligenceError {
        switch error {
        case .exceededContextWindowSize: .contextTooLong
        case .guardrailViolation, .refusal: .guardrailBlocked
        case .assetsUnavailable: .modelNotReady
        case .unsupportedLanguageOrLocale: .unsupportedLanguage
        default: .failed(error.localizedDescription)
        }
    }
    #endif

    // MARK: - Developer Simulation Stream

    private func simulatedStream(for task: ReadingIntelligenceTask, language: AppLanguage) -> AsyncThrowingStream<String, Error> {
        let fullText = Self.simulatedResponseText(for: task, language: language)
        return AsyncThrowingStream { continuation in
            let runner = Task {
                var current = ""
                let units = Array(fullText)
                let step = language == .simplifiedChinese ? 3 : 6
                for index in stride(from: 0, to: units.count, by: step) {
                    if Task.isCancelled { break }
                    current.append(contentsOf: units[index..<min(units.count, index + step)])
                    continuation.yield(current)
                    try? await Task.sleep(nanoseconds: 24_000_000)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in runner.cancel() }
        }
    }

    static func simulatedResponseText(for task: ReadingIntelligenceTask, language: AppLanguage) -> String {
        let isZH = language == .simplifiedChinese
        switch task {
        case let .explainSelection(text, bookTitle, _):
            let preview = String(text.prefix(26))
            return isZH
                ? """
                这段出自《\(bookTitle)》的文字以「\(preview)…」为切入点，刻画了人物在静谧语境下的内心转向与留白张力。

                • 语境深意：作者借日常细节反衬情绪节奏，让读者在放慢阅读速度时体察隐含态度。
                • 阅读提示：可留意前后段落中反复出现的意象呼应，这往往是本章情绪收束的伏笔。
                """
                : """
                In \(bookTitle), this passage (“\(preview)…”) slows the narrative cadence to highlight a quiet shift in perspective rather than overt action.

                • Subtext: Everyday sensory details carry the emotional weight, inviting the reader to notice what remains unsaid.
                • Reading cue: Watch how this motif echoes later in the chapter as the tone resolves.
                """

        case let .translateSelection(text, targetLanguage, _):
            let preview = String(text.prefix(48))
            return targetLanguage == .simplifiedChinese
                ? """
                「\(preview)」——（端侧文学语境译文示例）文字在柔和光影与留白之间缓缓铺展，保留了原文克制而沉静的叙述韵律。

                • 措辞注解：译文优先保留了句式的呼吸感与书面语色彩，避免生硬直译。
                """
                : """
                “\(preview)” — (On-device literary translation preview) Rendered with the calm cadence and understated imagery of the original line.

                • Nuance note: Preserves sentence rhythm and subtle tone rather than translating word-for-word.
                """

        case let .recap(bookTitle, chapterTitle, _):
            let ch = chapterTitle ?? (isZH ? "当前章节" : "current chapter")
            return isZH
                ? """
                • 此前脉络：《\(bookTitle)》在「\(ch)」之前已铺陈核心场景与人物立场，节奏逐步收紧。
                • 关键细节：上一节留下的对话与意象线索正引导当前段落的转折，尚未揭晓后续发展。
                • 无剧透衔接：接下来直接沿着眼前这一页继续阅读，即可自然接上思路。
                """
                : """
                • Where you left off: Earlier in \(bookTitle) (\(ch)), the setting and central tension were quietly established.
                • Key thread: A subtle exchange from the preceding pages sets up the reflection you are reading now.
                • Ready to resume: Pick up right at the current line with zero spoilers ahead.
                """

        case let .chapterSummary(bookTitle, chapterTitle, _):
            let ch = chapterTitle ?? bookTitle
            return isZH
                ? """
                本节（\(ch)）围绕核心意象展开递进式叙述，在克制的笔触中完成了关键观点的铺垫。

                • 核心主线：以具体观察切入，逐步过渡到更深层的主题思考。
                • 关键转折：中段通过对比凸显人物或观点的内在张力。
                • 章节余韵：结尾以留白收束，为下一章的推进埋下自然过渡。
                """
                : """
                \(ch) builds steadily from concrete observation toward a quieter thematic turn.

                • Core focus: Grounds the section in tactile detail before widening the lens.
                • Key shift: Uses contrast midway through to clarify the central tension.
                • Closing note: Ends on an open cadence that bridges cleanly into the next chapter.
                """

        case let .quoteInsights(quotes):
            let count = quotes.count
            let books = Array(Set(quotes.map(\.bookTitle))).prefix(2).joined(separator: " / ")
            return isZH
                ? """
                从你收藏的 \(count) 条书摘（\(books)）中，可以看到两条清晰的阅读主线：

                • 主题共鸣：你格外偏爱描写「专注、时间节律与静谧观察」的句子，注重文字背后的留白感。
                • 思路连接：不同章节的高亮共同指向一种「慢下来再理解」的阅读习惯。
                • 延伸思考：下次翻开书时，不妨留意这些句子在当下生活里对应的一个小瞬间。
                """
                : """
                Across your \(count) saved highlights (\(books)), two recurring threads stand out:

                • Shared theme: You gravitate toward passages about calm attention, craft, and the rhythm of unhurried time.
                • Reading pattern: Your notes favor concise observations that double as anchors after closing the book.
                • Question to carry forward: Which of these lines best reflects what you want to notice this week?
                """
        }
    }
}

// MARK: - Localized Errors

enum ReadingIntelligenceError: LocalizedError, Equatable {
    case unavailable, contextTooLong, guardrailBlocked, modelNotReady, unsupportedLanguage, emptyContext
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: NSLocalizedString("ai_error_unavailable", comment: "")
        case .contextTooLong: NSLocalizedString("ai_error_context_too_long", comment: "")
        case .guardrailBlocked: NSLocalizedString("ai_error_guardrail", comment: "")
        case .modelNotReady: NSLocalizedString("ai_status_model_not_ready", comment: "")
        case .unsupportedLanguage: NSLocalizedString("ai_error_unsupported_language", comment: "")
        case .emptyContext: NSLocalizedString("ai_error_empty_context", comment: "")
        case .failed(let message): message
        }
    }
}
