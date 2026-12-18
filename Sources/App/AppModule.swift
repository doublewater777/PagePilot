//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumShared
import ReadiumStreamer
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum MainAppTab: String, CaseIterable {
    case desk
    case publicLibrary = "public_library"
    case remote
    case journal
}

/// Base module delegate, that sub-modules' delegate can extend.
/// Provides basic shared functionalities.
protocol ModuleDelegate: AnyObject {
    func presentAlert(_ title: String, message: String, from viewController: UIViewController)
    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController)
}

/// Main application module, it:
/// - owns the sub-modules (library, reader, home/desk, journal)
/// - orchestrates the communication between its sub-modules, through the modules' delegates.
final class AppModule {
    static weak var shared: AppModule?

    // App modules
    var library: LibraryModuleAPI!
    var reader: ReaderModuleAPI!
    var home: HomeModuleAPI!

    let remotePresentation = RemoteHubPresentation()
    private(set) lazy var remoteRootViewController: UINavigationController = {
        remotePresentation.openLibrary = { [weak self] in
            Task { @MainActor in self?.selectTab(.desk) }
        }
        let hostingController = PaintedHostingController(page: RemoteHubView(presentation: remotePresentation))
        hostingController.view.backgroundColor = AppColors.uiBackground
        let nav = JournalNavigationController(rootViewController: hostingController)
        nav.view.backgroundColor = AppColors.uiBackground
        return nav
    }()

    /// Root navigation controller for the overseas-only Public Domain Library ("公开书库") tab.
    /// Lazily instantiated only when regional compliance gating allows it.
    private(set) lazy var publicLibraryRootViewController: UINavigationController = {
        let view = PublicLibraryView(
            bookRepository: books,
            libraryService: library.service,
            onOpenBook: { [weak self] book in
                self?.openBook(book)
            }
        )
        let hostingController = PaintedHostingController(page: view)
        hostingController.view.backgroundColor = AppColors.uiBackground
        let nav = JournalNavigationController(rootViewController: hostingController)
        nav.view.backgroundColor = AppColors.uiBackground
        return nav
    }()

    /// Root navigation controller for the unified Journal ("印记") tab.
    private(set) lazy var journalRootViewController: UINavigationController = {
        let hostingController = PaintedHostingController(page: JournalView())
        hostingController.view.backgroundColor = AppColors.uiBackground
        let nav = JournalNavigationController(rootViewController: hostingController)
        nav.view.backgroundColor = AppColors.uiBackground
        return nav
    }()

    /// Pending locator to navigate to when opening a book (from Journal / MyNotes, etc.)
    var pendingNavigationTarget: (bookId: Book.Id, locator: Locator)?

    weak var tabBarController: UITabBarController?

    let readium: Readium
    let db: Database
    let cloudSync: CloudSyncService

    let books: BookRepository
    let readingSessions: ReadingSessionRepository
    let bookmarkRepository: BookmarkRepository
    let highlightRepository: HighlightRepository
    let opdsFeeds: OPDSFeedRepository
    private var sampleBookStartupTask: Task<Void, Never>?

    fileprivate lazy var documentPickerDelegate = DocumentPickerDelegate(module: self)

