//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Combine
import ReadiumShared
import SwiftUI
import UIKit

private enum MainTabIdentifier {
    static let desk = "desk"
    static let remote = "remote"
    static let journal = "journal"
}

@main
class AppDelegate: UIResponder, UIApplicationDelegate, UITabBarControllerDelegate {

    // MARK: - Global keyboard shortcuts

    /// App-wide shortcuts: tab switching, importing books, and opening Settings drawer.
    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(
                title: NSLocalizedString("sc_go_home", comment: "Keyboard shortcut: go to Desk tab"),
                action: #selector(selectHomeTab),
                input: "1",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: NSLocalizedString("remote_tab", comment: "Keyboard shortcut: go to Remote tab"),
                action: #selector(selectRemoteTab),
                input: "2",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: NSLocalizedString("sc_go_journal", comment: "Keyboard shortcut: go to Journal tab"),
                action: #selector(selectJournalTab),
                input: "3",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: NSLocalizedString("sc_open_settings", comment: "Keyboard shortcut: open Settings"),
                action: #selector(openSettingsDrawer),
                input: ",",
                modifierFlags: .command
            ),
        ]
        #if targetEnvironment(macCatalyst)
        commands.append(
            UIKeyCommand(
                title: NSLocalizedString("sc_import_book", comment: "Keyboard shortcut: import a book"),
                action: #selector(importBooksFromShortcut),
                input: "o",
                modifierFlags: .command
            )
        )
        for command in commands { command.wantsPriorityOverSystemBehavior = true }
        #endif
        return commands
    }

    func selectMainTab(_ index: Int) {
        guard let tabBar = app?.tabBarController else { return }
        let tabNames = ["desk", "remote", "journal"]
        guard tabNames.indices.contains(index) else { return }
        tabBar.selectedIndex = index
        PostHogAnalytics.shared.screen(tabNames[index])
        #if targetEnvironment(macCatalyst)
        if let scene = tabBar.viewIfLoaded?.window?.windowScene {
            UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil)
        }
        #endif
    }

    @objc private func selectHomeTab() { selectMainTab(0) }
    @objc private func selectRemoteTab() { selectMainTab(1) }
    @objc private func selectJournalTab() { selectMainTab(2) }
    @objc private func openSettingsDrawer() {
        Task { @MainActor in
            app?.presentSettings()
        }
    }
    @objc private func importBooksFromShortcut() {
        app?.homeDidRequestImportLocalFiles()
    }

    let hasSeenOnboardingKey = "hasSeenOnboarding"
    private(set) var app: AppModule!
    private var launchError: Error?
    private var subscriptions = Set<AnyCancellable>()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        StartupProfiler.shared.record("AppDelegate didFinishLaunching Start")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ResetOnboarding") {
            UserDefaults.standard.removeObject(forKey: hasSeenOnboardingKey)
            OnboardingProgressStore().reset()
        }
        #endif
        AppAppearancePreferences.configureLocalization()
        WatchPageTurnSettings.migrateDefaultTargetIfNeeded()
        do {
            app = try AppModule()
            observeAppearancePreferences()
            ReviewPromptManager.shared.recordAppLaunch()
        } catch {
            launchError = error
            print("Failed to initialize AppModule: \(error)")
        }

        // Configure audio session off the main launch thread so CoreAudio HAL plugin
        // loading does not block frame 0 while preserving background audio/TTS support.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.configureAudioSession()
        }

        // Defer non-rendering startup services to the next main runloop turn so
        // SceneDelegate presents the Desk immediately without SDK/XPC stalls.
        DispatchQueue.main.async {
            PostHogAnalytics.configure()
            PostHogAnalytics.shared.capture("$app_open")
            WatchPageTurnService.shared.activate()
        }

        // Defer App Shortcuts parameter refresh until after cold-launch UI settles
        // so linkd XPC & cover thumbnail indexing never compete with first frame.
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            PagePilotShortcuts.updateAppShortcutParameters()
        }

        // ActivityKit can outlive the app process. A fresh process has no
        // active Reader session yet, so dismiss any activity left by the
        // previous process before a new session can publish one.
        Task { @MainActor in
            await ReadingLiveActivityCoordinator.shared.reconcileOnLaunch()
        }

        // Re-assert the reading-reminder schedule (cleared by reinstall / OS).
        // Prompt for permission first on a fresh install, since the reminder
        // defaults to enabled and the toggle's onChange would otherwise never
        // fire to request it.
        Task {
            await ReadingReminderScheduler.shared.requestAuthorizationIfNeededOnLaunch()
            await ReadingReminderScheduler.shared.reschedule()
        }

        StartupProfiler.shared.record("AppDelegate didFinishLaunching End")
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        #if targetEnvironment(macCatalyst)
        if options.userActivities.contains(where: { $0.activityType == MacReaderSceneDelegate.activityType })
            || connectingSceneSession.stateRestorationActivity?.activityType == MacReaderSceneDelegate.activityType {
            let configuration = UISceneConfiguration(name: "Reader", sessionRole: connectingSceneSession.role)
            configuration.delegateClass = MacReaderSceneDelegate.self
            return configuration
        }
        #endif
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    /// Best-effort cleanup of orphaned files from crashed imports or failed
    /// deletes. Runs on background entry rather than at launch, where it
    /// raced cold-start imports and deleted freshly imported publications.
    func applicationDidEnterBackground(_ application: UIApplication) {
        PostHogAnalytics.shared.capture("$app_background")
        guard let service = app?.library.service else { return }
        let taskID = application.beginBackgroundTask(withName: "OrphanedFileCleanup") {}
        Task.detached {
            await service.cleanOrphanedFiles()
            application.endBackgroundTask(taskID)
        }
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        PostHogAnalytics.shared.capture("$app_foreground")
    }

    /// Configures the shared `AVAudioSession` so that audio features (audiobook
    /// playback and text-to-speech) keep playing when the app is sent to the
    /// background or the device is locked.
    ///
    /// Without this, the default `soloAmbient` category silences audio as soon
    /// as the app is backgrounded, which makes the `audio` UIBackgroundMode
    /// declared in Info.plist appear non-functional during App Review.
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .spokenAudio
            )
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
    }

    func makeRootViewController() -> UIViewController {
        guard app != nil else {
            return makeLaunchFailureViewController()
        }

        let deskViewController = app.home.rootViewController

        let tabBarController: UITabBarController
        if #available(iOS 18.0, *) {
            tabBarController = makeModernTabBarController(
                deskViewController: deskViewController,
                remoteProvider: { [weak app] in
                    app?.remoteRootViewController ?? UIViewController()
                },
                journalProvider: { [weak app] in
                    app?.journalRootViewController ?? UIViewController()
                }
            )
        } else {
            tabBarController = makeLegacyTabBarController(
                deskViewController: deskViewController,
                remoteViewController: app.remoteRootViewController,
                journalViewController: app.journalRootViewController
            )
        }

        configureTabBarAppearance(for: tabBarController)
        app.tabBarController = tabBarController
        return tabBarController
    }

    @available(iOS 18.0, *)
    private func makeModernTabBarController(
        deskViewController: UIViewController,
        remoteProvider: @escaping () -> UIViewController,
        journalProvider: @escaping () -> UIViewController
    ) -> UITabBarController {
        func makeTab(
            titleKey: String,
            systemImage: String,
            identifier: String,
            provider: @escaping () -> UIViewController
        ) -> UITab {
            UITab(
                title: NSLocalizedString(titleKey, comment: "Tab bar item"),
                image: UIImage(systemName: systemImage),
                identifier: identifier,
                viewControllerProvider: { _ in provider() }
            )
        }

        let tabBarController = UITabBarController(tabs: [
            makeTab(titleKey: "desk_tab", systemImage: "books.vertical", identifier: MainTabIdentifier.desk, provider: { deskViewController }),
            makeTab(titleKey: "remote_tab", systemImage: "ipad.and.iphone", identifier: MainTabIdentifier.remote, provider: remoteProvider),
            makeTab(titleKey: "journal_tab", systemImage: "sparkles", identifier: MainTabIdentifier.journal, provider: journalProvider),
        ])
        tabBarController.delegate = self
        tabBarController.customizationIdentifier = "com.panyang.PagePilot.main.v3"

        if PagePilotReaderHost.isSupported {
            tabBarController.mode = .tabSidebar
            tabBarController.sidebar.preferredLayout = .tile
        }

        return tabBarController
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        true
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, displayedViewControllersFor tab: UITab, proposedViewControllers: [UIViewController]) -> [UIViewController] {
        proposedViewControllers
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        let index = tabBarController.selectedIndex
        let tabNames = ["desk", "remote", "journal"]
        if tabNames.indices.contains(index) {
            PostHogAnalytics.shared.screen(tabNames[index])
        }
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) {
        PostHogAnalytics.shared.screen(tab.identifier)
    }

    private func makeLegacyTabBarController(
        deskViewController: UIViewController,
        remoteViewController: UIViewController,
        journalViewController: UIViewController
    ) -> UITabBarController {
        func makeItem(title: String, systemImage: String) -> UITabBarItem {
            UITabBarItem(
                title: NSLocalizedString(title, comment: "Tab bar item"),
                image: UIImage(systemName: systemImage),
                tag: 0
            )
        }

        deskViewController.tabBarItem = makeItem(title: "desk_tab", systemImage: "books.vertical")
        remoteViewController.tabBarItem = makeItem(title: "remote_tab", systemImage: "ipad.and.iphone")
        journalViewController.tabBarItem = makeItem(title: "journal_tab", systemImage: "sparkles")

        let tabBarController = UITabBarController()
        tabBarController.viewControllers = [
            deskViewController,
            remoteViewController,
            journalViewController,
        ]
        tabBarController.delegate = self
        return tabBarController
    }

    private func configureTabBarAppearance(for tabBarController: UITabBarController) {
        let tabBarAppearance = UITabBarAppearance()
        tabBarAppearance.configureWithDefaultBackground()
        tabBarController.tabBar.standardAppearance = tabBarAppearance
        tabBarController.tabBar.scrollEdgeAppearance = nil

        let navBarAppearance = UINavigationBarAppearance()
        navBarAppearance.configureWithDefaultBackground()
        navBarAppearance.shadowColor = .clear
        UINavigationBar.appearance().standardAppearance = navBarAppearance

        let scrollEdgeAppearance = UINavigationBarAppearance()
        scrollEdgeAppearance.configureWithTransparentBackground()
        UINavigationBar.appearance().scrollEdgeAppearance = scrollEdgeAppearance
    }

    private func makeLaunchFailureViewController() -> UIViewController {
        let message = launchError.map { UserError($0).message } ?? "error".localized
        let view = VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(.red)
            Text("PagePilot")
                .font(.title2.bold())
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)

        return UIHostingController(rootView: view)
    }

    func updateTabBarLocalization() {
        guard app != nil else { return }
        guard let tabBarController = app.tabBarController else { return }

        if #available(iOS 18.0, *) {
            tabBarController.tab(forIdentifier: MainTabIdentifier.desk)?.title =
                NSLocalizedString("desk_tab", comment: "Tab bar item")
            tabBarController.tab(forIdentifier: MainTabIdentifier.remote)?.title =
                NSLocalizedString("remote_tab", comment: "Tab bar item")
            tabBarController.tab(forIdentifier: MainTabIdentifier.journal)?.title =
                NSLocalizedString("journal_tab", comment: "Tab bar item")
            return
        }

        guard let tabBarItems = tabBarController.tabBar.items, tabBarItems.count >= 3 else { return }

        tabBarItems[0].title = NSLocalizedString("desk_tab", comment: "Tab bar item")
        tabBarItems[1].title = NSLocalizedString("remote_tab", comment: "Tab bar item")
        tabBarItems[2].title = NSLocalizedString("journal_tab", comment: "Tab bar item")
    }

    private func observeAppearancePreferences() {
        NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateTabBarLocalization()
                self?.updateVisibleLocalization()
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: AppAppearancePreferences.themeDidChange)
            .receive(on: RunLoop.main)
            .sink { _ in
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows)
                    .forEach(AppAppearancePreferences.applyTheme(to:))
            }
            .store(in: &subscriptions)
    }

    private func updateVisibleLocalization() {
        guard app != nil else { return }
        app.library.rootViewController.viewControllers
            .compactMap { $0 as? LibraryViewController }
            .forEach { $0.updateLocalizedContent() }
    }

    /// Opens a book that was selected during onboarding.
    @MainActor
    func openBookAfterOnboarding(_ book: Book, from rootViewController: UIViewController) async {
        guard let app else { return }

        app.tabBarController?.selectedIndex = 0
        let nav = app.home.rootViewController
        nav.popToRootViewController(animated: false)

        do {
            guard let publication = try await app.library.openBook(book, sender: nav) else { return }
            UserDefaults.standard.set(true, forKey: hasSeenOnboardingKey)
            app.reader.presentPublication(publication: publication, book: book, in: nav)
        } catch {
            presentErrorIfPossible(error, from: nav)
        }
    }

    private func presentErrorIfPossible(_ error: Error, from viewController: UIViewController) {
        if let convertible = error as? UserErrorConvertible {
            viewController.alert(convertible)
        } else {
            print(error)
        }
    }

    func application(_ application: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard let url = url.anyURL.absoluteURL, let vc = activeRootViewController else {
            return false
        }

        if !UserDefaults.standard.bool(forKey: hasSeenOnboardingKey) {
            NotificationCenter.default.post(name: .onboardingImportURLRequested, object: url.url)
            return true
        }

        importPublication(from: url, sender: vc)
        return true
    }

    /// External document entry (Files → Open In / Share). Imports if needed,
    /// then opens the book in the reader instead of leaving the user on the
    /// bookshelf.
    func importPublication(from url: AbsoluteURL, sender vc: UIViewController) {
        guard app != nil else { return }

        Task {
            do {
                let book = try await app.library.importPublication(from: url, sender: vc, progress: { _ in })
                await openImportedBook(book)
            } catch {
                await MainActor.run {
                    guard let error = error as? UserErrorConvertible else {
                        print(error)
                        return
                    }
                    vc.alert(error)
                }
            }
        }
    }

    @MainActor
    private func openImportedBook(_ book: Book) async {
        guard let app else { return }

        app.tabBarController?.selectedIndex = 0
        let nav = app.home.rootViewController
        nav.popToRootViewController(animated: false)

        do {
            guard let publication = try await app.library.openBook(book, sender: nav) else { return }
            app.reader.presentPublication(publication: publication, book: book, in: nav)
        } catch {
            presentErrorIfPossible(error, from: nav)
        }
    }

    private var activeRootViewController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }

    func presentOnboardingIfNeeded(
        from presentingViewController: UIViewController,
        initialURL: AbsoluteURL? = nil
    ) {
        guard app != nil else { return }

        guard !UserDefaults.standard.bool(forKey: hasSeenOnboardingKey) else {
            return
        }

        DispatchQueue.main.async { [weak self, weak presentingViewController] in
            guard
                let self,
                let presentingViewController,
                presentingViewController.presentedViewController == nil
            else {
                return
            }

            let platform: OnboardingFlow.Platform = PagePilotReaderHost.isSupported
                ? .iPad
                : .iPhone
            let progressStore = OnboardingProgressStore()
            let flow = progressStore.load(platform: platform)

            let onboardingView = OnboardingView(
                flow: flow,
                importPublication: { [weak self, weak presentingViewController] url in
                    guard let self,
                          let presentingViewController,
                          let absoluteURL = url.anyURL.absoluteURL
                    else {
                        throw LibraryError.importFailed(URLError(.badURL))
                    }
                    let book = try await self.app.library.importPublication(
                        from: absoluteURL,
                        sender: presentingViewController
                    )
                    guard let bookID = book.id?.rawValue else {
                        throw LibraryError.importFailed(URLError(.cannotCreateFile))
                    }
                    return OnboardingPublicationPresentation(
                        bookID: bookID,
                        title: book.title,
                        coverURL: book.cover?.url
                    )
                },
                loadPublication: { [weak self] rawBookID in
                    guard let self,
                          let book = try? await self.app.books.get(Book.Id(rawValue: rawBookID))
                    else {
                        return nil
                    }
                    return OnboardingPublicationPresentation(
                        bookID: rawBookID,
                        title: book.title,
                        coverURL: book.cover?.url
                    )
                },
                presentWebImport: { [weak self, weak presentingViewController] onImported in
                    guard let self, let presentingViewController else { return }
                    let presenter = presentingViewController.presentedViewController ?? presentingViewController
                    let sheet = WebArticleImportSheet(
                        library: self.app.library.service,
                        onImported: { book in
                            guard let bookID = book.id?.rawValue else { return }
                            let publication = OnboardingPublicationPresentation(
                                bookID: bookID,
                                title: book.title,
                                coverURL: book.cover?.url
                            )
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onImported(publication)
                            }
                        }
                    )
                    let controller = UIHostingController(rootView: sheet)
                    controller.modalPresentationStyle = .formSheet
                    presenter.present(controller, animated: true)
                },
                presentWiFiTransfer: { [weak self, weak presentingViewController] onImported in
                    guard let self, let presentingViewController else { return }
                    let presenter = presentingViewController.presentedViewController ?? presentingViewController
                    weak var sheetController: UIViewController?
                    let wifiView = WiFiTransferView(
                        library: self.app.library.service,
                        onPublicationImported: { book in
                            guard let bookID = book.id?.rawValue else { return }
                            let publication = OnboardingPublicationPresentation(
                                bookID: bookID,
                                title: book.title,
                                coverURL: book.cover?.url
                            )
                            sheetController?.dismiss(animated: true) {
                                onImported(publication)
                            }
                        }
                    )
                    let controller = UIHostingController(rootView: wifiView)
                    controller.modalPresentationStyle = .formSheet
                    sheetController = controller
                    presenter.present(controller, animated: true)
                },
                presentOPDS: { [weak self, weak presentingViewController] onImported in
                    guard let self, let presentingViewController else { return }
                    let presenter = presentingViewController.presentedViewController ?? presentingViewController
                    weak var sheetController: UIViewController?
                    let feedList = OPDSFeedListViewController(
                        feeds: self.app.opdsFeeds,
                        library: self.app.library.service,
                        onPublicationImported: { book in
                            guard let bookID = book.id?.rawValue else { return }
                            let publication = OnboardingPublicationPresentation(
                                bookID: bookID,
                                title: book.title,
                                coverURL: book.cover?.url
                            )
                            sheetController?.dismiss(animated: true) {
                                onImported(publication)
                            }
                        }
                    )
                    let controller = UINavigationController(rootViewController: feedList)
                    controller.modalPresentationStyle = .formSheet
                    sheetController = controller
                    presenter.present(controller, animated: true)
                },
                onFlowChange: { flow in
                    progressStore.save(flow)
                },
                onOpenPublication: { [weak self, weak presentingViewController] rawBookID, _ in
                    guard let self, let presentingViewController else { return }
                    presentingViewController.dismiss(animated: true) {
                        Task {
                            guard let book = try? await self.app.books.get(Book.Id(rawValue: rawBookID)) else {
                                return
                            }
                            await self.openBookAfterOnboarding(book, from: presentingViewController)
                        }
                    }
                },
                onFinish: { [weak self, weak presentingViewController] in
                    guard let self, let presentingViewController else { return }
                    UserDefaults.standard.set(true, forKey: self.hasSeenOnboardingKey)
                    presentingViewController.dismiss(animated: true)
                },
                initialURL: initialURL?.url
            )

            let hostingController = UIHostingController(rootView: onboardingView)
            hostingController.modalPresentationStyle = .fullScreen
            // Present instantly without animation to prevent main tab bar flickering on cold start.
            presentingViewController.present(hostingController, animated: false)
        }
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private static var hasConsumedLaunchToReader = false

    private var appDelegate: AppDelegate {
        UIApplication.shared.delegate as! AppDelegate
    }

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        StartupProfiler.shared.record("SceneDelegate willConnectTo Start")
        guard let windowScene = scene as? UIWindowScene else { return }

        #if targetEnvironment(macCatalyst)
        // The app modules own one library navigation stack; only readers have
        // independent scenes. Reuse the library if macOS requests it again.
        if let existing = UIApplication.shared.connectedScenes.first(where: {
            $0 !== scene && ($0.delegate as? SceneDelegate)?.window != nil
        }) {
            UIApplication.shared.requestSceneSessionActivation(existing.session, userActivity: nil, options: nil)
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
            return
        }
        windowScene.sizeRestrictions?.minimumSize = CGSize(width: 600, height: 480)
        #endif
        let rootViewController = appDelegate.makeRootViewController()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        AppAppearancePreferences.applyTheme(to: window)
        self.window = window

        let args = ProcessInfo.processInfo.arguments
        let wantsSettings = args.contains("-SelectMeTab") || args.contains("-SelectSettingsTab")
        let wantsRemote = args.contains("-SelectRemoteTab")
        let wantsJournal = args.contains("-SelectJournalTab")
        let wantsLibrary = args.contains("-SelectLibraryTab")

        if wantsJournal, let tabBar = rootViewController as? UITabBarController {
            tabBar.selectedIndex = 2
        } else if wantsRemote, let tabBar = rootViewController as? UITabBarController {
            tabBar.selectedIndex = 1
        } else if wantsLibrary, let tabBar = rootViewController as? UITabBarController {
            tabBar.selectedIndex = 0
        }

        if wantsSettings {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                Task { @MainActor in
                    self?.appDelegate.app?.presentSettings(from: rootViewController)
                }
            }
        }

        let rawInitialURL = connectionOptions.urlContexts.first?.url
        let deepLinkWebURL = rawInitialURL.flatMap(WebArticleToEPUBConverter.parseDeepLink)
        let initialURL = deepLinkWebURL == nil ? rawInitialURL?.anyURL.absoluteURL : nil
        let hasSeenOnboarding = UserDefaults.standard.bool(forKey: appDelegate.hasSeenOnboardingKey)
        appDelegate.presentOnboardingIfNeeded(
            from: rootViewController,
            initialURL: hasSeenOnboarding ? nil : initialURL
        )

        let hasPendingIntent = AppIntentNavigationCoordinator.shared.hasPendingDestination
            || AppIntentNavigationCoordinator.shared.hasClaimedExplicitNavigation
        if let webURL = deepLinkWebURL {
            AppIntentNavigationCoordinator.shared.cancelAutoResume()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.appDelegate.app?.homeDidRequestWebArticleImport(
                    initialURL: webURL.absoluteString,
                    autoStart: true
                )
            }
        } else if hasSeenOnboarding, let url = initialURL {
            AppIntentNavigationCoordinator.shared.cancelAutoResume()
            appDelegate.importPublication(from: url, sender: rootViewController)
        } else if hasSeenOnboarding, AppIntentNavigationCoordinator.shared.hasPendingDestination {
            DispatchQueue.main.async {
                AppIntentNavigationCoordinator.shared.consumePendingIfReady()
            }
        } else if LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
            hasSeenOnboarding: hasSeenOnboarding,
            launchDirectlyEnabled: ReadingPreferences.launchDirectlyToReader,
            hasIncomingURL: initialURL != nil || deepLinkWebURL != nil,
            hasDebugTabOverride: wantsSettings || wantsJournal || wantsLibrary,
            alreadyConsumedThisLaunch: Self.hasConsumedLaunchToReader,
            hasPendingIntent: hasPendingIntent
        ) {
            Self.hasConsumedLaunchToReader = true
            AppIntentNavigationCoordinator.shared.scheduleAutoResumeIfUnclaimed(delaySeconds: 0.18) { [weak self] shouldStillOpen in
                await self?.appDelegate.app?.autoOpenLastReadBookIfAvailable(shouldStillOpen: shouldStillOpen)
            }
        }
        StartupProfiler.shared.record("SceneDelegate willConnectTo End")
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let rawURL = URLContexts.first?.url else {
            return
        }
        AppIntentNavigationCoordinator.shared.cancelAutoResume()

        if let webURL = WebArticleToEPUBConverter.parseDeepLink(rawURL) {
            appDelegate.app?.homeDidRequestWebArticleImport(
                initialURL: webURL.absoluteString,
                autoStart: true
            )
            return
        }

        guard
            let url = rawURL.anyURL.absoluteURL,
            let rootViewController = window?.rootViewController
        else {
            return
        }

        if UserDefaults.standard.bool(forKey: appDelegate.hasSeenOnboardingKey) {
            appDelegate.importPublication(from: url, sender: rootViewController)
        } else {
            NotificationCenter.default.post(name: .onboardingImportURLRequested, object: url.url)
        }
    }
}


