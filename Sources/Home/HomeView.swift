//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumShared
import SwiftUI
import UIKit

// MARK: - Desk Data Models

struct LastReadBook: Identifiable {
    let id: Book.Id
    let title: String
    let authors: String?
    let coverPath: String?
    let progression: Double

    var displayProgression: Double { min(max(progression, 0), 1) }
    var isFinished: Bool { progression >= ContinueReadingSelector.finishedProgressThreshold }
    var cleanAuthors: String? { homeCleanAuthor(authors) }

    init(book: Book) {
        id = book.id!
        title = book.title
        authors = book.authors
        coverPath = book.coverPath
        progression = book.progression
    }
}

enum DeskShelfFilter: String, CaseIterable, Identifiable {
    case all, reading, unread, finished

    var id: String { rawValue }
    var title: String { NSLocalizedString("library_filter_" + rawValue, comment: "Reading status") }

    func matches(_ book: Book) -> Bool {
        switch self {
        case .all: return true
        case .reading: return book.progression > 0 && book.progression < ContinueReadingSelector.finishedProgressThreshold
        case .unread: return book.progression <= 0
        case .finished: return book.progression >= ContinueReadingSelector.finishedProgressThreshold
        }
    }
}

enum DeskSortMode: String, CaseIterable, Identifiable {
    case recentRead, recentAdded, title, author

    var id: String { rawValue }
    var title: String { homeL10n(meta.key) }
    var symbol: String { meta.symbol }

    private var meta: (key: String, symbol: String) {
        switch self {
        case .recentRead: return ("library_sort_recent_read", "book")
        case .recentAdded: return ("library_sort_recent_added", "clock")
        case .title: return ("library_sort_title", "textformat")
        case .author: return ("library_sort_author", "person")
        }
    }
}

enum DeskViewMode: String, CaseIterable {
    case grid, list

    init(savedMode: String?) { self = savedMode.flatMap(Self.init(rawValue:)) ?? .grid }

    fileprivate var titleKey: String { self == .grid ? "library_view_mode_grid" : "library_view_mode_list" }
    fileprivate var symbol: String { self == .grid ? "square.grid.2x2" : "list.bullet" }
}

// MARK: - Home / Desk ViewModel

final class HomeViewModel: ObservableObject {
    @Published var lastReadBook: LastReadBook?
    @Published var recentBooks: [LastReadBook] = []
    @Published var allBooks: [Book] = []
    @Published var isEmpty = false
    @Published var hasLoadedBooks = false
    @Published var statsRefreshID = UUID()
    @Published var proStatusSource: String?
    @Published var trialCancelOfferSource: String?
    @Published private(set) var pendingDeletionCount = 0
    @Published private(set) var isCommittingDeletion = false
    @Published var deletionFailures: [Book] = []

    @Published var shelfFilter: DeskShelfFilter = .all
    @Published var searchQuery = ""
    @Published var sortMode: DeskSortMode {
        didSet { UserDefaults.standard.set(sortMode.rawValue, forKey: "LibrarySortMode") }
    }
    @Published var viewMode: DeskViewMode {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "DeskViewMode") }
    }

    private let books: BookRepository
    private let statsStore: ReadingStatsStore
    private var latestBooks: [Book] = []
    private var bookUpdates: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()
    private var deletionTask: Task<Void, Never>?
    private var pendingDeletion = Set<DeletionKey>()
    private var lastOpening = Date()

    private struct DeletionKey: Hashable {
        let id: Book.Id?
        let syncID: String
        init(_ book: Book) {
            id = book.id
            syncID = book.syncID
        }
    }

    var dailyReadingGoalMinutes: Int { ReadingPreferences.dailyGoalMinutes }
    var todayReadingSeconds: Int { statsStore.todayReadingSeconds() }
    var readingSummary: ReadingStatsSnapshot { statsStore.snapshot(for: .summary) }
    var daysRead: Int { statsStore.snapshot(for: .summary).activeDays }
    var hasReadBefore: Bool { statsStore.snapshot(for: .summary).totalSeconds > 0 }

    var formattedReadingTime: String {
        let seconds = todayReadingSeconds
        return seconds > 0 && seconds < 60 ? homeL10n("journal_habit_under_minute") : homeL10n("home_minutes", seconds / 60)
    }

    var arrivals: [Book] {
        allBooks.filter { $0.created > lastOpening && !OnboardingSamplePublication.isSampleBook($0) }
    }

    var filteredBooks: [Book] {
        var result = allBooks.filter { shelfFilter.matches($0) }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || ($0.authors?.localizedCaseInsensitiveContains(trimmed) ?? false)
            }
        }
        switch sortMode {
        case .recentAdded:
            result.sort { $0.created > $1.created }
        case .recentRead:
            let orderedIds = LastReadBooks.orderedIds
            result.sort { b1, b2 in
                max(b1.created, b2.created) > lastOpening ? b1.created > b2.created : isEarlierByLastRead(b1, b2, orderedIds: orderedIds)
            }
        case .title:
            result.sort { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .author:
            result.sort { b1, b2 in
                let a1 = b1.authors ?? "", a2 = b2.authors ?? ""
                return a1.isEmpty != a2.isEmpty ? !a1.isEmpty : a1.localizedCompare(a2) == .orderedAscending
            }
        }
        return result
    }

    func count(for filter: DeskShelfFilter) -> Int { allBooks.filter { filter.matches($0) }.count }

    init(books: BookRepository, statsStore: ReadingStatsStore = .shared) {
        self.books = books
        self.statsStore = statsStore
        self.sortMode = DeskSortMode(rawValue: UserDefaults.standard.string(forKey: "LibrarySortMode") ?? "") ?? .recentRead
        let savedMode = UserDefaults.standard.string(forKey: "DeskViewMode") ?? UserDefaults.standard.string(forKey: "LibraryViewMode")
        self.viewMode = DeskViewMode(savedMode: savedMode)
        loadLastReadBook()
    }

    private func observeBooks() {
        bookUpdates?.cancel()
        if let snapshot = try? books.allSync() { receiveBooks(snapshot) } else if hasLoadedBooks { receiveBooks(latestBooks) }
        bookUpdates = books.all().receive(on: DispatchQueue.main).sink { _ in } receiveValue: { [weak self] in self?.receiveBooks($0) }
    }

    private func receiveBooks(_ snapshot: [Book]) {
        latestBooks = snapshot
        allBooks = pendingDeletion.isEmpty ? snapshot : snapshot.filter { !pendingDeletion.contains(DeletionKey($0)) }
        hasLoadedBooks = true
        applyContinueReadingSelection()
    }

    private func loadLastReadBook() {
        observeBooks()
        NotificationCenter.default.publisher(for: LastReadBooks.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.lastOpening = Date()
                self?.applyContinueReadingSelection()
            }
            .store(in: &cancellables)

        let refreshTriggers: [Notification.Name] = [
            .readingStatsDidChange, ReadingPreferences.dailyGoalDidChange, .NSCalendarDayChanged,
            UIApplication.willEnterForegroundNotification, UIApplication.significantTimeChangeNotification,
        ]
        Publishers.MergeMany(refreshTriggers.map { NotificationCenter.default.publisher(for: $0) })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.statsRefreshID = UUID() }
            .store(in: &cancellables)
    }

    func refreshContinueReading() {
        if !pendingDeletion.isEmpty {
            observeBooks()
            return
        }
        applyContinueReadingSelection()
    }

    func noteBookOpened() { lastOpening = Date() }

    @MainActor
    func stageDeletion(_ books: [Book], delay: Duration = .seconds(7), remove: @escaping @MainActor ([Book]) async -> [Book]) {
        guard pendingDeletion.isEmpty, !isCommittingDeletion else { return }
        let keys = Set(books.filter { $0.id != nil }.map(DeletionKey.init)).intersection(allBooks.map(DeletionKey.init))
        guard !keys.isEmpty else { return }

        pendingDeletion = keys
        pendingDeletionCount = keys.count
        deletionFailures = []
        receiveBooks(latestBooks)

        deletionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.isCommittingDeletion = true
            guard let current = try? self.books.allSync() else {
                self.finishDeletion(failures: self.latestBooks.filter { keys.contains(DeletionKey($0)) })
                return
            }
            let targets = current.filter { keys.contains(DeletionKey($0)) }
            let failures = targets.isEmpty ? [] : await remove(targets)
            let removed = keys.subtracting(failures.map(DeletionKey.init))
            self.latestBooks.removeAll { removed.contains(DeletionKey($0)) }
            self.finishDeletion(failures: failures)
        }
    }

    @MainActor
    func undoDeletion() {
        guard !pendingDeletion.isEmpty, !isCommittingDeletion else { return }
        deletionTask?.cancel()
        finishDeletion(failures: [])
    }

    @MainActor
    private func finishDeletion(failures: [Book]) {
        deletionTask = nil
        pendingDeletion.removeAll()
        observeBooks()
        pendingDeletionCount = 0
        isCommittingDeletion = false
        deletionFailures = failures
    }

    private func applyContinueReadingSelection() {
        let orderedIds = LastReadBooks.orderedIds
        let selected = ContinueReadingSelector.select(from: allBooks, lastReadIds: orderedIds)
        lastReadBook = selected.map(LastReadBook.init)
        isEmpty = allBooks.isEmpty
        let heroId = selected?.id
        recentBooks = allBooks
            .filter { $0.id != nil && $0.id != heroId }
            .sorted { isEarlierByLastRead($0, $1, orderedIds: orderedIds) }
            .prefix(8).map(LastReadBook.init)
    }

    private func isEarlierByLastRead(_ b1: Book, _ b2: Book, orderedIds: [Int64]) -> Bool {
        let i1 = b1.id.flatMap { orderedIds.firstIndex(of: $0.rawValue) }
        let i2 = b2.id.flatMap { orderedIds.firstIndex(of: $0.rawValue) }
        switch (i1, i2) {
        case let (a?, b?): return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return b1.created > b2.created
        }
    }
}

