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

    /// Clamped 0...1 for progress UI.
    var displayProgression: Double {
        min(max(progression, 0), 1)
    }

    var isFinished: Bool {
        progression >= ContinueReadingSelector.finishedProgressThreshold
    }

    var cleanAuthors: String? {
        let trimmed = authors?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, trimmed.lowercased() != "unknown" else { return nil }
        return trimmed
    }

    init(book: Book) {
        self.id = book.id!
        self.title = book.title
        self.authors = book.authors
        self.coverPath = book.coverPath
        self.progression = book.progression
    }
}

enum DeskShelfFilter: String, CaseIterable, Identifiable {
    case all
    case reading
    case unread
    case finished

    var id: String { rawValue }

    var title: String {
        NSLocalizedString("library_filter_" + rawValue, comment: "Reading status")
    }

    func matches(_ book: Book) -> Bool {
        switch self {
        case .all:
            return true
        case .reading:
            return book.progression > 0 && book.progression < ContinueReadingSelector.finishedProgressThreshold
        case .unread:
            return book.progression <= 0
        case .finished:
            return book.progression >= ContinueReadingSelector.finishedProgressThreshold
        }
    }
}

enum DeskSortMode: String, CaseIterable, Identifiable {
    case recentRead
    case recentAdded
    case title
    case author

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentRead: return NSLocalizedString("library_sort_recent_read", comment: "")
        case .recentAdded: return NSLocalizedString("library_sort_recent_added", comment: "")
        case .title: return NSLocalizedString("library_sort_title", comment: "")
        case .author: return NSLocalizedString("library_sort_author", comment: "")
        }
    }

    var symbol: String {
        switch self {
        case .recentRead: return "book"
        case .recentAdded: return "clock"
        case .title: return "textformat"
        case .author: return "person"
        }
    }
}

enum DeskViewMode: String {
    case grid
    case list

    init(savedMode: String?) {
        self = savedMode.flatMap(Self.init(rawValue:)) ?? .grid
    }
}

// MARK: - Home / Desk ViewModel

final class HomeViewModel: ObservableObject {
    @Published var lastReadBook: LastReadBook?
    @Published var recentBooks: [LastReadBook] = []
    @Published var allBooks: [Book] = []
    @Published var isEmpty: Bool = false
    @Published var hasLoadedBooks: Bool = false
    @Published var statsRefreshID = UUID()
    /// Shows what the subscription does next. The value says who asked for it.
    @Published var proStatusSource: String?
    @Published private(set) var pendingDeletionCount = 0
    @Published private(set) var isCommittingDeletion = false
    @Published var deletionFailures: [Book] = []

    @Published var shelfFilter: DeskShelfFilter = .all
    @Published var searchQuery: String = ""
    @Published var sortMode: DeskSortMode {
        didSet {
            UserDefaults.standard.set(sortMode.rawValue, forKey: "LibrarySortMode")
        }
    }
    @Published var viewMode: DeskViewMode {
        didSet {
            UserDefaults.standard.set(viewMode.rawValue, forKey: "DeskViewMode")
        }
    }

    private let statsStore: ReadingStatsStore

    /// Daily reading goal in minutes.
    var dailyReadingGoalMinutes: Int {
        ReadingPreferences.dailyGoalMinutes
    }

