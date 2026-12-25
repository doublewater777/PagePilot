//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumShared
import SwiftUI
import UIKit

// MARK: - Root Navigation Controller (shared by Home & Journal)

final class JournalNavigationController: UINavigationController {
    private var didBecomeActiveObserver: NSObjectProtocol?

    override func viewDidLoad() {
        super.viewDidLoad()
        didBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.enforceHiddenNavigationBar() }
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) { (self: Self, _) in
                self.enforceHiddenNavigationBar()
            }
        }
        #endif
        enforceHiddenNavigationBar()
    }

    deinit {
        if let didBecomeActiveObserver { NotificationCenter.default.removeObserver(didBecomeActiveObserver) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        enforceHiddenNavigationBar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        enforceHiddenNavigationBar()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        enforceHiddenNavigationBar()
    }

    private func enforceHiddenNavigationBar() {
        guard topViewController === viewControllers.first else { return }
        var wantsVerticalBar = false
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) { wantsVerticalBar = traitCollection.verticalBarEdge != .unspecified }
        #endif
        let shouldHide = !wantsVerticalBar
        if isNavigationBarHidden != shouldHide { setNavigationBarHidden(shouldHide, animated: false) }
    }
}

// MARK: - Journal ("印记" = the month on the wall and the lines someone kept)