    init() throws {
        StartupProfiler.shared.record("AppModule Init Start")

        let file = Paths.library.appendingPath("database.db", isDirectory: false)
        StartupProfiler.shared.record("AppModule: Initializing SQLite Database Queue")
        db = try Database(file: file.url)
        cloudSync = CloudSyncService(db: db)
        print("Created database at \(file.path)")

        let bookmarks = BookmarkRepository(db: db)
        let highlights = HighlightRepository(db: db)
        bookmarkRepository = bookmarks
        highlightRepository = highlights

        StartupProfiler.shared.record("AppModule: Initializing Readium Opener & Server")
        readium = Readium()
        books = BookRepository(db: db)
        readingSessions = ReadingSessionRepository(db: db)
        opdsFeeds = OPDSFeedRepository(db: db)

        StartupProfiler.shared.record("AppModule: Initializing Submodules (Library, Reader, Home)")
        library = LibraryModule(
            delegate: self,
            books: books,
            opdsFeeds: opdsFeeds,
            readium: readium
        )

        reader = ReaderModule(
            delegate: self,
            books: books,
            bookmarks: bookmarks,
            highlights: highlights,
            readium: readium
        )

        home = HomeModule(
            delegate: self,
            books: books
        )

        // Set Readium 2's logging minimum level.
        #if DEBUG
        ReadiumEnableLog(withMinimumSeverityLevel: .debug)
        #endif

        Self.shared = self

        let booksRepo = books
        let libraryService = library.service
        sampleBookStartupTask = Task {
            await OnboardingSamplePublication.seedInitialSampleBookIfNeeded(books: booksRepo) { url in
                guard let source = url.anyURL.absoluteURL else {
                    throw LibraryError.importFailed(URLError(.badURL))
                }
                _ = try await libraryService.importPublication(from: source, sender: nil)
            }
            await OnboardingSamplePublication.migrateLegacySampleBookIfNeeded(books: booksRepo)
        }

        // Defer RevenueCat + StoreKit verification + CloudKit sync until right after the
        // first frame paints so cold launch stays instantaneous and never acts on a stale
        // cached Pro flag before verification.
        let readingSessionsRepo = readingSessions
        Task { [cloudSync, readingSessionsRepo] in
            if let existingSessions = try? await readingSessionsRepo.all(), !existingSessions.isEmpty {
                ReadingStatsStore.shared.enqueueMergeReadingSessions(existingSessions)
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            await MainActor.run {
                RevenueCatConfiguration.configure()
            }
            await ProPurchaseManager.shared.verifyCurrentEntitlements()
            await cloudSync.start()
        }

        StartupProfiler.shared.record("AppModule Init End")

        // NOTE: Orphaned-file cleanup deliberately does NOT run at launch.
        // Cold-starting from Files/Share runs an import concurrently with
        // launch; a cleanup racing it deleted freshly imported publications
        // from Documents/ before their database row existed. Cleanup now runs
        // on `applicationDidEnterBackground` (see AppDelegate).
    }

    /// Presents Settings (`MeView`) as a clean modal drawer from any screen or `⌘,`.
    @MainActor
    func presentSettings(from presenter: UIViewController? = nil) {
        let host = presenter ?? topMostPresenter()
        guard let host else { return }

        weak var presentedSheet: UIViewController?
        let settingsRoot = NavigationView {
            MeView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        SheetCloseButton {
                            presentedSheet?.dismiss(animated: true)
                        }
                    }
                }
        }
        .navigationViewStyle(.stack)