    /// Returns time-based greeting emoji
    var greetingEmoji: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "🌤️"
        case 12..<14: return "☀️"
        case 14..<18: return "🌤️"
        case 18..<22: return "🌙"
        default: return "🌙"
        }
    }

    /// Returns time-based greeting text
    var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return NSLocalizedString("home_greeting_morning", comment: "")
        case 12..<14: return NSLocalizedString("home_greeting_noon", comment: "")
        case 14..<18: return NSLocalizedString("home_greeting_afternoon", comment: "")
        case 18..<22: return NSLocalizedString("home_greeting_evening", comment: "")
        default: return NSLocalizedString("home_greeting_night", comment: "")
        }
    }

    /// Formatted current date and weekday, e.g. "5月28日 · 周三" or "May 28 · Wed"
    var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = AppAppearancePreferences.locale

        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        let dateStr = formatter.string(from: Date())

        formatter.setLocalizedDateFormatFromTemplate("EEE")
        let weekdayStr = formatter.string(from: Date())

        return "\(dateStr) · \(weekdayStr)"
    }

    /// User books that came in since a book was last opened.
    var arrivals: [Book] {
        allBooks.filter { $0.created > lastOpening && !OnboardingSamplePublication.isSampleBook($0) }
    }

    var filteredBooks: [Book] {
        var result = allBooks.filter { shelfFilter.matches($0) }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            result = result.filter { book in
                book.title.localizedCaseInsensitiveContains(trimmed)
                    || (book.authors?.localizedCaseInsensitiveContains(trimmed) ?? false)
            }
        }

        switch sortMode {
        case .recentAdded:
            result.sort { $0.created > $1.created }
        case .recentRead:
            let orderedIds = LastReadBooks.orderedIds
            result.sort { b1, b2 in
                if max(b1.created, b2.created) > lastOpening { return b1.created > b2.created }
                let i1 = b1.id.flatMap { orderedIds.firstIndex(of: $0.rawValue) }
                let i2 = b2.id.flatMap { orderedIds.firstIndex(of: $0.rawValue) }
                switch (i1, i2) {
                case let (a?, b?): return a < b
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return b1.created > b2.created
                }
            }
        case .title:
            result.sort { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .author:
            result.sort { b1, b2 in
                let a1 = b1.authors ?? ""
                let a2 = b2.authors ?? ""
                if a1.isEmpty && !a2.isEmpty { return false }
                if !a1.isEmpty && a2.isEmpty { return true }
                return a1.localizedCompare(a2) == .orderedAscending
            }
        }

        return result
    }

    func count(for filter: DeskShelfFilter) -> Int {
        allBooks.filter { filter.matches($0) }.count
    }

    private let books: BookRepository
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

    init(
        books: BookRepository,
        statsStore: ReadingStatsStore = .shared
    ) {
        self.books = books
        self.statsStore = statsStore
        self.sortMode = DeskSortMode(rawValue: UserDefaults.standard.string(forKey: "LibrarySortMode") ?? "") ?? .recentRead
        let savedMode = UserDefaults.standard.string(forKey: "DeskViewMode")
            ?? UserDefaults.standard.string(forKey: "LibraryViewMode")
        self.viewMode = DeskViewMode(savedMode: savedMode)

        loadLastReadBook()
    }

    private func observeBooks() {
        // Discard queued pre-commit snapshots before revealing the refreshed shelf.
        bookUpdates?.cancel()
        if let snapshot = try? books.allSync() {
            receiveBooks(snapshot)
        } else if hasLoadedBooks {
            receiveBooks(latestBooks)
        }

        bookUpdates = books.all()
            .receive(on: DispatchQueue.main)
            .sink { _ in } receiveValue: { [weak self] books in
                self?.receiveBooks(books)
            }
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

        NotificationCenter.default.publisher(for: .readingStatsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.statsRefreshID = UUID()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: ReadingPreferences.dailyGoalDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.statsRefreshID = UUID()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(
                with: NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification),
                NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.statsRefreshID = UUID()
            }
            .store(in: &cancellables)
    }

    /// Re-evaluate continue-reading using current books + MRU list.
    func refreshContinueReading() {
        if !pendingDeletion.isEmpty {
            observeBooks()
            return
        }
        applyContinueReadingSelection()
    }

    /// Marks current arrivals as seen once the reader explicitly opens a book from the desk.
    func noteBookOpened() {
        lastOpening = Date()
    }

    @MainActor
    func stageDeletion(
        _ books: [Book],
        delay: Duration = .seconds(7),
        remove: @escaping @MainActor ([Book]) async -> [Book]
    ) {
        guard pendingDeletion.isEmpty, !isCommittingDeletion else { return }
        let requested = Set(books.filter { $0.id != nil }.map(DeletionKey.init))
        let keys = requested.intersection(allBooks.map(DeletionKey.init))
        guard !keys.isEmpty else { return }

        pendingDeletion = keys
        pendingDeletionCount = keys.count
        deletionFailures = []
        receiveBooks(latestBooks)

        deletionTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.isCommittingDeletion = true
            // Re-resolve the exact same records. Sync may have updated the file paths
            // or replaced an item during the undo window.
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
        let selected = ContinueReadingSelector.select(
            from: allBooks,
            lastReadIds: orderedIds
        )
        lastReadBook = selected.map { LastReadBook(book: $0) }
        isEmpty = allBooks.isEmpty

        let heroId = selected?.id
        let orderedOthers = allBooks
            .filter { $0.id != nil && $0.id != heroId }
            .sorted { b1, b2 in
                let i1 = b1.id.flatMap { orderedIds.firstIndex(of: $0.rawValue) }
                let i2 = b2.id.flatMap { orderedIds.firstIndex(of: $0.rawValue) }
                switch (i1, i2) {
                case let (a?, b?): return a < b
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return b1.created > b2.created
                }
            }
        recentBooks = orderedOthers.prefix(8).map { LastReadBook(book: $0) }
    }

    /// Today's reading time in seconds
    var todayReadingSeconds: Int {
        statsStore.todayReadingSeconds()
    }

    /// Days with some reading, today included
    var daysRead: Int {
        statsStore.snapshot(for: .summary).activeDays
    }

    /// Today's reading time in minutes
    var todayReadingMinutes: Int {
        todayReadingSeconds / 60
    }

    /// Progress towards daily goal (0.0 to 1.0+)
    var dailyProgress: Double {
        min(Double(todayReadingSeconds) / Double(max(1, dailyReadingGoalMinutes) * 60), 1.0)
    }

    /// A first session has been counted. Before that, "0 minutes today" only looks like a chore.
    var hasReadBefore: Bool {
        statsStore.snapshot(for: .summary).totalSeconds > 0
    }

    /// Formatted reading time string
    var formattedReadingTime: String {
        let seconds = todayReadingSeconds
        if seconds > 0, seconds < 60 {
            return NSLocalizedString("journal_habit_under_minute", comment: "")
        }
        return String(format: NSLocalizedString("home_minutes", comment: ""), seconds / 60)
    }

    func canAccessStats(_ scope: ReadingStatsScope) -> Bool {
        !scope.requiresPro || ProPurchaseManager.shared.hasProAccess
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
        get {
            guard UserDefaults.standard.object(forKey: Keys.reminderEnabled) != nil else {
                return defaultReminderEnabled
            }
            return UserDefaults.standard.bool(forKey: Keys.reminderEnabled)
        }
        set { UserDefaults.standard.set(newValue, forKey: Keys.reminderEnabled) }
    }

    static var reminderHour: Int {
        get {
            guard UserDefaults.standard.object(forKey: Keys.reminderHour) != nil else {
                return defaultReminderHour
            }
            let stored = UserDefaults.standard.integer(forKey: Keys.reminderHour)
            return (0...23).contains(stored) ? stored : defaultReminderHour
        }
        set { UserDefaults.standard.set(min(max(newValue, 0), 23), forKey: Keys.reminderHour) }
    }

    static var reminderMinute: Int {
        get {
            guard UserDefaults.standard.object(forKey: Keys.reminderMinute) != nil else {
                return defaultReminderMinute
            }
            let stored = UserDefaults.standard.integer(forKey: Keys.reminderMinute)
            return (0...59).contains(stored) ? stored : defaultReminderMinute
        }
        set { UserDefaults.standard.set(min(max(newValue, 0), 59), forKey: Keys.reminderMinute) }
    }

    /// Optional Scheme-B behavior: resume the last-read book automatically on cold launch.
    static var launchDirectlyToReader: Bool {
        get {
            guard UserDefaults.standard.object(forKey: Keys.launchDirectlyToReader) != nil else {
                return defaultLaunchDirectlyToReader
            }
            return UserDefaults.standard.bool(forKey: Keys.launchDirectlyToReader)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.launchDirectlyToReader)
        }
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
        let radius = AppColors.cardCornerRadius
        content
            .background(
                AppColors.cardBackground,
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(
                        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0 : 0.04),
                radius: colorScheme == .dark ? 0 : 12,
                x: 0,
                y: colorScheme == .dark ? 0 : 6
            )
    }
}

extension View {
    func cardStyle() -> some View {
        self.modifier(CardStyleModifier())
    }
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
    /// Its cover is in the air.
    @State private var liftedBookID: Book.Id?
    @State private var coverPlaces = CoverPlaces()
    @State private var isImporting = false
    @State private var showImportProgress = false
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var paywallPresentation: DeskPaywallPresentation?
    @State private var isInSight = false
    @State private var hasOfferedPro = false
    /// The lower price for people who leave or have left
    @State private var proOffer: ProResolvedOffer?
    /// The time for the reminder, while the desk asks about it
    @State private var suggestedTime: (hour: Int, minute: Int)?
    /// While the desk says that Pro ends soon
    @State private var proEnd: Date?