struct JournalView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var quoteSize: CGFloat = 18.5
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var intelligenceEngine = ReadingIntelligenceEngine.shared

    @State private var entries: [JournalEntry] = []
    @State private var isLoading = true
    @State private var filter: JournalFilter = .all
    @State private var isSearching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var highlightCount = 0
    @State private var readingDays: [ReadingActivityDay] = []
    @State private var streak = 0
    @State private var goalMinutes = ReadingPreferences.dailyGoalMinutes
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue

    @State private var showFullStats = false
    @State private var showSettingsSheet = false
    @State private var showPaywall = false
    @State private var showQuoteInsights = false
    @State private var postcardPayload: QuotePostcardPayload?
    @State private var entryPendingDeletion: JournalEntry?
    @State private var showDeleteConfirmation = false
    @State private var deleteErrorMessage: String?
    @State private var copiedNotesMarkdown = false

    private let statsStore = ReadingStatsStore.shared

    private enum JournalFilter: String, CaseIterable, Identifiable {
        case all, highlights, bookmarks

        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return homeL10n("my_notes_filter_all")
            case .highlights: return homeL10n("my_notes_highlights_label")
            case .bookmarks: return homeL10n("my_notes_bookmarks_label")
            }
        }
    }

    private var filteredEntries: [JournalEntry] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            let isKind: Bool
            let text: [String?]
            switch entry.kind {
            case .highlight(let highlight):
                isKind = filter != .bookmarks
                text = [highlight.locator.text.highlight, highlight.note]
            case .bookmark(let bookmark):
                isKind = filter != .highlights
                text = [bookmark.locator.title, bookmarkExcerpt(bookmark)]
            }
            return isKind && (words.isEmpty || (text + [entry.book.title]).contains { $0?.localizedStandardContains(words) == true })
        }
    }

    var body: some View {
        VerticalBarAwareReader { hasVerticalBar in
            PaintedReader { layout in
                PaintedTab(layout: layout, title: "journal_title",
                           artHeight: layout.paintingHeight(0.6, typeSize, isSearching: isSearching)) {
                    wall(layout)
                } actions: {
                    if !hasVerticalBar {
                        Button {
                            homeImpact()
                            showSettingsSheet = true
                        } label: {
                            RoundIcon(name: "gearshape", onPainting: !layout.isWide)
                        }
                        .accessibilityLabel(Text("settings_title"))
                        .padding(.trailing, -4)
                    }
                } page: {
                    VStack(spacing: 20) {
                        if !isSearching { month(layout) }
                        quotes(layout)
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: isSearching)
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button(homeL10n("settings_title"), systemImage: "gearshape") {
                    homeImpact()
                    showSettingsSheet = true
                }
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onAppear {
            refreshReadingDays()
            goalMinutes = ReadingPreferences.dailyGoalMinutes
            Task { await reloadJournal() }
        }
        .onReceive(
            Publishers.Merge3(
                NotificationCenter.default.publisher(for: .readingStatsDidChange),
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged),
                NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            )
        ) { _ in refreshReadingDays() }
        .onReceive(NotificationCenter.default.publisher(for: ReadingPreferences.dailyGoalDidChange)) { _ in
            goalMinutes = ReadingPreferences.dailyGoalMinutes
        }
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .sheet(isPresented: $showFullStats) { ReadingStatsView().appSheetStyle(.painted) }
        .sheet(item: $postcardPayload) { QuotePostcardView(payload: $0).appSheetStyle(.content) }
        .settingsSheet(isPresented: $showSettingsSheet)
        .sheet(isPresented: $showPaywall) { PaywallView(context: .notesLimit, analyticsSource: "notes_quota_banner") }
        .sheet(isPresented: $showQuoteInsights) {
            ReadingIntelligenceSheet(task: .quoteInsights(quotes: quoteSamplesForInsights)).appSheetStyle(.content)
        }
        .alert(homeL10n("my_notes_delete_confirm_title"), isPresented: $showDeleteConfirmation) {
            Button(homeL10n("delete_button"), role: .destructive) {
                guard let target = entryPendingDeletion else { return }
                entryPendingDeletion = nil
                Task { await deleteEntry(target) }
            }
            Button(homeL10n("cancel_button"), role: .cancel) { entryPendingDeletion = nil }
        }
        .alert(homeL10n("my_notes_delete_error_title"), isPresented: Binding(get: { deleteErrorMessage != nil }, set: { if !$0 { deleteErrorMessage = nil } })) {
            Button(homeL10n("ok_button"), role: .cancel) { deleteErrorMessage = nil }
        } message: {
            Text(deleteErrorMessage ?? "")
        }
    }

    // MARK: - The month

    private func wall(_ layout: PaintedLayout) -> some View {
        let height = layout.paintingHeight(0.6, typeSize).upperBound
        let side = max(layout.paintingWidth, height * 1.07)
        let shift = max(height * 0.56 - side * 0.6, min(layout.headerBottom - side * 0.355, height * 0.92 - side * 0.798))
        let isTight = layout.isWide && layout.paintingWidth < layout.size.height * 0.62
        return PaintedScene(name: "JournalWall", scale: isTight ? 1 : 1.07, point: layout.isWide ? .center : UnitPoint(x: 0.4984, y: 0.6),
                            spot: layout.isWide ? UnitPoint(x: isTight ? 0.475 : 0.5, y: 0.5) : UnitPoint(x: 0.5, y: (shift + side * 0.6) / height)) { side in
            Button { showFullStats = true } label: {
                JournalCalendar(days: readingDays, goalMinutes: goalMinutes).frame(width: side * 0.4837, height: side * 0.4185)
            }
            .accessibilityLabel(Text("journal_view_full_stats"))
            .offset(x: side * 0.2566, y: side * 0.3792)
        }
        .paintedEdges(layout, fade: layout.isWide ? 1 - 44 / layout.paintingWidth : 0.78,
                      dusk: layout.isWide ? (0.7, 0.84, 0.95) : (0.74, 0.88, 0.97))
    }

    private func month(_ layout: PaintedLayout) -> some View {
        let daysRead = readingDays.count { $0.seconds > 0 }
        let title = streak > 1 ? homeL10n("journal_streak_format", streak)
            : daysRead > 1 ? homeL10n("journal_month_days_format", daysRead)
            : homeL10n("journal_first_day_title")
        let seconds = readingDays.last?.seconds ?? 0
        let duration = seconds < 60 ? homeL10n("journal_habit_under_minute") : homeL10n("home_minutes", seconds / 60)
        let today = seconds == 0 ? homeL10n("journal_today_none") : homeL10n("journal_today_format", duration)
        return PaintedWords(title: title, layout: layout) {
            Button {
                homeImpact()
                showFullStats = true
            } label: {
                let link = Text("journal_view_full_stats").foregroundStyle(AppColors.accentBlue).fontWeight(.medium)
                ViewThatFits(in: .horizontal) {
                    Text("\(Text(today)) · \(link)")
                    Text("\(Text(today))\n\(link)")
                }
                .font(layout.textFont).foregroundStyle(.primary.opacity(0.62))
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .padding(.vertical, -9)
            .accessibilityIdentifier("journal.fullStats")
        }
        .multilineTextAlignment(.center).frame(maxWidth: 480).frame(maxWidth: .infinity)
    }

    private func refreshReadingDays() {
        readingDays = statsStore.recentActivity(days: Calendar.current.component(.day, from: Date()))
        streak = statsStore.snapshot(for: .day).currentStreakDays
    }

    // MARK: - The lines

    private var quoteSamplesForInsights: [ReadingQuoteSample] {
        entries.compactMap { entry in
            guard case let .highlight(hl) = entry.kind else { return nil }
            let raw = hl.locator.text.sanitized().highlight ?? hl.locator.text.highlight ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return ReadingQuoteSample(text: trimmed, note: hl.note, bookTitle: entry.book.title, chapterTitle: hl.locator.title)
        }
    }

    private func quotes(_ layout: PaintedLayout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PaintedHeading("journal_quote_box_title")
                if !proPurchase.hasProAccess, highlightCount >= NotesQuota.warningThreshold, layout.pageWidth >= 300 {
                    let limit = ProPurchaseManager.freeHighlightLimit
                    QuotaPill(count: highlightCount, limit: limit, label: homeL10n("my_notes_quota_banner", highlightCount, limit)) {
                        showPaywall = true
                    }
                }
                Spacer(minLength: 8)
                if !entries.isEmpty { quoteTools }
            }
            .frame(minHeight: 44)

            if isSearching {
                PaintedSearchField(prompt: "journal_search_prompt", text: $query)
                    .focused($searchFocused)
                    .onAppear { searchFocused = true }
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            let shown = filteredEntries
            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 36)
            } else if shown.isEmpty {
                Text(LocalizedStringKey(entries.isEmpty ? "journal_quotes_empty" : "journal_no_match"))
                    .font(.system(size: quoteSize, design: .serif)).lineSpacing(6)
                    .foregroundStyle(AppColors.secondaryText).paperSlip()
            } else {
                let count = (layout.pageWidth >= 620 && !typeSize.isAccessibilitySize) ? 2 : 1
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count), spacing: 14) {
                    ForEach(shown) { slip($0) }
                }
            }
        }
    }

    private var exportableHighlightGroups: [(title: String, authors: String?, highlights: [Highlight])] {
        var order: [Book.Id] = []
        var booksByID: [Book.Id: Book] = [:]
        var highlightsByBook: [Book.Id: [Highlight]] = [:]

        for entry in filteredEntries {
            guard case let .highlight(hl) = entry.kind, let bookId = entry.book.id else { continue }
            if booksByID[bookId] == nil {
                order.append(bookId)
                booksByID[bookId] = entry.book
            }
            highlightsByBook[bookId, default: []].append(hl)
        }

        return order.compactMap { id in
            guard let book = booksByID[id], let list = highlightsByBook[id] else { return nil }
            return (title: book.title, authors: book.authors, highlights: list)
        }
    }

    private var exportSuggestedFilename: String {
        let groups = exportableHighlightGroups
        return groups.count == 1 ? groups[0].title : "PagePilot-Journal"
    }

    private var exportableMarkdownDocument: MarkdownExportDocument? {
        let groups = exportableHighlightGroups
        let markdown = BookHighlightsMarkdownFormatter.formatJournal(grouped: groups, includeFrontmatter: true)
        guard !markdown.isEmpty else { return nil }
        return MarkdownExportDocument(filename: exportSuggestedFilename, content: markdown)
    }

    private var exportableCSVDocument: CSVExportDocument? {
        let groups = exportableHighlightGroups
        let csv = BookHighlightsMarkdownFormatter.formatCSV(grouped: groups)
        guard !csv.isEmpty else { return nil }
        return CSVExportDocument(filename: exportSuggestedFilename, content: csv)
    }

    private var exportableJSONDocument: JSONExportDocument? {
        let groups = exportableHighlightGroups
        let json = BookHighlightsMarkdownFormatter.formatJSON(grouped: groups)
        guard !json.isEmpty else { return nil }
        return JSONExportDocument(filename: exportSuggestedFilename, content: json)
    }

    private var quoteTools: some View {
        HStack(spacing: 0) {
            Button {
                isSearching.toggle()
                query = ""
            } label: {
                HeadingIcon(name: isSearching ? "xmark.circle.fill" : "magnifyingglass", isOn: isSearching)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(isSearching ? "cancel_button" : "journal_search_prompt")))

            if let mdDoc = exportableMarkdownDocument {
                Menu {
                    ShareLink(
                        item: mdDoc,
                        preview: SharePreview("\(mdDoc.filename).md", image: Image(systemName: "doc.text"))
                    ) {
                        Label(homeL10n("export_notes_markdown_obsidian"), systemImage: "doc.text")
                    }
                    if let csvDoc = exportableCSVDocument {
                        ShareLink(
                            item: csvDoc,
                            preview: SharePreview("\(csvDoc.filename).csv", image: Image(systemName: "tablecells"))
                        ) {
                            Label(homeL10n("export_notes_csv_readwise"), systemImage: "tablecells")
                        }
                    }
                    if let jsonDoc = exportableJSONDocument {
                        ShareLink(
                            item: jsonDoc,
                            preview: SharePreview("\(jsonDoc.filename).json", image: Image(systemName: "curlybraces"))
                        ) {
                            Label(homeL10n("export_notes_json_backup"), systemImage: "curlybraces")
                        }
                    }
                    Divider()
                    Button {
                        UIPasteboard.general.string = mdDoc.content
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        copiedNotesMarkdown = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            copiedNotesMarkdown = false
                        }
                    } label: {
                        Label(
                            homeL10n(copiedNotesMarkdown ? "export_notes_copied" : "export_notes_copy_markdown"),
                            systemImage: copiedNotesMarkdown ? "checkmark" : "doc.on.doc"
                        )
                    }
                } label: {
                    HeadingIcon(
                        name: copiedNotesMarkdown ? "checkmark" : "square.and.arrow.up",
                        isOn: copiedNotesMarkdown
                    )
                }
                .accessibilityLabel(Text(homeL10n("export_notes_menu")))
            }

            Menu {
                Picker("desk_filter_menu", selection: $filter) {
                    ForEach(JournalFilter.allCases) { Text($0.title).tag($0) }
                }
                if intelligenceEngine.isFeatureAvailable, !quoteSamplesForInsights.isEmpty {
                    Button("ai_quote_insights_button", systemImage: "sparkles") { showQuoteInsights = true }
                }
            } label: {
                HeadingIcon(name: "ellipsis", isOn: filter != .all)
            }
        }
        .padding(.trailing, -12)
    }

    private func slip(_ entry: JournalEntry) -> some View {
        let entryPostcard = postcard(for: entry)
        return VStack(alignment: .leading, spacing: 8) {
            Group {
                switch entry.kind {
                case .highlight(let highlight):
                    MarkedSentence(text: highlight.locator.text.sanitized(), color: Color(highlight.color.uiColor))
                    if let note = highlight.note, !note.isEmpty {
                        Text(note).font(.subheadline).lineSpacing(3).foregroundStyle(AppColors.secondaryText)
                    }
                case .bookmark(let bookmark):
                    Text(bookmarkExcerpt(bookmark) ?? bookmark.locator.title ?? homeL10n("my_notes_bookmark_label")).lineLimit(3)
                }
            }
            .font(.system(size: quoteSize, design: .serif)).lineSpacing(6)
            .foregroundStyle(AppColors.primaryText).fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(homeL10n("journal_source_format", entry.book.title, homeDateText(entry.date, dateStyle: .medium, relative: true)))
                    .font(.footnote).foregroundStyle(AppColors.secondaryText).lineLimit(1)
                Spacer(minLength: 6)
                if let entryPostcard {
                    Button {
                        homeImpact()
                        postcardPayload = entryPostcard
                    } label: {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 15)).foregroundStyle(AppColors.secondaryText)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text("quote_postcard_title"))
                } else {
                    Image(systemName: "bookmark.fill").font(.system(size: 13)).foregroundStyle(AppColors.accentBlue)
                        .frame(width: 44, height: 44).accessibilityLabel(Text("my_notes_bookmark_label"))
                }
            }
            .padding(.vertical, -11).padding(.trailing, -14)
        }
        .paperSlip()
        .contentShape(Rectangle())
        .onTapGesture {
            homeImpact()
            AppModule.shared?.openBook(entry.book, locator: entry.locator)
        }
        .accessibilityAction { AppModule.shared?.openBook(entry.book, locator: entry.locator) }
        .contextMenu {
            Button { AppModule.shared?.openBook(entry.book, locator: entry.locator) } label: {
                Label(homeL10n("home_continue_reading_button"), systemImage: "book.pages")
            }
            if let entryPostcard {
                Button { postcardPayload = entryPostcard } label: { Label(homeL10n("quote_postcard_title"), systemImage: "square.and.arrow.up") }
                Button { UIPasteboard.general.string = entryPostcard.quote } label: { Label(homeL10n("reader_copy"), systemImage: "doc.on.doc") }
            }
            Button(role: .destructive) {
                entryPendingDeletion = entry
                showDeleteConfirmation = true
            } label: { Label(homeL10n("delete_button"), systemImage: "trash") }
        }
    }

    private func postcard(for entry: JournalEntry) -> QuotePostcardPayload? {
        guard case .highlight(let highlight) = entry.kind else { return nil }
        return QuotePostcardPayload(highlight: highlight, bookTitle: entry.book.title, author: entry.book.authors)
    }

    // MARK: - Data Loading & Mutation

    private func reloadJournal() async {
        defer { isLoading = false }
        guard let app = AppModule.shared else { return }
        do {
            let booksList = try await app.books.allOnce()
            let booksById = Dictionary(booksList.compactMap { b in b.id.map { ($0, b) } }, uniquingKeysWith: { first, _ in first })
            let bookmarkIds = try await app.bookmarkRepository.distinctBookIds()
            let highlightIds = try await app.highlightRepository.distinctBookIds()
            var collected: [JournalEntry] = []
            for bookId in Set(bookmarkIds).union(highlightIds) {
                let resolved: Book?
                if let cached = booksById[bookId] { resolved = cached } else { resolved = try await app.books.get(bookId) }
                guard let book = resolved else { continue }
                let bookmarks = try await fetchOnce(app.bookmarkRepository.all(for: bookId))
                let highlights = try await fetchOnce(app.highlightRepository.all(for: bookId))
                collected += bookmarks.map { JournalEntry(book: book, kind: .bookmark($0)) }
                collected += highlights.map { JournalEntry(book: book, kind: .highlight($0)) }
            }
            collected.sort { $0.date > $1.date }
            entries = collected
            highlightCount = collected.count {
                if case .highlight = $0.kind { return true }
                return false
            }
        } catch {
            entries = []
            highlightCount = 0
        }
    }

    private func fetchOnce<T>(_ publisher: AnyPublisher<T, Error>) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            var cancellable: AnyCancellable?
            cancellable = publisher.sink(
                receiveCompletion: {
                    if case .failure(let error) = $0 { cont.resume(throwing: error) }
                    cancellable?.cancel()
                },
                receiveValue: {
                    cont.resume(returning: $0)
                    cancellable?.cancel()
                }
            )
        }
    }

    private func deleteEntry(_ entry: JournalEntry) async {
        guard let app = AppModule.shared else { return }
        do {
            switch entry.kind {
            case .bookmark(let bm):
                guard let id = bm.id else { return }
                try await app.bookmarkRepository.remove(id)
            case .highlight(let hl):
                guard let id = hl.id else { return }
                try await app.highlightRepository.remove(id)
            }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { entries.removeAll { $0.id == entry.id } }
            if case .highlight = entry.kind { highlightCount = max(0, highlightCount - 1) }
        } catch {
            deleteErrorMessage = homeL10n("my_notes_delete_error_message")
        }
    }

    private func bookmarkExcerpt(_ bm: Bookmark) -> String? {
        let text = bm.locator.text.sanitized()
        let before = text.before?.trimmingCharacters(in: .whitespacesAndNewlines)
        let after = text.after?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (before?.isEmpty, after?.isEmpty) {
        case (false?, false?): return "…\(before!) \(after!)…"
        case (false?, _): return "…\(before!)"
        case (_, false?): return "\(after!)…"
        default: return nil
        }
    }
}