        let controller = UIHostingController(rootView: settingsRoot)
        let isRegular = host.traitCollection.horizontalSizeClass == .regular
        controller.modalPresentationStyle = isRegular ? .formSheet : .pageSheet
        if isRegular {
            controller.preferredContentSize = CGSize(width: 580, height: 680)
        } else if let sheet = controller.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        presentedSheet = controller
        PostHogAnalytics.shared.screen("me")
        host.present(controller, animated: true)
    }

    /// From the reminder before the trial ends
    @MainActor
    func showProStatus() {
        selectTab(.desk)
        home.showProStatus(source: "trial_notification")
    }

    /// Opens a book in the Reader, optionally navigating to a specific locator.
    @MainActor
    func openBook(_ book: Book, locator: Locator? = nil) {
        Task { @MainActor in
            let nav = preferredReaderNavigationController()
            do {
                try await openBookAndAwait(book, locator: locator)
            } catch {
                presentError(UserError(error), from: nav)
            }
        }
    }

    /// Opens a book in the Reader and awaits full publication validation & presentation,
    /// throwing on failure (used by App Intents so Shortcuts accurately reports failures).
    @MainActor
    func openBookAndAwait(
        _ book: Book,
        locator: Locator? = nil,
        in navigationController: UINavigationController? = nil
    ) async throws {
        guard let bookId = book.id else {
            throw LibraryError.bookNotFound
        }

        if let locator {
            pendingNavigationTarget = (bookId, locator)
        }

        let nav = navigationController ?? preferredReaderNavigationController()
        if nav === home.rootViewController {
            selectTab(.desk)
        }
        nav.popToRootViewController(animated: false)

        guard let pub = try await library.openBook(book, sender: nav) else {
            throw LibraryError.bookNotFound
        }
        try await reader.presentPublicationAndAwait(publication: pub, book: book, in: nav)
    }

    /// Optional Scheme-B cold-launch helper: immediately resumes the user's last-read book
    /// unless an explicit navigation (such as an App Intent or incoming URL) claimed launch.
    @MainActor
    func autoOpenLastReadBookIfAvailable(shouldStillOpen: @MainActor () -> Bool = { true }) async {
        guard shouldStillOpen() else { return }
        guard let all = try? await books.allOnce(),
              shouldStillOpen(),
              let selected = ContinueReadingSelector.select(from: all, lastReadIds: LastReadBooks.orderedIds)
        else {
            return
        }
        openBook(selected)
    }

    @MainActor
    private func preferredReaderNavigationController() -> UINavigationController {
        home.rootViewController
    }

    @MainActor
    private func topMostPresenter() -> UIViewController? {
        var top: UIViewController? = tabBarController ?? home.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    /// Brings files to the desk, where the new books show up.
    @MainActor
    func importFiles(_ urls: [URL]) {
        let vc = home.rootViewController
        Task {
            NotificationCenter.default.post(name: .deskImportDidChange, object: true)
            defer { NotificationCenter.default.post(name: .deskImportDidChange, object: false) }
            do {
                try await library.service.importPublications(from: urls, sender: vc)
                PostHogAnalytics.shared.capture("book_imported", properties: [
                    "count": urls.count,
                    "source": "file_picker"
                ])
            } catch LibraryError.bookLimitReached {
                let paywall = UIHostingController(rootView: PaywallView(context: .bookLimit, analyticsSource: "library_book_limit"))
                paywall.modalPresentationStyle = .formSheet
                vc.present(paywall, animated: true)
            } catch {
                presentError(UserError(error), from: vc)
            }
        }
    }
}

extension Notification.Name {
    /// The object says whether files are on their way to the desk.
    static let deskImportDidChange = Notification.Name("PagePilotDeskImportDidChange")
}

fileprivate final class DocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
    weak var module: AppModule?

    init(module: AppModule) {
        self.module = module
        super.init()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !urls.isEmpty else { return }
        module?.importFiles(urls)
    }
}

extension AppModule: ModuleDelegate {
    func presentAlert(_ title: String, message: String, from viewController: UIViewController) {
        DispatchQueue.main.async {
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            let dismissButton = UIAlertAction(title: NSLocalizedString("ok_button", comment: "Alert button"), style: .cancel)
            alert.addAction(dismissButton)
            viewController.present(alert, animated: true)
        }
    }

    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController) {
        viewController.alert(error)
    }
}

extension AppModule: LibraryModuleDelegate {
    func libraryDidSelectPublication(_ publication: Publication, book: Book) {
        reader.presentPublication(publication: publication, book: book, in: library.rootViewController)
    }
}

extension AppModule: ReaderModuleDelegate {}

extension AppModule: HomeModuleDelegate {
    @MainActor
    func homeDidSelectContinueReading(bookId: Book.Id) async {
        await openBookFromHome(bookId: bookId)
    }