    // Shelf interaction state
    @State private var isSearchVisible = false
    @State private var isEditingShelf = false
    @State private var selectedBookIds: Set<Int64> = []
    @State private var booksPendingDeletion: [Book] = []
    @State private var showDeleteAlert = false
    @State private var showSettingsSheet = false
    @State private var showAddContentSheet = false
    @State private var preparingSample = false
    @State private var pendingAddContentAction: (() -> Void)?
    /// The change count of the pasteboard while the link on it is offered, and of the last one that was
    @State private var offeredLink: Int?
    @AppStorage("deskLastOfferedLink") private var lastOfferedLink = -1

    /// The book on the desk: keeps an actively-read user book steady on the stand, while letting
    /// newly arrived real books replace the sample book or an idle/finished stand.
    private var featured: Book? {
        ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: viewModel.allBooks,
            lastReadBookId: viewModel.lastReadBook?.id,
            arrivals: viewModel.arrivals
        )
    }

    private var browsingAll: Bool {
        !isEditingShelf && !isSearchVisible && viewModel.shelfFilter == .all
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

                if isEditingShelf {
                    editingDeleteBar.padding(.horizontal, 20).padding(.bottom, 12)
                } else if viewModel.pendingDeletionCount > 0 {
                    undoBar.padding(.horizontal, 20).padding(.bottom, 12)
                } else if showImportProgress {
                    importBar.padding(.horizontal, 20).padding(.bottom, 12).transition(.opacity)
                } else if let proEnd {
                    proBar(proEnd).padding(.horizontal, 20).padding(.bottom, 12).transition(.opacity)
                } else if let suggestedTime {
                    reminderBar(suggestedTime).padding(.horizontal, 20).padding(.bottom, 12).transition(.opacity)
                } else if offeredLink != nil, !viewModel.isEmpty {
                    linkBar.padding(.horizontal, 20).padding(.bottom, 12).transition(.opacity)
                }
                if showOpeningProgress, openingBookID != nil, liftedBookID == nil {
                    ProgressView("desk_opening")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .sheet(isPresented: $showAddContentSheet, onDismiss: {
                let action = pendingAddContentAction
                pendingAddContentAction = nil
                action?()
            }) {
                AddContentSheet(
                    onOpenPublicLibrary: publicLibraryAvailability.isAvailable ? {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestPublicLibrary()
                        }
                    } : nil,
                    onImportWebArticle: {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestWebArticleImport(initialURL: nil, autoStart: false)
                        }
                    },
                    onImportLocalFiles: {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestImportLocalFiles()
                        }
                    },
                    onOpenWebDAV: {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestWebDAV()
                        }
                    },
                    onOpenWiFiTransfer: {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestWiFiTransfer()
                        }
                    },
                    onOpenDeviceTransfer: {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestDeviceTransfer(books: viewModel.allBooks)
                        }
                    },
                    onOpenOPDS: {
                        pendingAddContentAction = {
                            delegate?.homeDidRequestOPDSFeeds()
                        }
                    }
                )
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button(NSLocalizedString("add_content_sheet_title", comment: ""), systemImage: "plus") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showAddContentSheet = true
                }

                Button(NSLocalizedString("settings_title", comment: ""), systemImage: "gearshape") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showSettingsSheet = true
                }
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
        .sheet(item: $paywallPresentation) { presentation in
            PaywallView(context: presentation.context, analyticsSource: presentation.source)
        }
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
        .settingsSheet(isPresented: $showSettingsSheet)
        .onAppear {
            lookForCopiedLink()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            lookForCopiedLink()
        }
        .alert(
            NSLocalizedString("library_delete_confirm_title", comment: ""),
            isPresented: $showDeleteAlert
        ) {
            Button(NSLocalizedString("library_delete_button", comment: ""), role: .destructive) {
                let targets = booksPendingDeletion
                booksPendingDeletion = []
                isEditingShelf = false
                selectedBookIds.removeAll()
                viewModel.stageDeletion(targets, delay: UIAccessibility.isVoiceOverRunning ? .seconds(15) : .seconds(7)) { [weak delegate] books in
                    await delegate?.homeDidRequestDeleteBooks(books) ?? books
                }
            }
            Button(NSLocalizedString("cancel_button", comment: ""), role: .cancel) {
                booksPendingDeletion = []
            }
        } message: {
            Text(String(format: NSLocalizedString("library_delete_confirm_message", comment: ""), booksPendingDeletion.count))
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
        .onReceive(NotificationCenter.default.publisher(for: .deskImportDidChange)) { isImporting = $0.object as? Bool ?? false }
        .task(id: isImporting) {
            // A small book is there before anyone could read this.
            if isImporting { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { showImportProgress = isImporting }
        }
    }

    // MARK: - The desk

    /// The book being read stands on the desk, the others on the shelf below it.
    private func desk(showsInlineActions: Bool) -> some View {
        PaintedReader { layout in
            // While someone searches only a strip stays.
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
                .padding(.bottom, isEditingShelf || viewModel.pendingDeletionCount > 0 ? 76 : 0)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: browsingAll)
        }
    }

    /// With a single book the page looks like the first visit, only that the book stands on the desk.
    private func firstBookDesk(_ book: Book, showsInlineActions: Bool) -> some View {
        let current = LastReadBook(book: book)
        return PaintedReader { layout in
            let page = PaintedPage(layout: layout) {
                deskScene(layout).paintedEdges(layout)
                    .overWords(layout)
                    .frame(minHeight: layout.isWide ? nil : standingBook(layout))
            } words: {
                PaintedWords(title: current.title, layout: layout, isBook: true) {
                    let status = bookStatus(book)
                    ViewThatFits(in: .horizontal) {
                        Text(status)
                        Text(status.replacingOccurrences(of: " · ", with: "\n"))
                    }
                    .font(layout.textFont)
                    .foregroundStyle(.primary.opacity(0.62))
                }
            } controls: {
                VStack(spacing: 10) {
                    Button { open(current.id) } label: { Text(openKey(current)) }
                        .buttonStyle(PaintedButtonStyle())
                        .accessibilityIdentifier("desk.read")
                    importLink
                }
                .padding(.top, 26)
                .padding(.bottom, (layout.isWide ? 0 : max(layout.insets.bottom + 8, 56)) + (viewModel.pendingDeletionCount > 0 ? 64 : 0))
            }
            .overlay(alignment: .top) { paintedHeader(layout, showsInlineActions: showsInlineActions) }

            if layout.isWide {
                page
            } else {
                // A very low window has no room for the book and the words.
                ViewThatFits(in: .vertical) {
                    page
                    ScrollView(showsIndicators: false) { page }
                }
            }
        }
    }

    // Where the book and the edge of the desk are in the painting
    private static let bookTop: CGFloat = 0.285
    private static let deskEdge: CGFloat = 0.82

    /// Where the book starts, with some air under the header.
    private func bookTop(_ layout: PaintedLayout) -> CGFloat { layout.headerBottom + 20 }

    /// The painting has to be this large, or the book would come too close to the header.
    private func deskSide(_ layout: PaintedLayout) -> CGFloat {
        max(layout.paintingWidth, bookTop(layout) / Self.bookTop)
    }

    /// Enough for the book, the desk around it and the edge of the desk.
    private func shortestDesk(_ layout: PaintedLayout) -> CGFloat {
        max(standingBook(layout), min(layout.size.height * 0.56, (bookTop(layout) + (Self.deskEdge - Self.bookTop) * deskSide(layout)) / 0.86))
    }

    /// In the smallest windows the edge of the desk may go, but the book keeps its stand.
    private func standingBook(_ layout: PaintedLayout) -> CGFloat {
        (bookTop(layout) + 0.415 * deskSide(layout)) / 0.86
    }

    private func deskScene(_ layout: PaintedLayout) -> some View {
        GeometryReader { proxy in
            let height = max(1, proxy.size.height)
            // In a strip of the painting the stand is below the edge.
            let side = browsingAll ? deskSide(layout) : layout.size.width * 1.35
            let top = bookTop(layout) + max(0, height - shortestDesk(layout)) * 0.4
            PaintedScene(name: "DeskStand", scale: layout.isWide ? 1.02 : max(1.02, side / height),
                         point: layout.isWide ? .center : UnitPoint(x: 0.5, y: Self.bookTop),
                         spot: layout.isWide ? .center : UnitPoint(x: 0.5, y: top / height)) { side in
                if let book = featured, browsingAll || layout.isWide {
                    let current = LastReadBook(book: book)
                    Button { open(current.id) } label: {
                        DeskBookCoverView(bookId: current.id, title: current.title, author: current.cleanAuthors,
                                          coverPath: current.coverPath, maxPixelSize: 900)
                            .frame(width: side * 0.25, height: side * 0.375)
                            .boundCover()
                            .overlay {
                                // The lamp on the left, the night on the right
                                LinearGradient(colors: [Color(red: 1, green: 0.77, blue: 0.43).opacity(0.30),
                                                        Color(red: 0.08, green: 0.06, blue: 0.24).opacity(0.16)],
                                               startPoint: .leading, endPoint: .trailing)
                                    .blendMode(.multiply)
                            }
                            .shadow(color: Color(red: 0.16, green: 0.07, blue: 0.02).opacity(0.45), radius: 9, x: 5, y: 8)
                            .opacity(liftedBookID == current.id ? 0 : 1)
                            .background(CoverPlace(id: current.id, places: coverPlaces))
                    }
                    .accessibilityLabel(Text(current.title))
                    .accessibilityHint(Text(openKey(current)))
                    .contextMenu { bookContextMenu(for: book) }
                    .id(current.id)
                    .transition(.opacity)
                    .offset(x: side * 0.375, y: side * Self.bookTop)
                }
            }
        }
    }

    /// What is being read on the left, the button on the right.
    private func currentBook(_ book: Book, layout: PaintedLayout) -> some View {
        let current = LastReadBook(book: book)
        let arrivals = viewModel.arrivals.count
        let isStacked = typeSize.isAccessibilitySize || layout.pageWidth < 300
        let row = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(spacing: 16))
        return row {
            VStack(alignment: .leading, spacing: 3) {
                if arrivals > 0 {
                    Text(arrivals == 1 ? NSLocalizedString("desk_new_book", comment: "")
                        : String(format: NSLocalizedString("desk_new_books_format", comment: ""), arrivals))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                }
                Text(current.title)
                    .font(.system(layout.titleScale > 1 ? .largeTitle : layout.titleScale < 1 ? .title2 : .title, design: .serif, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(bookStatus(book))
                    .font(.subheadline)
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(isStacked ? 2 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { open(current.id) } label: {
                Text(openKey(current))
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 22)
                    .frame(maxWidth: isStacked ? .infinity : nil, minHeight: 50)
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 17))
            }
            .fixedSize(horizontal: !isStacked, vertical: true)
            .accessibilityIdentifier("desk.read")
        }
    }

    /// "Leo Tolstoy · 42% read". The progress is left out before the first page.
    private func bookStatus(_ book: Book) -> String {
        let current = LastReadBook(book: book)
        let progress: String? = current.isFinished ? NSLocalizedString("home_finished_label", comment: "")
            : current.displayProgression > 0
            ? String(format: NSLocalizedString("desk_progress_format", comment: ""), percent(current.displayProgression)) : nil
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
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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

    /// The cover rises and opens. With less motion, and where no cover is in sight, the reader slides in as usual.
    private func liftCover(of id: Book.Id) async -> BookOpening? {
        guard !reduceMotion, !PagePilotReaderHost.isMac, !UIAccessibility.isVoiceOverRunning,
              let book = viewModel.allBooks.first(where: { $0.id == id }),
              let place = coverPlaces.place(of: id), let window = place.window else { return nil }
        let author = cleanedAuthor(book.authors)
        let page = await ReaderThemeAppearance.nextPage(systemStyle: colorScheme == .dark ? .dark : .light)
        guard let picture = await DeskBookCoverView.picture(of: book, author: author, scale: window.screen.scale) else { return nil }
        liftedBookID = id
        return BookOpening(cover: picture, title: book.title, author: author,
                           from: place.convert(place.bounds, to: window), page: page, in: window)
    }

    private var importBar: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("desk_importing")
        }
        .font(.subheadline)
        .padding(.horizontal, 20)
        .frame(minHeight: 52)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }

    private var undoBar: some View {
        HStack(spacing: 10) {
            if viewModel.isCommittingDeletion {
                ProgressView()
                Text("desk_removing")
            } else {
                Image(systemName: "trash")
                Text(String(format: NSLocalizedString("desk_removed_format", comment: ""), viewModel.pendingDeletionCount))
                Spacer(minLength: 0)
                Button {
                    viewModel.undoDeletion()
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    Text("desk_undo").fontWeight(.bold)
                        .frame(minWidth: 52, minHeight: 46)
                        .contentShape(Rectangle())
                }
            }
        }
        .font(.subheadline)
        .padding(.vertical, 4)
        .padding(.horizontal, 16)
        .frame(maxWidth: 480, minHeight: 52)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }

    private func reminderBar(_ time: (hour: Int, minute: Int)) -> some View {
        let date = Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
        let clock = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: AppAppearancePreferences.locale))
        return questionBar(String(format: NSLocalizedString("desk_reminder_question", comment: ""), clock), yes: "desk_reminder_yes") { wantsReminder in
            withAnimation(.easeOut(duration: 0.2)) { suggestedTime = nil }
            Task { await ReadingReminderScheduler.shared.answer(wantsReminder, hour: time.hour, minute: time.minute) }
        }
    }

    private func proBar(_ end: Date) -> some View {
        let renews = proPurchase.subscriptionStatus.willRenew
        return questionBar(String(format: NSLocalizedString(renews ? "pro_trial_until" : "pro_until", comment: ""), end.dayText),
                           yes: renews ? "desk_pro_look" : "pro_keep") { looks in
            withAnimation(.easeOut(duration: 0.2)) { proEnd = nil }
            ProDeskNotice.markNoticed(.endsSoon(end), end: end)
            if looks { viewModel.proStatusSource = "desk_bar" }
        }
    }

    private var linkBar: some View {
        questionBar(NSLocalizedString("desk_clipboard_web_title", comment: ""), yes: "desk_clipboard_web_action", answer: answerLink)
    }

    private func questionBar(_ question: String, yes: LocalizedStringKey, answer: @escaping (Bool) -> Void) -> some View {
        // Large letters need the whole width, so the buttons go under the question.
        let isStacked = typeSize.isAccessibilitySize
        let row = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return row {
            Text(question)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Button {
                    answer(true)
                } label: {
                    Text(yes).fontWeight(.bold)
                        .padding(.horizontal, isStacked ? 0 : 8)
                        .frame(maxWidth: isStacked ? .infinity : nil, minHeight: 46, alignment: .leading)
                        .contentShape(Rectangle())
                }
                Button {
                    answer(false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(width: 34, height: 46)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("close_button"))
            }
        }
        .font(.subheadline)
        .padding(.vertical, 4)
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(maxWidth: 480, minHeight: 52)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }

    /// Nothing covers the desk, and no book is about to open.
    private var isFree: Bool {
        isInSight && openingBookID == nil && paywallPresentation == nil && proOffer == nil && viewModel.proStatusSource == nil
            && !showSettingsSheet && !showAddContentSheet
    }

    /// The desk may say one thing on its own: what happens to Pro and, after some reading, the offer or the question about the reminder.
    private func suggest() {
        Task { @MainActor in
            // First people see their desk again.
            try? await Task.sleep(for: .milliseconds(1200))
            guard isFree, !Self.isAutomated else { return }
            let status = proPurchase.subscriptionStatus
            let notice = ProDeskNotice.notice(for: status, wantsTrialReminder: ReadingReminderScheduler.shared.wantsTrialReminder,
                                              lastNoticed: ProDeskNotice.lastNoticed())
            if status.isCancelledPendingExpiry, let end = status.expirationDate, ProDeskNotice.lastNoticed()[ProDeskNotice.key(.leaving)] != end,
               let offer = await proPurchase.resolveCancelRetentionOffer() {
                guard isFree else { return }
                ProDeskNotice.markNoticed(.leaving, end: end)
                showOffer(offer)
            } else if notice == .ended, !proPurchase.hasProAccess, let end = status.expirationDate {
                // Where only the payment failed, a lower price is not the answer.
                let offer = status.hasBillingIssue ? nil : await proPurchase.resolveWinBackOffer()
                guard isFree else { return }
                ProDeskNotice.markNoticed(.ended, end: end)
                if status.isInTrial { Analytics.shared.log(.trialExpired) }
                if let offer { showOffer(offer) } else { offerPro(.ended, source: "desk_pro_ended") }
            } else if case let .endsSoon(end) = notice {
                withAnimation(.easeOut(duration: 0.2)) { proEnd = end }
            } else if let moment = offerMoment {
                let key = PostReadingTrialOfferPolicy.key(moment)
                PostReadingTrialOfferPolicy.markShown(key)
                offerPro(.postReadingOffer(moment), source: moment == .firstReading ? "post_first_reading_offer" : "desk_" + key)
            } else if !hasOfferedPro, await ReadingReminderScheduler.shared.shouldAskNow(todayReadingSeconds: viewModel.todayReadingSeconds), isInSight {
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
            hasProAccess: proPurchase.hasProAccess,
            todayReadingSeconds: viewModel.todayReadingSeconds,
            daysRead: viewModel.daysRead,
            hasFinishedBook: viewModel.lastReadBook?.isFinished == true,
            hasActivatedCoreValue: hasActivatedCoreValue,
            shown: PostReadingTrialOfferPolicy.shown()
        )
    }

    private func readingTimeButton(onPainting: Bool) -> some View {
        let seconds = viewModel.todayReadingSeconds
        let goal = viewModel.dailyReadingGoalMinutes
        let minutes = viewModel.formattedReadingTime
        let today = String(format: NSLocalizedString("home_reading_time_today", comment: ""), minutes)
        let progress = min(1, Double(seconds) / Double(max(1, goal) * 60))
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            delegate?.homeDidRequestJournal()
        } label: {
            HStack(spacing: 6) {
                let ring = onPainting ? Color.white : AppColors.accentBlue
                ZStack {
                    Circle().stroke(ring.opacity(onPainting ? 0.34 : 0.20), lineWidth: 2.2)
                    Circle().trim(from: 0, to: progress)
                        .stroke(ring, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if progress >= 1 {
                        Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold))
                    }
                }
                .frame(width: 15, height: 15)
                .foregroundStyle(ring)

                ViewThatFits(in: .horizontal) {
                    Text(minutes).fixedSize()
                    EmptyView()
                }
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(onPainting ? .white : AppColors.primaryText)
            }
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(onPainting ? Color.paintedGlass : AppColors.cardBackground, in: Capsule())
            .overlay(Capsule().stroke(Color.paintedRim(onPainting, colorScheme), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(onPainting || colorScheme == .dark ? 0 : 0.035), radius: 6, y: 2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(today))
        .accessibilityHint(Text("home_streak_a11y_hint"))
        .accessibilityIdentifier("desk.readingTime")
    }

    /// The title and the buttons on a page that does not scroll.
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
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showAddContentSheet = true
            } label: {
                RoundIcon(name: "plus", onPainting: !layout.isWide)
            }
            .accessibilityLabel(Text("add_content_sheet_title"))

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showSettingsSheet = true
            } label: {
                RoundIcon(name: "gearshape", onPainting: !layout.isWide)
            }
            .accessibilityLabel(Text("settings_title"))
            .padding(.trailing, -4)
        }
    }

    private var importLink: some View {
        Button { showAddContentSheet = true } label: {
            Text("home_import_button")
                .font(.body.weight(.medium))
                .foregroundStyle(AppColors.accentBlue)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    // MARK: - The shelf

    private func shelfSection(_ layout: PaintedLayout) -> some View {
        // The book on the desk is not shown twice.
        let books = viewModel.filteredBooks.filter { !browsingAll || $0.id != featured?.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                PaintedHeading("desk_bookshelf_section")

                let userBookCount = OnboardingSamplePublication.userBookCount(in: viewModel.allBooks)
                if !proPurchase.hasProAccess, userBookCount >= ProPurchaseManager.freeBookLimit - 1, layout.pageWidth >= 300 {
                    let limit = ProPurchaseManager.freeBookLimit
                    QuotaPill(count: userBookCount, limit: limit,
                              label: String(format: NSLocalizedString("library_book_limit_message", comment: ""), limit)) {
                        paywallPresentation = DeskPaywallPresentation(context: .bookLimit, source: "desk_shelf_quota_pill")
                    }
                }

                Spacer(minLength: 8)

                if isEditingShelf {
                    Button(NSLocalizedString("cancel_button", comment: "")) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            isEditingShelf = false
                            selectedBookIds.removeAll()
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(minHeight: 44)
                } else {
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
                        .accessibilityLabel(NSLocalizedString(isSearchVisible ? "cancel_button" : "library_search_placeholder", comment: ""))

                        Menu {
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    isEditingShelf = true
                                    isSearchVisible = false
                                    viewModel.searchQuery = ""
                                    selectedBookIds.removeAll()
                                }
                            } label: {
                                Label(NSLocalizedString("library_select_books", comment: ""), systemImage: "checkmark.circle")
                            }
                            .disabled(viewModel.pendingDeletionCount > 0)
                            Picker(selection: $viewModel.shelfFilter) {
                                ForEach(DeskShelfFilter.allCases) { filter in
                                    Text(verbatim: "\(filter.title) (\(viewModel.count(for: filter)))").tag(filter)
                                }
                            } label: {
                                Label(NSLocalizedString("desk_filter_menu", comment: ""), systemImage: "line.3.horizontal.decrease")
                            }
                            .pickerStyle(.menu)
                            Menu {
                                Button {
                                    viewModel.viewMode = .grid
                                } label: {
                                    Label(
                                        NSLocalizedString("library_view_mode_grid", comment: ""),
                                        systemImage: viewModel.viewMode == .grid ? "checkmark" : "square.grid.2x2"
                                    )
                                }
                                Button {
                                    viewModel.viewMode = .list
                                } label: {
                                    Label(
                                        NSLocalizedString("library_view_mode_list", comment: ""),
                                        systemImage: viewModel.viewMode == .list ? "checkmark" : "list.bullet"
                                    )
                                }
                            } label: {
                                Label(NSLocalizedString("library_view_mode_title", comment: ""), systemImage: "square.grid.2x2")
                            }

                            Menu {
                                ForEach(DeskSortMode.allCases) { mode in
                                    Button {
                                        viewModel.sortMode = mode
                                    } label: {
                                        Label(
                                            mode.title,
                                            systemImage: viewModel.sortMode == mode ? "checkmark" : mode.symbol
                                        )
                                    }
                                }
                            } label: {
                                Label(NSLocalizedString("library_sort_title_menu", comment: ""), systemImage: "arrow.up.arrow.down")
                            }
                        } label: {
                            HeadingIcon(name: "ellipsis")
                        }
                    }
                    .padding(.trailing, -12)
                }
            }

            if viewModel.shelfFilter != .all, !isEditingShelf {
                shelfFilterPillsRow
            }

            if isSearchVisible {
                PaintedSearchField(prompt: "library_search_placeholder", text: $viewModel.searchQuery)
                    .focused($searchFocused)
                    .onAppear { searchFocused = true }
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if books.isEmpty {
                if browsingAll {
                    singleBookShelfPrompt
                } else {
                    filteredEmptyView
                }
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
                ShelfRows(items: books, id: \.url, columns: columns, width: coverWidth) {
                    shelfBook($0, width: coverWidth)
                }
            }
        }
    }

    private var shelfFilterPillsRow: some View {
        let selectedFill = AppColors.primaryButtonFill
        let selectedInk = AppColors.primaryButtonForeground

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(DeskShelfFilter.allCases) { filter in
                    let isSelected = viewModel.shelfFilter == filter
                    let count = viewModel.count(for: filter)
                    let label = count > 0 ? "\(filter.title) \(count)" : filter.title

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84)) {
                            viewModel.shelfFilter = filter
                        }
                    } label: {
                        Text(label)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? selectedInk : AppColors.secondaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(selectedFill)
                                        .matchedGeometryEffect(id: "shelfFilterPill", in: shelfFilterNamespace)
                                } else {
                                    Capsule()
                                        .fill(AppColors.cardBackground)
                                }
                            }
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? .clear : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06),
                                        lineWidth: 0.75
                                    )
                            )
                            .frame(minHeight: 36)
                            .contentShape(Capsule())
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
        let author = cleanedAuthor(book.authors)
        let status = shelfStatus(book)
        return Button {
            handleBookTap(book)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                DeskBookCoverView(bookId: book.id, title: book.title, author: author,
                                  coverPath: book.coverPath, maxPixelSize: 480)
                    .frame(width: width, height: width * 1.5)
                    .boundCover(selected: isSelected)
                    .opacity(liftedBookID != nil && liftedBookID == book.id ? 0 : 1)
                    .background(CoverPlace(id: book.id, places: coverPlaces))
                    .overlay(alignment: .topTrailing) {
                        if isEditingShelf {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3.weight(.semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, AppColors.actionFill)
                                .background(.black.opacity(0.28), in: Circle())
                                .padding(5)
                        }
                    }
                    // Room for the board and a little air
                    .padding(.bottom, 15)

                Text(book.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.primaryText)
                Text(status)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AppColors.secondaryText)
            }
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text([book.title, author].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text(status))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 6))
        .contextMenu { bookContextMenu(for: book) }
    }

    private func shelfStatus(_ book: Book) -> String {
        if book.progression >= ContinueReadingSelector.finishedProgressThreshold {
            return NSLocalizedString("home_finished_label", comment: "")
        }
        return book.progression > 0 ? percent(book.progression) : NSLocalizedString("library_filter_unread", comment: "")
    }

    private func shelfBookListRow(_ book: Book) -> some View {
        let bookRawId = book.id?.rawValue ?? -1
        let isSelected = selectedBookIds.contains(bookRawId)
        let cleanAuthor = cleanedAuthor(book.authors)

        return Button {
            handleBookTap(book)
        } label: {
            HStack(spacing: 14) {
                if isEditingShelf {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.tertiaryText)
                }

                Color.clear
                    .frame(width: 62, height: 93)
                    .overlay {
                        DeskBookCoverView(
                            bookId: book.id,
                            title: book.title,
                            author: cleanAuthor,
                            coverPath: book.coverPath,
                            maxPixelSize: 200
                        )
                    }
                    .boundCover()
                    .opacity(liftedBookID != nil && liftedBookID == book.id ? 0 : 1)
                    .background(CoverPlace(id: book.id, places: coverPlaces))

                VStack(alignment: .leading, spacing: 5) {
                    Text(book.title)
                        .font(.system(.headline, design: .serif))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(2)

                    if let cleanAuthor {
                        Text(cleanAuthor)
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                            .lineLimit(1)
                    }

                    Text(shelfStatus(book))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AppColors.secondaryText)
                }

                Spacer(minLength: 6)

                if !isEditingShelf {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.tertiaryText)
                }
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PremiumButtonStyle())
        .contextMenu {
            bookContextMenu(for: book)
        }
    }

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        if let id = book.id {
            Button {
                open(id)
            } label: {
                Label(LocalizedStringKey(book.progression == 0 ? "library_context_open" : "home_continue_reading_button"),
                      systemImage: "book.pages")
            }
        }

        Button {
            delegate?.homeDidRequestBookDetails(book: book)
        } label: {
            Label(NSLocalizedString("library_context_details", comment: ""), systemImage: "info.circle")
        }

        Button(role: .destructive) {
            booksPendingDeletion = [book]
            showDeleteAlert = true
        } label: {
            Label(NSLocalizedString("delete_button", comment: ""), systemImage: "trash")
        }
        .disabled(viewModel.pendingDeletionCount > 0 || isEditingShelf)
    }

    private func handleBookTap(_ book: Book) {
        if isEditingShelf {
            guard let id = book.id?.rawValue else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            if selectedBookIds.contains(id) {
                selectedBookIds.remove(id)
            } else {
                selectedBookIds.insert(id)
            }
            return
        }
        guard let id = book.id else { return }
        open(id)
    }

    private var editingDeleteBar: some View {
        let count = selectedBookIds.count
        return HStack(spacing: 12) {
            Button {
                let targets = viewModel.allBooks.filter { book in
                    guard let id = book.id?.rawValue else { return false }
                    return selectedBookIds.contains(id)
                }
                guard !targets.isEmpty else { return }
                booksPendingDeletion = targets
                showDeleteAlert = true
            } label: {
                Text(
                    count > 0
                        ? String(format: NSLocalizedString("library_delete_selected_count", comment: ""), count)
                        : NSLocalizedString("library_delete_books", comment: "")
                )
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Color.red.opacity(count > 0 ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(count == 0)
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: 520)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 18, y: 8)
    }

    private var singleBookShelfPrompt: some View {
        VStack(spacing: 8) {
            Image(systemName: "books.vertical")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(AppColors.tertiaryText)
            Text(NSLocalizedString("add_content_local_subtitle", comment: ""))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AppColors.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            importLink
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .cardStyle()
    }

    private var filteredEmptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: viewModel.searchQuery.isEmpty ? "books.vertical" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(AppColors.tertiaryText)
            Text(NSLocalizedString(
                viewModel.searchQuery.isEmpty ? "library_empty_filtered" : "library_empty_search",
                comment: ""
            ))
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(AppColors.secondaryText)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .cardStyle()
    }

    /// Asks once for every link, and only looks at it after a yes.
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
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        delegate?.homeDidRequestWebArticleImport(initialURL: UIPasteboard.general.string, autoStart: true)
    }

    /// The first visit: a lit desk with one book on it.
    private func welcomeDesk(showsInlineActions: Bool) -> some View {
        PaintedReader { layout in
            PaintedPage(layout: layout) {
                Painting(name: "DeskWelcome", focus: layout.isWide
                    ? UnitPoint(x: layout.size.width >= 1000 ? 0.4 : 0.48, y: 0.5)
                    : UnitPoint(x: 0.5, y: 0.72))
                    .paintedEdges(layout)
                    .accessibilityHidden(true)
            } words: {
                PaintedWords(title: NSLocalizedString("onboarding_activation_title", comment: ""), layout: layout) {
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
                        Text("tour_read_sample")
                            .opacity(preparingSample ? 0 : 1)
                            .overlay { if preparingSample { ProgressView().tint(AppColors.primaryButtonForeground) } }
                    }
                    .buttonStyle(PaintedButtonStyle())
                    importLink
                }
                .disabled(preparingSample)
                .padding(.top, 26)
                // The undo bar stays below the buttons.
                .padding(.bottom, (layout.isWide ? 0 : max(layout.insets.bottom + 8, 56)) + (viewModel.pendingDeletionCount > 0 ? 64 : 0))
            }
            .overlay(alignment: .top) { paintedHeader(layout, showsInlineActions: showsInlineActions) }
        }
    }

    // MARK: - Helpers

    private func cleanedAuthor(_ authors: String?) -> String? {
        let trimmed = authors?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, trimmed.lowercased() != "unknown" else { return nil }
        return trimmed
    }
}