import QuartzCore

final class StartupProfiler {
    static let shared = StartupProfiler()
    
    struct Event: Codable {
        let name: String
        let timestamp: Double
        let relativeTimeMs: Double
    }
    
    private let startTime: Double
    private var events: [Event] = []
    private let queue = DispatchQueue(label: "com.pagepilot.startupprofiler", qos: .utility)
    
    private init() {
        self.startTime = CACurrentMediaTime()
        let startEvent = Event(name: "App Launch Start", timestamp: startTime, relativeTimeMs: 0.0)
        events.append(startEvent)
    }
    
    func record(_ eventName: String) {
        let now = CACurrentMediaTime()
        let elapsed = (now - startTime) * 1000.0
        queue.async {
            let event = Event(name: eventName, timestamp: now, relativeTimeMs: elapsed)
            self.events.append(event)
            self.saveToFile()
        }
    }
    
    func printSummary() {
        queue.async {
            print("=== StartupProfiler Summary ===")
            for event in self.events {
                print(String(format: "[%.3f ms] %@", event.relativeTimeMs, event.name))
            }
            print("===============================")
        }
    }
    
    private func saveToFile() {
        guard let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let fileURL = documentsDirectory.appendingPathComponent("startup_performance.json")
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(self.events)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Failed to save startup performance json: \(error)")
        }
    }
}