// MARK: - Reading Preferences

enum ReadingPreferences {
    enum Keys {
        static let dailyGoalMinutes = "reading_daily_goal_minutes"
        static let reminderEnabled = "reading_reminder_enabled"
        static let reminderHour = "reading_reminder_hour"
        static let reminderMinute = "reading_reminder_minute"
        static let launchDirectlyToReader = "reading_launch_directly_to_reader"
    }

    static let defaultDailyGoalMinutes = 30
    static let dailyGoalRange = 5...180
    static let defaultReminderEnabled = true
    static let defaultReminderHour = 21
    static let defaultReminderMinute = 0
    static let defaultLaunchDirectlyToReader = false
    static let dailyGoalDidChange = Notification.Name("ReadingPreferencesDailyGoalDidChange")

    static var dailyGoalMinutes: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: Keys.dailyGoalMinutes)
            guard stored > 0 else { return defaultDailyGoalMinutes }
            return min(max(stored, dailyGoalRange.lowerBound), dailyGoalRange.upperBound)
        }
        set {
            let clamped = min(max(newValue, dailyGoalRange.lowerBound), dailyGoalRange.upperBound)
            UserDefaults.standard.set(clamped, forKey: Keys.dailyGoalMinutes)
            NotificationCenter.default.post(name: dailyGoalDidChange, object: clamped)
        }
    }

    static var reminderEnabled: Bool {
        get { storedBool(Keys.reminderEnabled, default: defaultReminderEnabled) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.reminderEnabled) }
    }

    static var reminderHour: Int {
        get { storedInt(Keys.reminderHour, default: defaultReminderHour, range: 0...23) }
        set { UserDefaults.standard.set(min(max(newValue, 0), 23), forKey: Keys.reminderHour) }
    }

    static var reminderMinute: Int {
        get { storedInt(Keys.reminderMinute, default: defaultReminderMinute, range: 0...59) }
        set { UserDefaults.standard.set(min(max(newValue, 0), 59), forKey: Keys.reminderMinute) }
    }

    static var launchDirectlyToReader: Bool {
        get { storedBool(Keys.launchDirectlyToReader, default: defaultLaunchDirectlyToReader) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.launchDirectlyToReader) }
    }

    private static func storedBool(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.bool(forKey: key)
    }

    private static func storedInt(_ key: String, default fallback: Int, range: ClosedRange<Int>) -> Int {
        guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
        let value = UserDefaults.standard.integer(forKey: key)
        return range.contains(value) ? value : fallback
    }
}

// MARK: - Reusable Styles and Helpers

struct PremiumButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct CardStyleModifier: ViewModifier {
    @Environment(\.colorScheme) var colorScheme

    func body(content: Self.Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppColors.cardCornerRadius, style: .continuous)
        content
            .background(AppColors.cardBackground, in: shape)
            .overlay(shape.stroke(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04), lineWidth: 1))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.04), radius: colorScheme == .dark ? 0 : 12, x: 0, y: colorScheme == .dark ? 0 : 6)
    }
}

extension View {
    func cardStyle() -> some View { modifier(CardStyleModifier()) }
}

// MARK: - Unified Desk View (Hero Reading Desk + Editorial Bookshelf)

private struct DeskPaywallPresentation: Identifiable {
    let id = UUID()
    let context: PaywallContext
    let source: String
}

struct HomeView: View {
    @ObservedObject var viewModel: HomeViewModel
    weak var delegate: HomeModuleDelegate?
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var publicLibraryAvailability = PublicLibraryAvailabilityService.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var shelfFilterNamespace
    @FocusState private var searchFocused: Bool

    @State private var openingBookID: Book.Id?
    @State private var showOpeningProgress = false
    @State private var liftedBookID: Book.Id?
    @State private var coverPlaces = CoverPlaces()
    @State private var isImporting = false
    @State private var showImportProgress = false
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var paywallPresentation: DeskPaywallPresentation?
    @State private var isInSight = false
    @State private var hasOfferedPro = false
    @State private var proOffer: ProResolvedOffer?
    @State private var suggestedTime: (hour: Int, minute: Int)?
    @State private var proEnd: Date?

    @State private var isSearchVisible = false
    @State private var isEditingShelf = false
    @State private var selectedBookIds: Set<Int64> = []
    @State private var booksPendingDeletion: [Book] = []
    @State private var showDeleteAlert = false
    @State private var showSettingsSheet = false
    @State private var showAddContentSheet = false
    @State private var showWhatsNewSheet = false
    @State private var preparingSample = false
    @State private var pendingAddContentAction: (() -> Void)?
    @State private var offeredLink: Int?
    @AppStorage("deskLastOfferedLink") private var lastOfferedLink = -1