// MARK: - Book covers

/// Covers in rows, every row on its board.
struct ShelfRows<Item, ID: Hashable, Cell: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    let columns: Int
    /// Of one cover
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
    /// A cover with a spine on its left.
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

    /// A wooden board under a row of covers.
    func shelfBoard(below height: CGFloat) -> some View {
        background(alignment: .top) {
            Image(decorative: "ShelfBoard")
                .resizable()
                .frame(height: 9)
                .clipShape(RoundedRectangle(cornerRadius: 1.5))
                .shadow(color: Color(red: 0.27, green: 0.16, blue: 0.05).opacity(0.28), radius: 4, y: 4)
                .padding(.horizontal, -10)
                .offset(y: height)
        }
    }
}

private struct DeskBookCoverView: View {
    let bookId: Book.Id?
    let title: String
    let author: String?
    let coverPath: String?
    let maxPixelSize: Int

    @State private var cover: (path: String?, image: UIImage?)?
    private static let loader = CoverImageLoader()

    var body: some View {
        Group {
            if coverPath != nil, cover?.path != coverPath {
                // Blank until the cover is there. Our own jacket would only flash up.
                Color(red: 0.90, green: 0.86, blue: 0.79)
            } else {
                Self.art(cover?.image, title: title, author: author)
            }
        }
        // Runs again whenever the desk comes back, and leaves the cover on the book.
        .task(id: coverPath) {
            let image = await Self.image(bookId: bookId, coverPath: coverPath, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            cover = (coverPath, image)
        }
    }

    private static func image(bookId: Book.Id?, coverPath: String?, maxPixelSize: Int) async -> UIImage? {
        guard let coverPath, let bookId else { return nil }
        let url = Paths.covers.appendingPath(coverPath, isDirectory: false).url
        return await loader.load(url: url, bookId: bookId.rawValue, maxPixelSize: maxPixelSize)
    }

    @ViewBuilder
    private static func art(_ image: UIImage?, title: String, author: String?) -> some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            DeskBookJacket(title: title, author: author)
        }
    }

    /// The bound book as a picture, large enough to fly up close.
    @MainActor
    static func picture(of book: Book, author: String?, scale: CGFloat) async -> UIImage? {
        let image = await image(bookId: book.id, coverPath: book.coverPath, maxPixelSize: 900)
        let renderer = ImageRenderer(content: art(image, title: book.title, author: author).frame(width: 290, height: 435).boundCover())
        renderer.scale = scale
        return renderer.uiImage
    }
}