    @MainActor
    func homeDidRequestSample() async {
        let nav = home.rootViewController
        await sampleBookStartupTask?.value
        do {
            if let id = try await books.getByIdentifier(OnboardingSamplePublication.identifier)?.id {
                await openBookFromHome(bookId: id)
                return
            }
            let url = try await OnboardingSamplePublication.makeURL()
            defer { try? FileManager.default.removeItem(at: url) }
            guard let source = url.anyURL.absoluteURL else { throw LibraryError.importFailed(URLError(.badURL)) }
            let book = try await library.importPublication(from: source, sender: nav)
            guard let id = book.id else { throw LibraryError.bookNotFound }
            await openBookFromHome(bookId: id)
        } catch {
            presentError(UserError(error), from: nav)
        }
    }

    func homeDidSelectGoToLibrary() {
        homeDidRequestImportLocalFiles()
    }

    func homeDidRequestImportLocalFiles() {
        DispatchQueue.main.async {
            var types = DocumentTypes.main.supportedUTTypes
            types.append(UTType.text)
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
            picker.allowsMultipleSelection = true
            picker.delegate = self.documentPickerDelegate
            self.home.rootViewController.present(picker, animated: true)
        }
    }

    func homeDidRequestWebArticleImport(initialURL: String? = nil, autoStart: Bool = false) {
        DispatchQueue.main.async {
            let sheet = WebArticleImportSheet(
                library: self.library.service,
                initialURLString: initialURL,
                autoStartIfValidURL: autoStart,
                onImported: { [weak self] book in
                    guard let self, let bookId = book.id else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        Task { await self.openBookFromHome(bookId: bookId) }
                    }
                }
            )
            let controller = UIHostingController(rootView: sheet)
            controller.modalPresentationStyle = .formSheet
            let presenter = self.home.rootViewController.presentedViewController ?? self.home.rootViewController
            presenter.present(controller, animated: true)
        }
    }

    func homeDidRequestWebDAV() {
        DispatchQueue.main.async {
            let webdavView = WebDAVLibraryView(
                library: self.library.service,
                onOpenBook: { [weak self] book in
                    guard let self, let bookId = book.id else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        Task { await self.openBookFromHome(bookId: bookId) }
                    }
                }
            )
            let controller = UIHostingController(rootView: webdavView)
            controller.modalPresentationStyle = .formSheet
            let presenter = self.home.rootViewController.presentedViewController ?? self.home.rootViewController
            presenter.present(controller, animated: true)
        }
    }

    func homeDidRequestWiFiTransfer() {
        DispatchQueue.main.async {
            PostHogAnalytics.shared.screen("wifi_transfer")
            let wifiView = WiFiTransferView(library: self.library.service)
            let controller = UIHostingController(rootView: wifiView)
            controller.modalPresentationStyle = .formSheet
            self.home.rootViewController.present(controller, animated: true)
        }
    }

    func homeDidRequestDeviceTransfer(books: [Book]) {
        DispatchQueue.main.async {
            PostHogAnalytics.shared.screen("device_transfer")
            let transferView = DeviceTransferView(books: books, library: self.library.service)
            let controller = UIHostingController(rootView: transferView)
            controller.modalPresentationStyle = .formSheet
            self.home.rootViewController.present(controller, animated: true)
        }
    }

    func homeDidRequestOPDSFeeds() {
        presentOPDSFeeds(from: home.rootViewController)
    }

    private func presentOPDSFeeds(from presenter: UIViewController) {
        DispatchQueue.main.async {
            PostHogAnalytics.shared.screen("opds_catalog")
            weak var navController: UINavigationController?
            let vc = OPDSFeedListViewController(
                feeds: self.opdsFeeds,
                library: self.library.service,
                onPublicationImported: { [weak self] book in
                    guard let self, let bookId = book.id else { return }
                    navController?.dismiss(animated: true) {
                        Task { @MainActor in
                            await self.openBookFromHome(bookId: bookId)
                        }
                    }
                }
            )
            let nav = UINavigationController(rootViewController: vc)
            navController = nav
            nav.modalPresentationStyle = .formSheet
            presenter.present(nav, animated: true)
        }
    }

    func homeDidRequestBookDetails(book: Book) {
        Task { @MainActor in
            let nav = home.rootViewController
            do {
                guard let publication = try await library.openBook(book, sender: nav) else { return }
                weak var presentedSheet: UIViewController?
                let metadataView = NavigationStack {
                    PublicationMetadataView(
                        publication: publication,
                        book: book,
                        onOpen: { [weak self] in
                            presentedSheet?.dismiss(animated: true) {
                                self?.reader.presentPublication(publication: publication, book: book, in: nav)
                            }
                        }
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            SheetCloseButton {
                                presentedSheet?.dismiss(animated: true)
                            }
                        }
                    }
                }
                let controller = UIHostingController(rootView: metadataView)
                controller.modalPresentationStyle = .formSheet
                presentedSheet = controller
                nav.present(controller, animated: true)
            } catch {
                presentError(UserError(error), from: nav)
            }
        }
    }

    @MainActor
    func homeDidRequestDeleteBooks(_ books: [Book]) async -> [Book] {
        var failed: [Book] = []
        for book in books {
            do {
                try await library.service.remove(book)
            } catch {
                failed.append(book)
            }
        }
        return failed
    }

    func homeDidRequestSettings() {
        Task { @MainActor in
            presentSettings(from: home.rootViewController)
        }
    }

    /// Selects a main application tab safely regardless of whether 3 or 4 tabs are currently visible.
    @MainActor
    func selectTab(_ tab: MainAppTab) {
        guard let tabBar = tabBarController else { return }
        if #available(iOS 18.0, *) {
            if let target = tabBar.tab(forIdentifier: tab.rawValue) {
                tabBar.selectedTab = target
                PostHogAnalytics.shared.screen(tab.rawValue)
            }
        } else if let viewControllers = tabBar.viewControllers {
            let targetVC: UIViewController?
            switch tab {
            case .desk: targetVC = home.rootViewController
            case .publicLibrary:
                targetVC = PublicLibraryAvailabilityService.shared.isAvailable ? publicLibraryRootViewController : nil
            case .remote: targetVC = remoteRootViewController
            case .journal: targetVC = journalRootViewController
            }
            if let targetVC, let index = viewControllers.firstIndex(where: { $0 === targetVC }) {
                tabBar.selectedIndex = index
                PostHogAnalytics.shared.screen(tab.rawValue)
            }
        }
        #if targetEnvironment(macCatalyst)
        if let scene = tabBar.viewIfLoaded?.window?.windowScene {
            UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil)
        }
        #endif
    }

    func homeDidRequestJournal() {
        Task { @MainActor in
            selectTab(.journal)
        }
    }

    func homeDidRequestPublicLibrary() {
        Task { @MainActor in
            guard PublicLibraryAvailabilityService.shared.isAvailable else { return }
            selectTab(.publicLibrary)
        }
    }

    func homeDidRequestWatchSettings() {
        Task { @MainActor in
            weak var presentedSheet: UIViewController?
            let root: AnyView
            if UIDevice.current.userInterfaceIdiom == .pad {
                root = AnyView(
                    NavigationStack {
                        IPadWatchConnectionView()
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    SheetCloseButton { presentedSheet?.dismiss(animated: true) }
                                }
                            }
                    }
                )
            } else {
                root = AnyView(
                    NavigationStack {
                        WatchSettingsView()
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    SheetCloseButton { presentedSheet?.dismiss(animated: true) }
                                }
                            }
                    }
                )
            }
            let controller = UIHostingController(rootView: root)
            controller.modalPresentationStyle = .formSheet
            presentedSheet = controller
            home.rootViewController.present(controller, animated: true)
        }
    }

    @MainActor
    private func openBookFromHome(bookId: Book.Id) async {
        let nav = home.rootViewController
        do {
            guard let book = try await books.get(bookId) else { throw LibraryError.bookNotFound }
            guard let pub = try await library.openBook(book, sender: nav) else { return }
            try await reader.presentPublicationAndAwait(publication: pub, book: book, in: nav)
        } catch {
            presentError(UserError(error), from: nav)
        }
    }
}