    private var featured: Book? {
        ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: viewModel.allBooks, lastReadBookId: viewModel.lastReadBook?.id, arrivals: viewModel.arrivals
        )
    }

    private var browsingAll: Bool { !isEditingShelf && !isSearchVisible && viewModel.shelfFilter == .all }
    private var hasBottomStatusBar: Bool { viewModel.pendingDeletionCount > 0 || proPurchase.shouldShowWelcomeOfferDeskBar }
    private func bottomControlPadding(_ layout: PaintedLayout) -> CGFloat {
        (layout.isWide ? 0 : max(layout.insets.bottom + 8, 56)) + (hasBottomStatusBar ? 68 : 0)
    }

    var body: some View {
        VerticalBarAwareReader { hasVerticalBar in
            ZStack(alignment: .bottom) {
                Group {
                    if !viewModel.hasLoadedBooks {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if viewModel.isEmpty {
                        welcomeDesk(showsInlineActions: !hasVerticalBar)
                    } else if viewModel.allBooks.count == 1, browsingAll, let book = featured,
                              OnboardingSamplePublication.isSampleBook(book) {
                        firstBookDesk(book, showsInlineActions: !hasVerticalBar)
                    } else {
                        desk(showsInlineActions: !hasVerticalBar)
                    }
                }
                .disabled(openingBookID != nil)

                bottomDeskBar.padding(.horizontal, 20).padding(.bottom, 12)

                if showOpeningProgress, openingBookID != nil, liftedBookID == nil {
                    ProgressView("desk_opening").padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                }
            }
            .sheet(isPresented: $showAddContentSheet, onDismiss: {
                let action = pendingAddContentAction
                pendingAddContentAction = nil
                action?()
            }) {
                AddContentSheet(
                    onOpenPublicLibrary: publicLibraryAvailability.isAvailable ? deferAdd { delegate?.homeDidRequestPublicLibrary() } : nil,
                    onImportWebArticle: deferAdd { delegate?.homeDidRequestWebArticleImport(initialURL: nil, autoStart: false) },
                    onImportLocalFiles: deferAdd { delegate?.homeDidRequestImportLocalFiles() },
                    onOpenWebDAV: deferAdd { delegate?.homeDidRequestWebDAV() },
                    onOpenWiFiTransfer: deferAdd { delegate?.homeDidRequestWiFiTransfer() },
                    onOpenDeviceTransfer: deferAdd { delegate?.homeDidRequestDeviceTransfer(books: viewModel.allBooks) },
                    onOpenOPDS: deferAdd { delegate?.homeDidRequestOPDSFeeds() }
                )
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button(homeL10n("add_content_sheet_title"), systemImage: "plus", action: openAddContent)
                Button(homeL10n("settings_title"), systemImage: "gearshape", action: openSettings)
            }
        }
        .background(AppColors.paper.ignoresSafeArea())
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onAppear {
            isInSight = true
            viewModel.statsRefreshID = UUID()
            viewModel.refreshContinueReading()
            suggest()
            lookForCopiedLink()
        }
        .onDisappear {
            isInSight = false
            suggestedTime = nil
            proEnd = nil
            if offeredLink != nil { answerLink(false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .onReceive(NotificationCenter.default.publisher(for: .readingStatsDidChange)) { _ in
            viewModel.statsRefreshID = UUID()
            suggest()
        }
        .onChange(of: proPurchase.subscriptionStatus) { suggest() }
        .onReceive(NotificationCenter.default.publisher(for: .proAccessDidChange)) { _ in suggest() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            lookForCopiedLink()
            Task { @MainActor in
                if proPurchase.subscriptionStatus.isAutoRenewingSubscription {
                    _ = await proPurchase.refreshSubscriptionStatus(forceRefresh: true)
                }
                suggest()
            }
        }
        .onChange(of: viewModel.trialCancelOfferSource) { _, source in
            guard let source else { return }
            viewModel.trialCancelOfferSource = nil
            Task { @MainActor in
                if let offer = await proPurchase.resolveCancelRetentionOffer(forceRefresh: true) {
                    if let end = proPurchase.subscriptionStatus.expirationDate {
                        ProDeskNotice.markNoticed(.leaving, end: end)
                    }
                    showOffer(offer)
                } else {
                    viewModel.proStatusSource = source
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .deskImportDidChange)) { isImporting = $0.object as? Bool ?? false }
        .sheet(item: $paywallPresentation) { PaywallView(context: $0.context, analyticsSource: $0.source) }
        .sheet(item: $proOffer) { offer in
            if offer.kind == .winBack {
                AbandonedCheckoutRescueSheet(offer: offer, analyticsSource: "desk", decline: "rescue_offer_other_plans",
                                             onDecline: { offerPro(.ended, source: "desk_pro_ended") }) {}
            } else {
                AbandonedCheckoutRescueSheet(offer: offer, analyticsSource: "desk") {}
            }
        }
        .sheet(isPresented: Binding(get: { viewModel.proStatusSource != nil }, set: { if !$0 { viewModel.proStatusSource = nil } })) {
            ProStatusView(source: viewModel.proStatusSource ?? "")
        }
        .sheet(isPresented: $showWhatsNewSheet) { RemoteBlindTapWhatsNewSheet() }
        .settingsSheet(isPresented: $showSettingsSheet)
        .alert(homeL10n("library_delete_confirm_title"), isPresented: $showDeleteAlert) {
            Button(homeL10n("library_delete_button"), role: .destructive) {
                let targets = booksPendingDeletion
                booksPendingDeletion = []
                isEditingShelf = false
                selectedBookIds.removeAll()
                viewModel.stageDeletion(targets, delay: UIAccessibility.isVoiceOverRunning ? .seconds(15) : .seconds(7)) { [weak delegate] books in
                    await delegate?.homeDidRequestDeleteBooks(books) ?? books
                }
            }
            Button(homeL10n("cancel_button"), role: .cancel) { booksPendingDeletion = [] }
        } message: {
            Text(homeL10n("library_delete_confirm_message", booksPendingDeletion.count))
        }
        .alert("library_error_bookDeletionFailed", isPresented: Binding(
            get: { !viewModel.deletionFailures.isEmpty },
            set: { if !$0 { viewModel.deletionFailures = [] } }
        )) {
            Button("ok_button", role: .cancel) { viewModel.deletionFailures = [] }
        } message: {
            Text(viewModel.deletionFailures.map(\.title).joined(separator: "\n"))
        }
        .task(id: openingBookID) {
            guard openingBookID != nil else { return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            showOpeningProgress = true
        }
        .task(id: isImporting) {
            if isImporting { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { showImportProgress = isImporting }
        }
    }

    @ViewBuilder
    private var bottomDeskBar: some View {
        if isEditingShelf { editingDeleteBar }
        else if viewModel.pendingDeletionCount > 0 { undoBar }
        else if showImportProgress { importBar.transition(.opacity) }
        else if let proEnd { proBar(proEnd).transition(.opacity) }
        else if proPurchase.shouldShowWelcomeOfferDeskBar, let offerRemaining = proPurchase.welcomeOfferState.remainingTimeText() {
            welcomeOfferBar(offerRemaining).transition(.opacity)
        } else if let suggestedTime { reminderBar(suggestedTime).transition(.opacity) }
        else if offeredLink != nil, !viewModel.isEmpty { linkBar.transition(.opacity) }
    }

    private func deferAdd(_ action: @escaping () -> Void) -> () -> Void { { pendingAddContentAction = action } }
    private func openAddContent() {
        homeImpact()
        showAddContentSheet = true
    }

    private func openSettings() {
        homeImpact()
        showSettingsSheet = true
    }

    // MARK: - The desk

    private func desk(showsInlineActions: Bool) -> some View {
        PaintedReader { layout in
            let shortest = browsingAll ? shortestDesk(layout) : layout.headerBottom + 36
            PaintedTab(layout: layout, title: "desk_title",
                       artHeight: shortest...(browsingAll ? max(shortest, layout.size.height * 0.625) : shortest), overlap: browsingAll ? 18 : 0) {
                deskScene(layout).paintedEdges(layout)
            } actions: {
                deskActions(layout, showsInlineActions: showsInlineActions)
            } page: {
                VStack(alignment: .leading, spacing: 14) {
                    if browsingAll, let book = featured { currentBook(book, layout: layout) }
                    shelfSection(layout)
                }
                .padding(.bottom, isEditingShelf || hasBottomStatusBar ? 76 : 0)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: browsingAll)
        }
    }

    private func firstBookDesk(_ book: Book, showsInlineActions: Bool) -> some View {
        let current = LastReadBook(book: book)
        return PaintedReader { layout in
            let page = PaintedPage(layout: layout) {
                deskScene(layout).paintedEdges(layout).overWords(layout)
                    .frame(minHeight: layout.isWide ? nil : standingBook(layout))
            } words: {
                PaintedWords(title: current.title, layout: layout, isBook: true) {
                    let status = bookStatus(book)
                    ViewThatFits(in: .horizontal) { Text(status); Text(status.replacingOccurrences(of: " · ", with: "\n")) }
                        .font(layout.textFont).foregroundStyle(.primary.opacity(0.62))
                }
            } controls: {
                VStack(spacing: 10) {
                    Button { open(current.id) } label: { Text(openKey(current)) }
                        .buttonStyle(PaintedButtonStyle()).accessibilityIdentifier("desk.read")
                    importLink
                }
                .padding(.top, 26).padding(.bottom, bottomControlPadding(layout))
            }
            .overlay(alignment: .top) { paintedHeader(layout, showsInlineActions: showsInlineActions) }

            if layout.isWide { page } else { ViewThatFits(in: .vertical) { page; ScrollView(showsIndicators: false) { page } } }
        }
    }

    private static let bookTop: CGFloat = 0.285
    private static let deskEdge: CGFloat = 0.82
    private func bookTop(_ layout: PaintedLayout) -> CGFloat { layout.headerBottom + 20 }
    private func deskSide(_ layout: PaintedLayout) -> CGFloat { max(layout.paintingWidth, bookTop(layout) / Self.bookTop) }
    private func standingBook(_ layout: PaintedLayout) -> CGFloat { (bookTop(layout) + 0.415 * deskSide(layout)) / 0.86 }
    private func shortestDesk(_ layout: PaintedLayout) -> CGFloat {
        max(standingBook(layout), min(layout.size.height * 0.56, (bookTop(layout) + (Self.deskEdge - Self.bookTop) * deskSide(layout)) / 0.86))
    }

    private func deskScene(_ layout: PaintedLayout) -> some View {
        GeometryReader { proxy in
            let height = max(1, proxy.size.height)
            let side = browsingAll ? deskSide(layout) : layout.size.width * 1.35
            let top = bookTop(layout) + max(0, height - shortestDesk(layout)) * 0.4
            PaintedScene(name: "DeskStand", scale: layout.isWide ? 1.02 : max(1.02, side / height),
                         point: layout.isWide ? .center : UnitPoint(x: 0.5, y: Self.bookTop),
                         spot: layout.isWide ? .center : UnitPoint(x: 0.5, y: top / height)) { side in
                if let book = featured, browsingAll || layout.isWide {
                    let current = LastReadBook(book: book)
                    Button { open(current.id) } label: {
                        DeskBookCoverView(bookId: current.id, title: current.title, author: current.cleanAuthors, coverPath: current.coverPath, maxPixelSize: 900)
                            .frame(width: side * 0.25, height: side * 0.375)
                            .boundCover()
                            .overlay {
                                LinearGradient(colors: [Color(red: 1, green: 0.77, blue: 0.43).opacity(0.30),
                                                        Color(red: 0.08, green: 0.06, blue: 0.24).opacity(0.16)],
                                               startPoint: .leading, endPoint: .trailing)
                                    .blendMode(.multiply)
                            }
                            .shadow(color: Color(red: 0.16, green: 0.07, blue: 0.02).opacity(0.45), radius: 9, x: 5, y: 8)
                            .opacity(liftedBookID == current.id ? 0 : 1)
                            .background(CoverPlace(id: current.id, places: coverPlaces))
                    }
                    .accessibilityLabel(Text(current.title)).accessibilityHint(Text(openKey(current)))
                    .contextMenu { bookContextMenu(for: book) }
                    .id(current.id).transition(.opacity)
                    .offset(x: side * 0.375, y: side * Self.bookTop)
                }
            }
        }
    }

    private func currentBook(_ book: Book, layout: PaintedLayout) -> some View {
        let current = LastReadBook(book: book), arrivals = viewModel.arrivals.count
        let isStacked = typeSize.isAccessibilitySize || layout.pageWidth < 300
        let row = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 16))
        return row {
            VStack(alignment: .leading, spacing: 3) {
                if arrivals > 0 {
                    Text(arrivals == 1 ? homeL10n("desk_new_book") : homeL10n("desk_new_books_format", arrivals))
                        .font(.footnote.weight(.semibold)).foregroundStyle(AppColors.accentBlue)
                }
                Text(current.title)
                    .font(.system(layout.titleScale > 1 ? .largeTitle : layout.titleScale < 1 ? .title2 : .title, design: .serif, weight: .bold))
                    .foregroundStyle(AppColors.primaryText).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Text(bookStatus(book)).font(.subheadline).foregroundStyle(AppColors.secondaryText).lineLimit(isStacked ? 2 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { open(current.id) } label: {
                Text(openKey(current)).font(.headline).lineLimit(1).padding(.horizontal, 22)
                    .frame(maxWidth: isStacked ? .infinity : nil, minHeight: 50)
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 17))
            }
            .fixedSize(horizontal: !isStacked, vertical: true)
            .accessibilityIdentifier("desk.read")
        }
    }

    private func bookStatus(_ book: Book) -> String {
        let current = LastReadBook(book: book)
        let progress: String? = current.isFinished ? homeL10n("home_finished_label")
            : current.displayProgression > 0 ? homeL10n("desk_progress_format", percent(current.displayProgression)) : nil
        return [current.cleanAuthors, progress].compactMap { $0 }.joined(separator: " · ")
    }

    private func percent(_ progress: Double) -> String {
        max(0.01, progress).formatted(.percent.precision(.fractionLength(0)).locale(AppAppearancePreferences.locale))
    }

    private func openKey(_ book: LastReadBook) -> LocalizedStringKey {
        book.isFinished ? "home_reread_button" : book.displayProgression == 0 ? "tour_read_sample" : "desk_open_continue_button"
    }

    private func open(_ id: Book.Id) {
        guard openingBookID == nil, let delegate else { return }
        openingBookID = id
        viewModel.noteBookOpened()
        homeImpact()
        Task { @MainActor in
            let opening = await liftCover(of: id)
            defer {
                showOpeningProgress = false
                openingBookID = nil
                liftedBookID = nil
            }
            await delegate.homeDidSelectContinueReading(bookId: id)
            opening?.close()
        }
    }

    private func liftCover(of id: Book.Id) async -> BookOpening? {
        guard !reduceMotion, !PagePilotReaderHost.isMac, !UIAccessibility.isVoiceOverRunning,
              let book = viewModel.allBooks.first(where: { $0.id == id }),
              let place = coverPlaces.place(of: id), let window = place.window else { return nil }
        let author = homeCleanAuthor(book.authors)
        let page = await ReaderThemeAppearance.nextPage(systemStyle: colorScheme == .dark ? .dark : .light)
        guard let picture = await DeskBookCoverView.picture(of: book, author: author, scale: window.screen.scale) else { return nil }
        liftedBookID = id
        return BookOpening(cover: picture, title: book.title, author: author,
                           from: place.convert(place.bounds, to: window), page: page, in: window)
    }

    // MARK: - Status & Prompt Bars

    private var importBar: some View {
        HStack(spacing: 10) { ProgressView(); Text("desk_importing") }.padding(.horizontal, 20).homeFloatingBar(maxWidth: nil)
    }

    private var undoBar: some View {
        HStack(spacing: 10) {
            if viewModel.isCommittingDeletion {
                ProgressView()
                Text("desk_removing")
            } else {
                Image(systemName: "trash")
                Text(homeL10n("desk_removed_format", viewModel.pendingDeletionCount))
                Spacer(minLength: 0)
                Button {
                    viewModel.undoDeletion()
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    Text("desk_undo").fontWeight(.bold).frame(minWidth: 52, minHeight: 46).contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 16).homeFloatingBar()
    }

    private func reminderBar(_ time: (hour: Int, minute: Int)) -> some View {
        let date = Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
        let clock = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppAppearancePreferences.locale))
        return questionBar(homeL10n("desk_reminder_question", clock), yes: "desk_reminder_yes") { wantsReminder in
            withAnimation(.easeOut(duration: 0.2)) { suggestedTime = nil }
            Task { await ReadingReminderScheduler.shared.answer(wantsReminder, hour: time.hour, minute: time.minute) }
        }
    }

    private func proBar(_ end: Date) -> some View {
        let renews = proPurchase.subscriptionStatus.willRenew
        return questionBar(homeL10n(renews ? "pro_trial_until" : "pro_until", end.dayText), yes: renews ? "desk_pro_look" : "pro_keep") { looks in
            withAnimation(.easeOut(duration: 0.2)) { proEnd = nil }
            ProDeskNotice.markNoticed(.endsSoon(end), end: end)
            if looks { viewModel.proStatusSource = "desk_bar" }
        }
    }

    private func welcomeOfferBar(_ remaining: String) -> some View {
        questionBar(homeL10n("desk_welcome_offer_active", remaining), yes: "desk_welcome_offer_cta") { wantsOffer in
            if wantsOffer {
                Task { @MainActor in
                    if let offer = await proPurchase.resolveWelcomeSpecialOffer(activateIfEligible: false) {
                        Analytics.shared.log(.welcomeSpecialOfferShown(
                            productID: offer.targetProductID,
                            referenceProductID: offer.referenceDisplayPrice,
                            savingsPercent: offer.savingsPercent,
                            source: "desk_welcome_offer_bar"
                        ))
                        proOffer = offer
                    } else {
                        offerPro(.general, source: "desk_welcome_offer_bar")
                    }
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { proPurchase.dismissWelcomeOfferDeskBar() }
            }
        }
    }

    private var linkBar: some View {
        questionBar(homeL10n("desk_clipboard_web_title"), yes: "desk_clipboard_web_action", answer: answerLink)
    }

    private func questionBar(_ question: String, yes: LocalizedStringKey, answer: @escaping (Bool) -> Void) -> some View {
        let isStacked = typeSize.isAccessibilitySize
        let row = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return row {
            Text(question).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Button { answer(true) } label: {
                    Text(yes).fontWeight(.bold).padding(.horizontal, isStacked ? 0 : 8)
                        .frame(maxWidth: isStacked ? .infinity : nil, minHeight: 46, alignment: .leading).contentShape(Rectangle())
                }
                Button { answer(false) } label: {
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(AppColors.secondaryText)
                        .frame(width: 34, height: 46).contentShape(Rectangle())
                }
                .accessibilityLabel(Text("close_button"))
            }
        }
        .padding(.vertical, 4).padding(.leading, 16).padding(.trailing, 6).homeFloatingBar()
    }

    // MARK: - Proactive Suggestions

    private var hasActiveModalPresentation: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    private var isFree: Bool {
        isInSight && openingBookID == nil && paywallPresentation == nil && proOffer == nil && viewModel.proStatusSource == nil
            && !showSettingsSheet && !showAddContentSheet && !showWhatsNewSheet
            && !showDeleteAlert && !isEditingShelf && !hasActiveModalPresentation
    }

    private func suggest() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard isFree, !Self.isAutomated else { return }
            if UIDevice.current.userInterfaceIdiom == .phone, RemoteControlWhatsNewPolicy.shouldShowWhatsNew() {
                showWhatsNewSheet = true
                return
            }
            proPurchase.checkWelcomeOfferExpiration()
            #if DEBUG
            let forceTrialCancel = ProcessInfo.processInfo.arguments.contains("-ForceShowTrialCancelOffer")
            if forceTrialCancel, !hasOfferedPro, let offer = await proPurchase.resolveCancelRetentionOffer() {
                guard isFree else { return }
                showOffer(offer)
                return
            }
            #endif
            let status = proPurchase.subscriptionStatus
            let notice = ProDeskNotice.notice(for: status, wantsTrialReminder: ReadingReminderScheduler.shared.wantsTrialReminder,
                                              lastNoticed: ProDeskNotice.lastNoticed())
            if status.isCancelledPendingExpiry, let end = status.expirationDate,
               ProDeskNotice.lastNoticed()[ProDeskNotice.key(.leaving)] != end,
               let offer = await proPurchase.resolveCancelRetentionOffer() {
                guard isFree else { return }
                ProDeskNotice.markNoticed(.leaving, end: end)
                showOffer(offer)
            } else if notice == .ended, !proPurchase.hasProAccess, let end = status.expirationDate {
                let offer = status.hasBillingIssue ? nil : await proPurchase.resolveWinBackOffer()
                guard isFree else { return }
                ProDeskNotice.markNoticed(.ended, end: end)
                if status.isInTrial { Analytics.shared.log(.trialExpired) }
                if let offer { showOffer(offer) } else { offerPro(.ended, source: "desk_pro_ended") }
            } else if InactivitySpecialOfferPolicy.canPresentNow(
                hasProAccess: proPurchase.hasProAccess,
                hasSeenOnboarding: UserDefaults.standard.bool(forKey: "hasSeenOnboarding"),
                alreadyShownInSession: hasOfferedPro
            ), let offer = await proPurchase.resolveComebackSpecialOffer() {
                guard isFree else { return }
                InactivitySpecialOfferPolicy.markPresented()
                showOffer(offer)
            } else if case let .endsSoon(end) = notice {
                guard isFree else { return }
                withAnimation(.easeOut(duration: 0.2)) { proEnd = end }
            } else if isFree, !hasOfferedPro,
                      DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                          hasProAccess: proPurchase.hasProAccess,
                          isWelcomeOfferActive: proPurchase.isWelcomeOfferActive
                      ) {
                offerPro(.general, source: DayZeroOnboardingPaywallPolicy.analyticsSource)
            } else if isFree, let moment = offerMoment {
                let key = PostReadingTrialOfferPolicy.key(moment)
                PostReadingTrialOfferPolicy.markShown(key)
                offerPro(.postReadingOffer(moment), source: moment == .firstReading ? "post_first_reading_offer" : "desk_" + key)
            } else if shouldPresentReadingMilestonePaywall {
                offerPro(.general, source: ReadingMilestonePaywallPolicy.analyticsSource)
            } else if isFree, !hasOfferedPro, await ReadingReminderScheduler.shared.shouldAskNow(todayReadingSeconds: viewModel.todayReadingSeconds), isInSight {
                let isChosen = UserDefaults.standard.object(forKey: ReadingPreferences.Keys.reminderHour) != nil
                withAnimation(.easeOut(duration: 0.2)) {
                    suggestedTime = isChosen ? (ReadingPreferences.reminderHour, ReadingPreferences.reminderMinute) : ReadingReminderPolicy.suggestedTime(Date())
                }
            }
        }
    }

    private func showOffer(_ offer: ProResolvedOffer) {
        hasOfferedPro = true
        Analytics.shared.log(.retentionOfferShown(productID: offer.targetProductID, kind: offer.kind.rawValue, savingsPercent: offer.savingsPercent))
        proOffer = offer
    }

    private func offerPro(_ context: PaywallContext, source: String) {
        hasOfferedPro = true
        paywallPresentation = DeskPaywallPresentation(context: context, source: source)
    }

    private static let isAutomated = !Set(ProcessInfo.processInfo.arguments)
        .isDisjoint(with: ["-AutoDismissOnboarding", "-SkipPostReadingOffer", "-ShowPaywall"])

    private var offerMoment: PostReadingTrialOfferPolicy.Moment? {
        let hasActivatedCoreValue = OnboardingSamplePublication.hasRealUserBook(in: viewModel.allBooks)
            || OnboardingProgressStore().load(platform: .iPhone).isWatchSetupComplete
        return PostReadingTrialOfferPolicy.moment(
            hasProAccess: proPurchase.hasProAccess, todayReadingSeconds: viewModel.todayReadingSeconds, daysRead: viewModel.daysRead,
            hasFinishedBook: viewModel.lastReadBook?.isFinished == true, hasActivatedCoreValue: hasActivatedCoreValue,
            shown: PostReadingTrialOfferPolicy.shown()
        )
    }

    private var shouldPresentReadingMilestonePaywall: Bool {
        guard isFree, !hasOfferedPro,
              UserDefaults.standard.bool(forKey: "hasSeenOnboarding") else { return false }
        if let lastPaywall = PostReadingTrialOfferPolicy.shown()["paywall"],
           Date().timeIntervalSince(lastPaywall) < 2 * 86_400 {
            return false
        }
        let summary = viewModel.readingSummary
        return ReadingMilestonePaywallPolicy.shouldPresentNow(
            hasProAccess: proPurchase.hasProAccess,
            distinctReadingDays: summary.activeDays,
            cumulativeReadingSeconds: summary.totalSeconds,
            isWelcomeOfferActive: proPurchase.isWelcomeOfferActive
        )
    }

    // MARK: - Header Actions

    private func readingTimeButton(onPainting: Bool) -> some View {
        let minutes = viewModel.formattedReadingTime
        let progress = min(1, Double(viewModel.todayReadingSeconds) / Double(max(1, viewModel.dailyReadingGoalMinutes) * 60))
        return Button {
            homeImpact()
            delegate?.homeDidRequestJournal()
        } label: {
            HStack(spacing: 6) {
                let ring = onPainting ? Color.white : AppColors.accentBlue
                ZStack {
                    Circle().stroke(ring.opacity(onPainting ? 0.34 : 0.20), lineWidth: 2.2)
                    Circle().trim(from: 0, to: progress).stroke(ring, style: StrokeStyle(lineWidth: 2.2, lineCap: .round)).rotationEffect(.degrees(-90))
                    if progress >= 1 { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)) }
                }
                .frame(width: 15, height: 15).foregroundStyle(ring)

                ViewThatFits(in: .horizontal) { Text(minutes).fixedSize(); EmptyView() }
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(onPainting ? .white : AppColors.primaryText)
            }
            .padding(.horizontal, 11).frame(height: 36)
            .background(onPainting ? Color.paintedGlass : AppColors.cardBackground, in: Capsule())
            .overlay(Capsule().stroke(Color.paintedRim(onPainting, colorScheme), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(onPainting || colorScheme == .dark ? 0 : 0.035), radius: 6, y: 2)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(homeL10n("home_reading_time_today", minutes)))
        .accessibilityHint(Text("home_streak_a11y_hint"))
        .accessibilityIdentifier("desk.readingTime")
    }

    private func paintedHeader(_ layout: PaintedLayout, showsInlineActions: Bool) -> some View {
        HStack(spacing: 2) {
            PaintedTitle("desk_title")
            Spacer(minLength: 6)
            deskActions(layout, showsInlineActions: showsInlineActions)
        }
        .buttonStyle(PremiumButtonStyle())
        .paintedHeaderPlace(layout)
    }

    @ViewBuilder
    private func deskActions(_ layout: PaintedLayout, showsInlineActions: Bool) -> some View {
        if viewModel.hasReadBefore, !viewModel.isEmpty {
            readingTimeButton(onPainting: !layout.isWide).padding(.trailing, showsInlineActions ? 2 : 0)
        }
        if showsInlineActions {
            Button(action: openAddContent) { RoundIcon(name: "plus", onPainting: !layout.isWide) }
                .accessibilityLabel(Text("add_content_sheet_title"))
            Button(action: openSettings) { RoundIcon(name: "gearshape", onPainting: !layout.isWide) }
                .accessibilityLabel(Text("settings_title")).padding(.trailing, -4)
        }
    }

    private var importLink: some View {
        Button { showAddContentSheet = true } label: {
            Text("home_import_button").font(.body.weight(.medium)).foregroundStyle(AppColors.accentBlue)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    // MARK: - The shelf

    private func shelfSection(_ layout: PaintedLayout) -> some View {
        let books = viewModel.filteredBooks.filter { !browsingAll || $0.id != featured?.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                PaintedHeading("desk_bookshelf_section")

                let userBookCount = OnboardingSamplePublication.userBookCount(in: viewModel.allBooks)
                if !proPurchase.hasProAccess, userBookCount >= ProPurchaseManager.freeBookLimit - 1, layout.pageWidth >= 300 {
                    let limit = ProPurchaseManager.freeBookLimit
                    QuotaPill(count: userBookCount, limit: limit, label: homeL10n("library_book_limit_message", limit)) {
                        paywallPresentation = DeskPaywallPresentation(context: .bookLimit, source: "desk_shelf_quota_pill")
                    }
                }

                Spacer(minLength: 8)

                if isEditingShelf {
                    Button(homeL10n("cancel_button")) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            isEditingShelf = false
                            selectedBookIds.removeAll()
                        }
                    }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(AppColors.accentBlue).frame(minHeight: 44)
                } else {
                    shelfTools
                }
            }

            if viewModel.shelfFilter != .all, !isEditingShelf { shelfFilterPillsRow }

            if isSearchVisible {
                PaintedSearchField(prompt: "library_search_placeholder", text: $viewModel.searchQuery)
                    .focused($searchFocused).onAppear { searchFocused = true }
                    .padding(.bottom, 8).transition(.opacity.combined(with: .move(edge: .top)))
            }

            if books.isEmpty {
                if browsingAll { singleBookShelfPrompt } else { filteredEmptyView }
            } else if viewModel.viewMode == .list || typeSize.isAccessibilitySize {
                LazyVStack(spacing: 0) {
                    ForEach(books, id: \.url) { book in
                        if book.url != books.first?.url { Divider() }
                        shelfBookListRow(book)
                    }
                }
            } else {
                let width = max(1, layout.pageWidth)
                let columns = DuoLayoutPolicy.bookshelfColumnCount(for: width)
                let coverWidth = (width - CGFloat(columns - 1) * 14) / CGFloat(columns)
                ShelfRows(items: books, id: \.url, columns: columns, width: coverWidth) { shelfBook($0, width: coverWidth) }
            }
        }
    }

    private var shelfTools: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    isSearchVisible.toggle()
                    if !isSearchVisible { viewModel.searchQuery = "" }
                }
            } label: {
                HeadingIcon(name: isSearchVisible ? "xmark.circle.fill" : "magnifyingglass", isOn: isSearchVisible)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(homeL10n(isSearchVisible ? "cancel_button" : "library_search_placeholder"))

            Menu {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        isEditingShelf = true
                        isSearchVisible = false
                        viewModel.searchQuery = ""
                        selectedBookIds.removeAll()
                    }
                } label: { Label(homeL10n("library_select_books"), systemImage: "checkmark.circle") }
                    .disabled(viewModel.pendingDeletionCount > 0)

                Picker(selection: $viewModel.shelfFilter) {
                    ForEach(DeskShelfFilter.allCases) { filter in
                        Text(verbatim: "\(filter.title) (\(viewModel.count(for: filter)))").tag(filter)
                    }
                } label: { Label(homeL10n("desk_filter_menu"), systemImage: "line.3.horizontal.decrease") }
                    .pickerStyle(.menu)

                Menu {
                    ForEach(DeskViewMode.allCases, id: \.self) { mode in
                        Button { viewModel.viewMode = mode } label: {
                            Label(homeL10n(mode.titleKey), systemImage: viewModel.viewMode == mode ? "checkmark" : mode.symbol)
                        }
                    }
                } label: { Label(homeL10n("library_view_mode_title"), systemImage: "square.grid.2x2") }

                Menu {
                    ForEach(DeskSortMode.allCases) { mode in
                        Button { viewModel.sortMode = mode } label: {
                            Label(mode.title, systemImage: viewModel.sortMode == mode ? "checkmark" : mode.symbol)
                        }
                    }
                } label: { Label(homeL10n("library_sort_title_menu"), systemImage: "arrow.up.arrow.down") }
            } label: { HeadingIcon(name: "ellipsis") }
        }
        .padding(.trailing, -12)
    }

    private var shelfFilterPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(DeskShelfFilter.allCases) { filter in
                    let isSelected = viewModel.shelfFilter == filter, count = viewModel.count(for: filter)
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84)) { viewModel.shelfFilter = filter }
                    } label: {
                        Text(count > 0 ? "\(filter.title) \(count)" : filter.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium)).monospacedDigit()
                            .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.secondaryText)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background {
                                if isSelected {
                                    Capsule().fill(AppColors.primaryButtonFill)
                                        .matchedGeometryEffect(id: "shelfFilterPill", in: shelfFilterNamespace)
                                } else {
                                    Capsule().fill(AppColors.cardBackground)
                                }
                            }
                            .overlay(Capsule().stroke(isSelected ? .clear : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.75))
                            .frame(minHeight: 36).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func shelfBook(_ book: Book, width: CGFloat) -> some View {
        let isSelected = book.id.map { selectedBookIds.contains($0.rawValue) } ?? false
        let author = homeCleanAuthor(book.authors), status = shelfStatus(book)
        return Button { handleBookTap(book) } label: {
            VStack(alignment: .leading, spacing: 1) {
                DeskBookCoverView(bookId: book.id, title: book.title, author: author, coverPath: book.coverPath, maxPixelSize: 480)
                    .frame(width: width, height: width * 1.5)
                    .boundCover(selected: isSelected)
                    .opacity(liftedBookID != nil && liftedBookID == book.id ? 0 : 1)
                    .background(CoverPlace(id: book.id, places: coverPlaces))
                    .overlay(alignment: .topTrailing) {
                        if isEditingShelf {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3.weight(.semibold)).symbolRenderingMode(.palette)
                                .foregroundStyle(.white, AppColors.actionFill)
                                .background(.black.opacity(0.28), in: Circle()).padding(5)
                        }
                    }
                    .padding(.bottom, 15)

                Text(book.title).font(.caption.weight(.medium)).foregroundStyle(AppColors.primaryText)
                Text(status).font(.caption2).monospacedDigit().foregroundStyle(AppColors.secondaryText)
            }
            .lineLimit(1).frame(width: width, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityLabel(Text([book.title, author].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text(status))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 6))
        .contextMenu { bookContextMenu(for: book) }
    }

    private func shelfStatus(_ book: Book) -> String {
        if book.progression >= ContinueReadingSelector.finishedProgressThreshold { return homeL10n("home_finished_label") }
        return book.progression > 0 ? percent(book.progression) : homeL10n("library_filter_unread")
    }

    private func shelfBookListRow(_ book: Book) -> some View {
        let isSelected = selectedBookIds.contains(book.id?.rawValue ?? -1)
        let cleanAuthor = homeCleanAuthor(book.authors)
        return Button { handleBookTap(book) } label: {
            HStack(spacing: 14) {
                if isEditingShelf {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.tertiaryText)
                }
                Color.clear.frame(width: 62, height: 93)
                    .overlay {
                        DeskBookCoverView(bookId: book.id, title: book.title, author: cleanAuthor, coverPath: book.coverPath, maxPixelSize: 200)
                    }
                    .boundCover()
                    .opacity(liftedBookID != nil && liftedBookID == book.id ? 0 : 1)
                    .background(CoverPlace(id: book.id, places: coverPlaces))

                VStack(alignment: .leading, spacing: 5) {
                    Text(book.title).font(.system(.headline, design: .serif)).foregroundStyle(AppColors.primaryText).lineLimit(2)
                    if let cleanAuthor { Text(cleanAuthor).font(.subheadline).foregroundStyle(AppColors.secondaryText).lineLimit(1) }
                    Text(shelfStatus(book)).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(AppColors.secondaryText)
                }
                Spacer(minLength: 6)
                if !isEditingShelf {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(AppColors.tertiaryText)
                }
            }
            .padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(PremiumButtonStyle())
        .contextMenu { bookContextMenu(for: book) }
    }

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        if let id = book.id {
            Button { open(id) } label: {
                Label(LocalizedStringKey(book.progression == 0 ? "library_context_open" : "home_continue_reading_button"), systemImage: "book.pages")
            }
        }
        Button { delegate?.homeDidRequestBookDetails(book: book) } label: { Label(homeL10n("library_context_details"), systemImage: "info.circle") }
        Button(role: .destructive) {
            booksPendingDeletion = [book]
            showDeleteAlert = true
        } label: {
            Label(homeL10n("delete_button"), systemImage: "trash")
        }
        .disabled(viewModel.pendingDeletionCount > 0 || isEditingShelf)
    }

    private func handleBookTap(_ book: Book) {
        if isEditingShelf {
            guard let id = book.id?.rawValue else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            if selectedBookIds.remove(id) == nil { selectedBookIds.insert(id) }
            return
        }
        guard let id = book.id else { return }
        open(id)
    }

    private var editingDeleteBar: some View {
        let count = selectedBookIds.count
        return HStack(spacing: 12) {
            Button {
                let targets = viewModel.allBooks.filter { book in book.id.map { selectedBookIds.contains($0.rawValue) } ?? false }
                guard !targets.isEmpty else { return }
                booksPendingDeletion = targets
                showDeleteAlert = true
            } label: {
                Text(count > 0 ? homeL10n("library_delete_selected_count", count) : homeL10n("library_delete_books"))
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(Color.red.opacity(count > 0 ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(count == 0).buttonStyle(.plain)
        }
        .padding(12).frame(maxWidth: 520)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.18), radius: 18, y: 8)
    }

    private var singleBookShelfPrompt: some View {
        shelfEmptyCard(icon: "books.vertical", iconSize: 26, messageKey: "add_content_local_subtitle", spacing: 8, verticalPadding: 24) { importLink }
    }

    private var filteredEmptyView: some View {
        shelfEmptyCard(
            icon: viewModel.searchQuery.isEmpty ? "books.vertical" : "magnifyingglass", iconSize: 28,
            messageKey: viewModel.searchQuery.isEmpty ? "library_empty_filtered" : "library_empty_search",
            spacing: 10, verticalPadding: 40
        ) { EmptyView() }
    }

    private func shelfEmptyCard<Extra: View>(
        icon: String, iconSize: CGFloat, messageKey: String, spacing: CGFloat, verticalPadding: CGFloat, @ViewBuilder extra: () -> Extra
    ) -> some View {
        VStack(spacing: spacing) {
            Image(systemName: icon).font(.system(size: iconSize, weight: .light)).foregroundStyle(AppColors.tertiaryText)
            Text(homeL10n(messageKey)).font(.system(size: 14, weight: .medium)).foregroundStyle(AppColors.secondaryText)
                .multilineTextAlignment(.center).padding(.horizontal, 16)
            extra()
        }
        .frame(maxWidth: .infinity).padding(.vertical, verticalPadding).cardStyle()
    }

    // MARK: - Clipboard Link & Welcome Desk

    private func lookForCopiedLink() {
        let count = UIPasteboard.general.changeCount
        guard count != lastOfferedLink else { return }
        UIPasteboard.general.detectPatterns(for: [.probableWebURL]) { result in
            DispatchQueue.main.async {
                let hasLink = (try? result.get())?.contains(.probableWebURL) == true
                withAnimation(.easeOut(duration: 0.2)) { offeredLink = hasLink && isInSight ? count : nil }
            }
        }
    }

    private func answerLink(_ wantsBook: Bool) {
        lastOfferedLink = offeredLink ?? lastOfferedLink
        withAnimation(.easeOut(duration: 0.2)) { offeredLink = nil }
        guard wantsBook else { return }
        homeImpact()
        delegate?.homeDidRequestWebArticleImport(initialURL: UIPasteboard.general.string, autoStart: true)
    }

    private func welcomeDesk(showsInlineActions: Bool) -> some View {
        PaintedReader { layout in
            PaintedPage(layout: layout) {
                Painting(name: "DeskWelcome", focus: layout.isWide
                    ? UnitPoint(x: layout.size.width >= 1000 ? 0.4 : 0.48, y: 0.5)
                    : UnitPoint(x: 0.5, y: 0.72))
                    .paintedEdges(layout).accessibilityHidden(true)
            } words: {
                PaintedWords(title: homeL10n("onboarding_activation_title"), layout: layout) {
                    PaintedText("onboarding_activation_subtitle", font: layout.textFont)
                }
            } controls: {
                VStack(spacing: 10) {
                    Button {
                        guard !preparingSample, let delegate else { return }
                        preparingSample = true
                        Task { @MainActor in
                            defer { preparingSample = false }
                            await delegate.homeDidRequestSample()
                        }
                    } label: {
                        Text("tour_read_sample").opacity(preparingSample ? 0 : 1)
                            .overlay { if preparingSample { ProgressView().tint(AppColors.primaryButtonForeground) } }
                    }
                    .buttonStyle(PaintedButtonStyle())
                    importLink
                }
                .disabled(preparingSample).padding(.top, 26).padding(.bottom, bottomControlPadding(layout))
            }
            .overlay(alignment: .top) { paintedHeader(layout, showsInlineActions: showsInlineActions) }
        }
    }
}