private struct JournalCalendar: View {
    let days: [ReadingActivityDay]
    let goalMinutes: Int

    var body: some View {
        let calendar = Calendar.current, locale = AppAppearancePreferences.locale
        let today = days.last?.date ?? Date()
        let length = calendar.range(of: .day, in: .month, for: today)?.count ?? 30
        let skipped = (calendar.component(.weekday, from: days.first?.date ?? today) - calendar.firstWeekday + 7) % 7
        let rows = (skipped + length + 6) / 7
        let ink = Color(red: 0.29, green: 0.19, blue: 0.08)

        GeometryReader { proxy in
            let number = max(8, proxy.size.width / 30)
            VStack(spacing: number * 0.5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(today.formatted(.dateTime.month(.wide).locale(locale)).capitalized(with: locale)).font(.serifTitle(size: number * 1.9))
                    Spacer()
                    Text(verbatim: "\(calendar.component(.year, from: today))").font(.system(size: number * 1.35, design: .serif)).opacity(0.8)
                }
                .lineLimit(1).foregroundStyle(ink).padding(.horizontal, 2)

                Canvas { context, size in
                    let cell = CGSize(width: size.width / 7, height: size.height / CGFloat(rows))
                    var lines = Path()
                    for col in 0...7 {
                        let x = CGFloat(col) * cell.width
                        lines.move(to: CGPoint(x: x, y: 0))
                        lines.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for row in 0...rows {
                        let y = CGFloat(row) * cell.height
                        lines.move(to: CGPoint(x: 0, y: y))
                        lines.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(lines, with: .color(ink.opacity(0.34)), lineWidth: 0.6)

                    for day in 1...length {
                        let place = skipped + day - 1
                        let box = CGRect(x: CGFloat(place % 7) * cell.width, y: CGFloat(place / 7) * cell.height, width: cell.width, height: cell.height)
                        if day <= days.count, days[day - 1].seconds > 0 {
                            let share = min(1, Double(days[day - 1].seconds) / Double(max(1, goalMinutes) * 60))
                            let side = min(cell.width, cell.height) * (0.46 + 0.26 * share)
                            let spot = CGRect(x: box.midX - side / 2, y: box.minY + box.height * 0.56 - side / 2, width: side, height: side)
                            var wet = context
                            wet.opacity = 0.42 + 0.58 * share
                            wet.fill(Path(ellipseIn: spot), with: .radialGradient(
                                Gradient(stops: [
                                    .init(color: Color(red: 0.37, green: 0.54, blue: 0.91), location: 0),
                                    .init(color: Color(red: 0.20, green: 0.40, blue: 0.85), location: 0.58),
                                    .init(color: Color(red: 0.16, green: 0.34, blue: 0.79), location: 1),
                                ]),
                                center: CGPoint(x: spot.minX + side * 0.44, y: spot.minY + side * 0.4), startRadius: 0, endRadius: side * 0.6
                            ))
                        }
                        context.draw(
                            Text(verbatim: "\(day)").font(.system(size: number, weight: .medium, design: .serif)).foregroundStyle(ink.opacity(0.66)),
                            at: CGPoint(x: box.minX + 3, y: box.minY + 1), anchor: .topLeading
                        )
                        if day == days.count {
                            context.stroke(Path(box), with: .color(Color(red: 0.11, green: 0.28, blue: 0.74)), lineWidth: 1.6)
                        }
                    }
                }
            }
        }
    }
}

struct MarkedSentence: View {
    let text: Locator.Text
    let color: Color