/// Where the covers are, for the moment one of them opens.
private final class CoverPlaces {
    final class Place: UIView { var id: Book.Id? }
    let all = NSHashTable<Place>.weakObjects()

    func place(of id: Book.Id) -> Place? { all.allObjects.first { $0.id == id && $0.window != nil } }
}

/// Lies behind a cover and shows nothing.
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

// The desk uses flat illustrated jackets only when the publication has no cover.
struct DeskBookJacket: View {
    let title: String
    let author: String?

    var body: some View {
        let seed = GeneratedBookCover.seed(for: title)
        let palette = GeneratedBookCover.palette(for: title)
        GeometryReader { proxy in
            let width = proxy.size.width
            let ink = Color(uiColor: palette.text)
            LinearGradient(colors: [Color(uiColor: palette.top), Color(uiColor: palette.bottom)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: .bottom) {
                    artwork(seed: seed, ink: ink, base: Color(uiColor: palette.bottom))
                        .frame(height: proxy.size.height * 0.52)
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: width * 0.045) {
                        Text(title)
                            .font(.system(size: width * 0.15, weight: .semibold, design: .serif))
                            .foregroundStyle(ink)
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .layoutPriority(1)
                        if let author, width >= 78 {
                            Text(author)
                                .font(.system(size: width * 0.083, weight: .medium))
                                .foregroundStyle(Color(uiColor: palette.secondaryText))
                                .lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, width * 0.095)
                    .padding(.top, width * 0.115)
                    .frame(maxHeight: proxy.size.height * 0.50, alignment: .top)
                }
        }
        .accessibilityHidden(true)
    }

    private func artwork(seed: UInt64, ink: Color, base: Color) -> some View {
        Canvas { context, size in
            // Draw in a 100 × 78 coordinate space so small list thumbnails match the grid.
            context.scaleBy(x: size.width / 100, y: size.height / 78)
            let accent = Color(red: 1, green: 0.87, blue: 0.60)
            let motif = (seed >> 8) % 4
            switch motif {
            case 0:
                context.translateBy(x: 50, y: 56)
                for _ in 0..<16 {
                    let petal = Path(ellipseIn: CGRect(x: -9, y: -53, width: 18, height: 50))
                    context.stroke(petal, with: .color(ink.opacity(0.55)), lineWidth: 0.7)
                    context.rotate(by: .degrees(22.5))
                }
                context.fill(Path(ellipseIn: CGRect(x: -8, y: -8, width: 16, height: 16)), with: .color(accent))
            case 1:
                for index in 0..<9 {
                    let inset = CGFloat(index) * 5
                    let orbit = CGRect(x: 4, y: 7, width: 114, height: 114).insetBy(dx: inset, dy: inset)
                    context.stroke(Path(ellipseIn: orbit), with: .color(ink.opacity(0.48)), lineWidth: 0.65)
                }
                for (x, y, radius): (CGFloat, CGFloat, CGFloat) in [(25, 26, 11), (79, 10, 5), (89, 23, 2)] {
                    var star = Path()
                    star.move(to: CGPoint(x: x, y: y - radius))
                    for end in [CGPoint(x: x + radius, y: y), CGPoint(x: x, y: y + radius),
                                CGPoint(x: x - radius, y: y), CGPoint(x: x, y: y - radius)] {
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
                        let hills = sin(x / 19 + phase) * 11 + cos(x / 5 + phase) * 1.7
                        let wave = sin(x / 8 + phase) * 3.5
                        let height = Double(26 + layer * 11) + (sea ? wave : hills)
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