// MARK: - Book covers

struct ShelfRows<Item, ID: Hashable, Cell: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    let columns: Int
    let width: CGFloat
    var gap: CGFloat = 14
    var spacing: CGFloat = 12
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        LazyVStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: gap) {
                    ForEach(items[start..<min(start + columns, items.count)], id: id) { cell($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .shelfBoard(below: width * 1.5)
            }
        }
    }
}

extension View {
    func boundCover(selected: Bool = false) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 4, topTrailingRadius: 4)
        return overlay {
            LinearGradient(stops: [
                .init(color: .white.opacity(0.22), location: 0), .init(color: .black.opacity(0.16), location: 0.022),
                .init(color: .white.opacity(0.12), location: 0.04), .init(color: .clear, location: 0.08),
                .init(color: .clear, location: 0.94), .init(color: .black.opacity(0.10), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(selected ? AppColors.accentBlue : Color.primary.opacity(0.08), lineWidth: selected ? 2.5 : 0.5))
        .shadow(color: Color(red: 0.20, green: 0.11, blue: 0.03).opacity(0.26), radius: 6, y: 5)
    }

    func shelfBoard(below height: CGFloat) -> some View {
        background(alignment: .top) {
            Image(decorative: "ShelfBoard").resizable().frame(height: 9)
                .clipShape(RoundedRectangle(cornerRadius: 1.5))
                .shadow(color: Color(red: 0.27, green: 0.16, blue: 0.05).opacity(0.28), radius: 4, y: 4)
                .padding(.horizontal, -10).offset(y: height)
        }
    }
}

struct DeskBookCoverView: View {
    let bookId: Book.Id?
    let title: String
    let author: String?
    let coverPath: String?
    let maxPixelSize: Int

    @State private var cover: (path: String?, image: UIImage?)?
    private static let loader = CoverImageLoader()

    var body: some View {
        Group {
            if coverPath != nil, cover?.path != coverPath { Color(red: 0.90, green: 0.86, blue: 0.79) }
            else { Self.art(cover?.image, title: title, author: author) }
        }
        .task(id: coverPath) {
            let image = await Self.image(bookId: bookId, coverPath: coverPath, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            cover = (coverPath, image)
        }
    }

    private static func image(bookId: Book.Id?, coverPath: String?, maxPixelSize: Int) async -> UIImage? {
        guard let coverPath, let bookId else { return nil }
        return await loader.load(url: Paths.covers.appendingPath(coverPath, isDirectory: false).url, bookId: bookId.rawValue, maxPixelSize: maxPixelSize)
    }

    @ViewBuilder
    private static func art(_ image: UIImage?, title: String, author: String?) -> some View {
        if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
        else { DeskBookJacket(title: title, author: author) }
    }

    @MainActor
    static func picture(of book: Book, author: String?, scale: CGFloat) async -> UIImage? {
        let image = await image(bookId: book.id, coverPath: book.coverPath, maxPixelSize: 900)
        let renderer = ImageRenderer(content: art(image, title: book.title, author: author).frame(width: 290, height: 435).boundCover())
        renderer.scale = scale
        return renderer.uiImage
    }
}

private final class CoverPlaces {
    final class Place: UIView { var id: Book.Id? }
    let all = NSHashTable<Place>.weakObjects()
    func place(of id: Book.Id) -> Place? { all.allObjects.first { $0.id == id && $0.window != nil } }
}

private struct CoverPlace: UIViewRepresentable {
    let id: Book.Id?
    let places: CoverPlaces

    func makeUIView(context: Context) -> CoverPlaces.Place {
        let view = CoverPlaces.Place()
        view.isUserInteractionEnabled = false
        places.all.add(view)
        return view
    }
    func updateUIView(_ view: CoverPlaces.Place, context: Context) { view.id = id }
}

struct DeskBookJacket: View {
    let title: String
    let author: String?

    var body: some View {
        let seed = GeneratedBookCover.seed(for: title), palette = GeneratedBookCover.palette(for: title)
        GeometryReader { proxy in
            let width = proxy.size.width, ink = Color(uiColor: palette.text)
            LinearGradient(colors: [Color(uiColor: palette.top), Color(uiColor: palette.bottom)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .bottom) {
                    artwork(seed: seed, ink: ink, base: Color(uiColor: palette.bottom)).frame(height: proxy.size.height * 0.52)
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: width * 0.045) {
                        Text(title).font(.system(size: width * 0.15, weight: .semibold, design: .serif))
                            .foregroundStyle(ink).lineLimit(3).minimumScaleFactor(0.7).layoutPriority(1)
                        if let author, width >= 78 {
                            Text(author).font(.system(size: width * 0.083, weight: .medium))
                                .foregroundStyle(Color(uiColor: palette.secondaryText)).lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading).padding(.horizontal, width * 0.095).padding(.top, width * 0.115)
                    .frame(maxHeight: proxy.size.height * 0.50, alignment: .top)
                }
        }
        .accessibilityHidden(true)
    }

    private func artwork(seed: UInt64, ink: Color, base: Color) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 78)
            let accent = Color(red: 1, green: 0.87, blue: 0.60), motif = (seed >> 8) % 4
            switch motif {
            case 0:
                context.translateBy(x: 50, y: 56)
                for _ in 0..<16 {
                    context.stroke(Path(ellipseIn: CGRect(x: -9, y: -53, width: 18, height: 50)), with: .color(ink.opacity(0.55)), lineWidth: 0.7)
                    context.rotate(by: .degrees(22.5))
                }
                context.fill(Path(ellipseIn: CGRect(x: -8, y: -8, width: 16, height: 16)), with: .color(accent))
            case 1:
                for index in 0..<9 {
                    let inset = CGFloat(index) * 5
                    context.stroke(Path(ellipseIn: CGRect(x: 4, y: 7, width: 114, height: 114).insetBy(dx: inset, dy: inset)),
                                   with: .color(ink.opacity(0.48)), lineWidth: 0.65)
                }
                for (x, y, radius): (CGFloat, CGFloat, CGFloat) in [(25, 26, 11), (79, 10, 5), (89, 23, 2)] {
                    var star = Path()
                    star.move(to: CGPoint(x: x, y: y - radius))
                    for end in [CGPoint(x: x + radius, y: y), CGPoint(x: x, y: y + radius), CGPoint(x: x - radius, y: y), CGPoint(x: x, y: y - radius)] {
                        star.addQuadCurve(to: end, control: CGPoint(x: x, y: y))
                    }
                    context.fill(star, with: .color(accent))
                }
            default:
                let sea = motif == 3
                context.fill(Path(ellipseIn: CGRect(x: sea ? 19 : 58, y: 5, width: 21, height: 21)), with: .color(accent))
                for layer in 0..<5 {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: 78))
                    let phase = Double(layer) * 1.7
                    for x in stride(from: 0.0, through: 100, by: 2) {
                        let height = Double(26 + layer * 11) + (sea ? sin(x / 8 + phase) * 3.5 : sin(x / 19 + phase) * 11 + cos(x / 5 + phase) * 1.7)
                        path.addLine(to: CGPoint(x: x, y: height))
                    }
                    path.addLine(to: CGPoint(x: 100, y: 78))
                    path.closeSubpath()
                    context.fill(path, with: .color(base))
                    context.fill(path, with: .color(ink.opacity(0.48 - 0.115 * Double(layer))))
                }
            }
        }
    }
}