    var body: some View {
        let before = text.before?.lastSentencePart ?? "", marked = text.highlight ?? "", after = text.after?.firstSentencePart ?? ""
        if #available(iOS 18, *) {
            Text("\(Text(verbatim: before))\(Text(verbatim: marked).customAttribute(Marked()))\(Text(verbatim: after))")
                .textRenderer(MarkerRenderer(color: color))
        } else {
            Text(AttributedString(before) + AttributedString(marked, attributes: .init().backgroundColor(color.opacity(0.4))) + AttributedString(after))
        }
    }

    @available(iOS 18, *) private struct Marked: TextAttribute {}

    @available(iOS 18, *)
    private struct MarkerRenderer: TextRenderer {
        let color: Color
        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            for line in layout {
                for run in line where run[Marked.self] != nil {
                    let rect = run.typographicBounds.rect
                    context.fill(Path(CGRect(x: rect.minX, y: rect.minY + rect.height * 0.56, width: rect.width, height: rect.height * 0.4)),
                                 with: .color(color.opacity(0.42)))
                }
                context.draw(line)
            }
        }
    }
}

private extension String {
    private static let sentenceEnds: Set<Character> = ["。", "！", "？", ".", "!", "?", "…", "\n"]
    private static let closingQuotes: Set<Character> = ["”", "’", "」", "』", "\"", "'", "）", ")"]

    var lastSentencePart: String {
        guard let end = lastIndex(where: Self.sentenceEnds.contains) else { return "" }
        return String(self[index(after: end)...].drop { Self.closingQuotes.contains($0) || $0.isWhitespace })
    }

    var firstSentencePart: String {
        guard let end = firstIndex(where: Self.sentenceEnds.contains) else { return "" }
        let rest = self[index(after: end)...].prefix { Self.closingQuotes.contains($0) }
        return String(self[...end] + rest)
    }
}

private struct JournalEntry: Identifiable {
    enum Kind { case bookmark(Bookmark), highlight(Highlight) }

    let id: String
    let book: Book
    let kind: Kind
    let date: Date
    let locator: Locator

    init(book: Book, kind: Kind) {
        self.book = book
        self.kind = kind
        switch kind {
        case .bookmark(let bm):
            id = "bm-\(bm.id?.rawValue ?? 0)"
            date = bm.created
            locator = bm.locator
        case .highlight(let hl):
            id = "hl-\(hl.id?.rawValue ?? 0)"
            date = hl.created
            locator = hl.locator
        }
    }
}