#if targetEnvironment(macCatalyst)
final class MacReaderSceneDelegate: UIResponder, UIWindowSceneDelegate {
    static let activityType = "com.panyang.PagePilot.readBook"
    var window: UIWindow?
    private var activity: NSUserActivity?

    static func open(_ book: Book, from presenter: UIViewController) {
        guard let bookID = book.id else { return }
        let activity = NSUserActivity(activityType: activityType)
        activity.title = book.title
        activity.userInfo = ["bookID": bookID.rawValue]
        activity.targetContentIdentifier = "book.\(bookID.rawValue)"
        let existing = UIApplication.shared.openSessions.first {
            ($0.scene?.delegate as? MacReaderSceneDelegate)?.activity?.targetContentIdentifier == activity.targetContentIdentifier
        }
        if let readerScene = existing?.scene?.delegate as? MacReaderSceneDelegate,
           let navigation = readerScene.window?.rootViewController as? UINavigationController,
           let reader = navigation.topViewController {
            if let target = AppModule.shared?.pendingNavigationTarget, target.bookId == bookID {
                (reader as? ReaderLocationRouting)?.navigateToReadingLocation(target.locator)
                AppModule.shared?.pendingNavigationTarget = nil
            }
            if let session = MicroReadingLaunchStore.consume(for: bookID) {
                MicroReadingSessionPresenter.attach(session, to: reader)
            }
        }
        UIApplication.shared.requestSceneSessionActivation(existing, userActivity: activity, options: nil) { error in
            presenter.alert(UserError(error))
        }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        activity = connectionOptions.userActivities.first(where: { $0.activityType == Self.activityType })
            ?? session.stateRestorationActivity
        scene.userActivity = activity
        scene.title = activity?.title
        scene.sizeRestrictions?.minimumSize = CGSize(width: 480, height: 480)
        let navigation = UINavigationController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        self.window = window
        window.makeKeyAndVisible()
        AppAppearancePreferences.applyTheme(to: window)
        guard let rawID = activity?.userInfo?["bookID"] as? Int64,
              let app = AppModule.shared else { return }
        Task { @MainActor in
            do {
                guard let book = try await app.books.get(Book.Id(rawValue: rawID)),
                      let publication = try await app.library.openBook(book, sender: navigation) else { return }
                app.reader.presentPublication(publication: publication, book: book, in: navigation)
            } catch {
                navigation.alert(UserError(error))
            }
        }
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? { activity }
}
#endif
