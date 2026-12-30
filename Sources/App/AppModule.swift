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

protocol ModuleDelegate: AnyObject {
    func presentAlert(_ title: String, message: String, from viewController: UIViewController)
    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController)
}

/// Main application module owning sub-modules (library, reader, home/desk, journal) and routing.
final class AppModule {
    static weak var shared: AppModule?

    var library: LibraryModuleAPI!
    var reader: ReaderModuleAPI!
    var home: HomeModuleAPI!

    let remotePresentation = RemoteHubPresentation()
    private(set) lazy var remoteRootViewController: UINavigationController = {
        remotePresentation.openLibrary = { [weak self] in Task { @MainActor in self?.selectTab(.desk) } }
        return makeTabNavigation(page: RemoteHubView(presentation: remotePresentation))
    }()

    private(set) lazy var publicLibraryRootViewController: UINavigationController = makeTabNavigation(
        page: PublicLibraryView(bookRepository: books, libraryService: library.service, onOpenBook: { [weak self] in self?.openBook($0) })
    )

    private(set) lazy var journalRootViewController: UINavigationController = makeTabNavigation(page: JournalView())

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
        library = LibraryModule(books: books, readium: readium)
        reader = ReaderModule(delegate: self, books: books, bookmarks: bookmarks, highlights: highlights, readium: readium)
        home = HomeModule(delegate: self, books: books)

        #if DEBUG
        ReadiumEnableLog(withMinimumSeverityLevel: .debug)
        #endif
        Self.shared = self

        let booksRepo = books
        let libraryService = library.service
        sampleBookStartupTask = Task {
            await OnboardingSamplePublication.seedInitialSampleBookIfNeeded(books: booksRepo) { url in
                guard let source = url.anyURL.absoluteURL else { throw LibraryError.importFailed(URLError(.badURL)) }
                _ = try await libraryService.importPublication(from: source, sender: nil)
            }
            await OnboardingSamplePublication.migrateLegacySampleBookIfNeeded(books: booksRepo)
        }

        let readingSessionsRepo = readingSessions
        let widgetBooksRepo = books
        let widgetHighlightsRepo = highlights
        Task { [cloudSync, readingSessionsRepo, widgetBooksRepo, widgetHighlightsRepo] in
            if let existingSessions = try? await readingSessionsRepo.all(), !existingSessions.isEmpty {
                ReadingStatsStore.shared.enqueueMergeReadingSessions(existingSessions)
            }
            await MainActor.run {
                PagePilotWidgetSyncCoordinator.shared.start(books: widgetBooksRepo, highlights: widgetHighlightsRepo)
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            await MainActor.run { RevenueCatConfiguration.configure() }
            await ProPurchaseManager.shared.verifyCurrentEntitlements()
            await cloudSync.start()
        }
        StartupProfiler.shared.record("AppModule Init End")
    }

    private func makeTabNavigation<Page: View>(page: Page) -> UINavigationController {
        let hostingController = PaintedHostingController(page: page)
        hostingController.view.backgroundColor = AppColors.uiBackground
        let nav = JournalNavigationController(rootViewController: hostingController)
        nav.view.backgroundColor = AppColors.uiBackground
        return nav
    }

    @MainActor
    func presentSettings(from presenter: UIViewController? = nil) {
        guard let host = presenter ?? topMostPresenter() else { return }
        weak var presentedSheet: UIViewController?
        let settingsRoot = NavigationView {
            MeView().toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton { presentedSheet?.dismiss(animated: true) }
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

    @MainActor
    func showProStatus() {
        selectTab(.desk)
        home.showProStatus(source: "trial_notification")
    }

    @MainActor
    func showTrialCancelOffer() {
        selectTab(.desk)
        home.showTrialCancelOffer(source: "trial_cancelled_notification")
    }

    @MainActor
    func openBook(_ book: Book, locator: Locator? = nil) {
        Task { @MainActor in
            let nav = home.rootViewController
            do {
                try await openBookAndAwait(book, locator: locator)
            } catch {
                presentError(UserError(error), from: nav)
            }
        }
    }

    @MainActor
    func openBookAndAwait(
        _ book: Book,
        locator: Locator? = nil,
        in navigationController: UINavigationController? = nil
    ) async throws {
        guard let bookId = book.id else { throw LibraryError.bookNotFound }
        if let locator { pendingNavigationTarget = (bookId, locator) }
        let nav = navigationController ?? home.rootViewController
        if nav === home.rootViewController { selectTab(.desk) }
        nav.popToRootViewController(animated: false)
        guard let pub = try await library.openBook(book, sender: nav) else { throw LibraryError.bookNotFound }
        try await reader.presentPublicationAndAwait(publication: pub, book: book, in: nav)
    }

    @MainActor
    func autoOpenLastReadBookIfAvailable(shouldStillOpen: @MainActor () -> Bool = { true }) async {
        guard shouldStillOpen(),
              let all = try? await books.allOnce(),
              shouldStillOpen(),
              let selected = ContinueReadingSelector.select(from: all, lastReadIds: LastReadBooks.orderedIds) else {
            return
        }
        openBook(selected)
    }

    @MainActor
    func openContinueReadingFromWidget() async {
        guard let all = try? await books.allOnce(),
              let selected = PagePilotWidgetSyncCoordinator.selectWidgetBook(from: all) else {
            selectTab(.desk)
            return
        }
        openBook(selected)
    }

    @MainActor
    private func topMostPresenter() -> UIViewController? {
        var top: UIViewController? = tabBarController ?? home.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    @MainActor
    private func waitForDismissalIfNeeded(of viewController: UIViewController) async {
        for _ in 0..<20 {
            guard viewController.presentedViewController?.isBeingDismissed == true else { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    @MainActor
    func importFiles(_ urls: [URL]) {
        let vc = home.rootViewController
        Task {
            NotificationCenter.default.post(name: .deskImportDidChange, object: true)
            defer { NotificationCenter.default.post(name: .deskImportDidChange, object: false) }
            do {
                try await library.service.importPublications(from: urls, sender: vc)
                PostHogAnalytics.shared.capture("book_imported", properties: ["count": urls.count, "source": "file_picker"])
            } catch LibraryError.bookLimitReached {
                await waitForDismissalIfNeeded(of: vc)
                presentFormSheet(PaywallView(context: .bookLimit, analyticsSource: "library_book_limit"), from: vc)
            } catch {
                await waitForDismissalIfNeeded(of: vc)
                presentError(UserError(error), from: vc)
            }
        }
    }

    @MainActor
    private func presentFormSheet<Content: View>(
        _ view: Content,
        from presenter: UIViewController? = nil,
        usePresentedHost: Bool = false,
        screen: String? = nil
    ) {
        if let screen { PostHogAnalytics.shared.screen(screen) }
        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = .formSheet
        let base = presenter ?? home.rootViewController
        let host = usePresentedHost ? (base.presentedViewController ?? base) : base
        host.present(controller, animated: true)
    }

    @MainActor
    private func presentClosableNavigationSheet<Content: View>(
        from presenter: UIViewController,
        @ViewBuilder content: @escaping (@escaping ((() -> Void)?) -> Void) -> Content
    ) {
        weak var presentedSheet: UIViewController?
        let dismiss: ((() -> Void)?) -> Void = { completion in
            presentedSheet?.dismiss(animated: true, completion: completion)
        }
        let root = NavigationStack {
            content(dismiss).toolbar {
                ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss(nil) } }
            }
        }
        let controller = UIHostingController(rootView: root)
        controller.modalPresentationStyle = .formSheet
        presentedSheet = controller
        presenter.present(controller, animated: true)
    }
}

extension Notification.Name {
    static let deskImportDidChange = Notification.Name("PagePilotDeskImportDidChange")
}

fileprivate final class DocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
    weak var module: AppModule?
    init(module: AppModule) { self.module = module }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !urls.isEmpty else { return }
        module?.importFiles(urls)
    }
}

extension AppModule: ModuleDelegate {
    func presentAlert(_ title: String, message: String, from viewController: UIViewController) {
        DispatchQueue.main.async {
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("ok_button", comment: "Alert button"), style: .cancel))
            viewController.present(alert, animated: true)
        }
    }

    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController) {
        viewController.alert(error)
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

    func homeDidSelectGoToLibrary() { homeDidRequestImportLocalFiles() }

    func homeDidRequestImportLocalFiles() {
        Task { @MainActor in
            do {
                try await library.service.ensureCanImport(additionalBookCount: 1)
            } catch LibraryError.bookLimitReached {
                await waitForDismissalIfNeeded(of: home.rootViewController)
                presentFormSheet(PaywallView(context: .bookLimit, analyticsSource: "library_book_limit"), from: home.rootViewController)
                return
            } catch {
                // Fall back to opening the picker and letting import enforce the limit.
            }
            let extraTypes: [UTType] = ["mobi", "azw", "azw3", "prc"].compactMap { UTType(filenameExtension: $0) }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: DocumentTypes.main.supportedUTTypes + [UTType.text] + extraTypes)
            picker.allowsMultipleSelection = true
            picker.delegate = self.documentPickerDelegate
            self.home.rootViewController.present(picker, animated: true)
        }
    }

    func homeDidRequestWebArticleImport(initialURL: String? = nil, autoStart: Bool = false) {
        Task { @MainActor in
            presentFormSheet(
                WebArticleImportSheet(
                    library: library.service,
                    initialURLString: initialURL,
                    autoStartIfValidURL: autoStart,
                    onImported: { [weak self] in self?.scheduleOpenImportedBook($0) }
                ),
                usePresentedHost: true
            )
        }
    }

    func homeDidRequestWebDAV() {
        Task { @MainActor in
            guard ProPurchaseManager.shared.hasProAccess else {
                await waitForDismissalIfNeeded(of: home.rootViewController)
                presentFormSheet(
                    PaywallView(context: .webDAV, analyticsSource: "add_content_webdav"),
                    usePresentedHost: true
                )
                return
            }
            presentFormSheet(
                WebDAVLibraryView(library: library.service, onOpenBook: { [weak self] in self?.scheduleOpenImportedBook($0) }),
                usePresentedHost: true
            )
        }
    }

    func homeDidRequestWiFiTransfer() {
        Task { @MainActor in
            presentFormSheet(WiFiTransferView(library: library.service), screen: "wifi_transfer")
        }
    }

    func homeDidRequestDeviceTransfer(books: [Book]) {
        Task { @MainActor in
            presentFormSheet(DeviceTransferView(books: books, library: library.service), screen: "device_transfer")
        }
    }

    func homeDidRequestOPDSFeeds() {
        DispatchQueue.main.async {
            PostHogAnalytics.shared.screen("opds_catalog")
            weak var navController: UINavigationController?
            let vc = OPDSFeedListViewController(
                feeds: self.opdsFeeds,
                library: self.library.service,
                onPublicationImported: { [weak self] book in
                    guard let self, let bookId = book.id else { return }
                    navController?.dismiss(animated: true) {
                        Task { @MainActor in await self.openBookFromHome(bookId: bookId) }
                    }
                }
            )
            let nav = UINavigationController(rootViewController: vc)
            navController = nav
            nav.modalPresentationStyle = .formSheet
            self.home.rootViewController.present(nav, animated: true)
        }
    }

    func homeDidRequestBookDetails(book: Book) {
        Task { @MainActor in
            let nav = home.rootViewController
            do {
                guard let publication = try await library.openBook(book, sender: nav) else { return }
                presentClosableNavigationSheet(from: nav) { [weak self] dismiss in
                    PublicationMetadataView(publication: publication, book: book, onOpen: {
                        dismiss { self?.reader.presentPublication(publication: publication, book: book, in: nav) }
                    })
                }
            } catch {
                presentError(UserError(error), from: nav)
            }
        }
    }

    @MainActor
    func homeDidRequestDeleteBooks(_ books: [Book]) async -> [Book] {
        var failed: [Book] = []
        for book in books {
            do { try await library.service.remove(book) } catch { failed.append(book) }
        }
        return failed
    }

    func homeDidRequestSettings() {
        Task { @MainActor in presentSettings(from: home.rootViewController) }
    }

    @MainActor
    func selectTab(_ tab: MainAppTab) {
        guard let tabBar = tabBarController else { return }
        if #available(iOS 18.0, *) {
            if let target = tabBar.tab(forIdentifier: tab.rawValue) {
                tabBar.selectedTab = target
                PostHogAnalytics.shared.screen(tab.rawValue)
            }
        } else if let viewControllers = tabBar.viewControllers {
            let targetVC: UIViewController? = switch tab {
            case .desk: home.rootViewController
            case .publicLibrary: PublicLibraryAvailabilityService.shared.isAvailable ? publicLibraryRootViewController : nil
            case .remote: remoteRootViewController
            case .journal: journalRootViewController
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
        Task { @MainActor in selectTab(.journal) }
    }

    func homeDidRequestPublicLibrary() {
        Task { @MainActor in
            guard PublicLibraryAvailabilityService.shared.isAvailable else { return }
            selectTab(.publicLibrary)
        }
    }

    func homeDidRequestWatchSettings() {
        Task { @MainActor in
            presentClosableNavigationSheet(from: home.rootViewController) { _ in
                if UIDevice.current.userInterfaceIdiom == .pad {
                    IPadWatchConnectionView()
                } else {
                    WatchSettingsView()
                }
            }
        }
    }

    private func scheduleOpenImportedBook(_ book: Book) {
        guard let bookId = book.id else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            Task { await self.openBookFromHome(bookId: bookId) }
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
