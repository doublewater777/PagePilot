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
import UserNotifications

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
        let orderedTabs: [MainAppTab] = PublicLibraryAvailabilityService.shared.isAvailable
            ? [.desk, .publicLibrary, .remote, .journal]
            : [.desk, .remote, .journal]
        guard orderedTabs.indices.contains(index) else { return }
        let target = orderedTabs[index]
        Task { @MainActor in
            app?.selectTab(target)
        }
    }

    func selectMainTab(_ tab: MainAppTab) {
        Task { @MainActor in
            app?.selectTab(tab)
        }
    }

    @objc private func selectHomeTab() { selectMainTab(.desk) }
    @objc private func selectRemoteTab() { selectMainTab(.remote) }
    @objc private func selectJournalTab() { selectMainTab(.journal) }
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
        // Before the end of this method, or the tap that launched the app is lost.
        UNUserNotificationCenter.current().delegate = self
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ResetOnboarding") {
            UserDefaults.standard.removeObject(forKey: hasSeenOnboardingKey)
            UserDefaults.standard.removeObject(forKey: "pagepilot.reader.pageTurnHintShown")
            UserDefaults.standard.removeObject(forKey: OnboardingSamplePublication.initialSeedDoneKey)
            OnboardingProgressStore().reset()
        }
        #endif
        AppAppearancePreferences.configureLocalization()
        WatchPageTurnSettings.migrateDefaultTargetIfNeeded()
        do {
            app = try AppModule()
            observeAppearancePreferences()
            observePublicLibraryAvailability()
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

        // Register WCSession delegate and activate before didFinishLaunching returns
        // so background Watch wake messages are never dropped on cold launch.
        WatchPageTurnService.shared.refreshWatchConnection()

        // Defer non-rendering startup services to the next main runloop turn so
        // SceneDelegate presents the Desk immediately without SDK/XPC stalls.
        DispatchQueue.main.async {
            PostHogAnalytics.configure()
            PostHogAnalytics.shared.capture("$app_open")
            WatchPageTurnService.shared.activate()
            self.observeSubscription()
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

        // The permission for it is asked on the desk after some reading, never at launch.
        if UserDefaults.standard.bool(forKey: hasSeenOnboardingKey) {
            Task { await ReadingReminderScheduler.shared.reschedule() }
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
        let showPublicLibrary = PublicLibraryAvailabilityService.shared.isAvailable

        let tabBarController: UITabBarController
        if #available(iOS 18.0, *) {
            tabBarController = makeModernTabBarController(
                deskViewController: deskViewController,
                includePublicLibrary: showPublicLibrary,
                publicLibraryProvider: { [weak app] in
                    app?.publicLibraryRootViewController ?? UIViewController()
                },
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
                publicLibraryViewController: showPublicLibrary ? app.publicLibraryRootViewController : nil,
                remoteViewController: app.remoteRootViewController,
                journalViewController: app.journalRootViewController
            )
        }

        configureTabBarAppearance(for: tabBarController)
        app.tabBarController = tabBarController
        return tabBarController
    }

    @available(iOS 18.0, *)
    private func makeModernTabs(
        deskViewController: UIViewController,
        includePublicLibrary: Bool,
        publicLibraryProvider: @escaping () -> UIViewController,
        remoteProvider: @escaping () -> UIViewController,
        journalProvider: @escaping () -> UIViewController
    ) -> [UITab] {
        func makeTab(
            titleKey: String,
            systemImage: String,
            tab: MainAppTab,
            provider: @escaping () -> UIViewController
        ) -> UITab {
            UITab(
                title: NSLocalizedString(titleKey, comment: "Tab bar item"),
                image: UIImage(systemName: systemImage),
                identifier: tab.rawValue,
                viewControllerProvider: { _ in provider() }
            )
        }

        var tabs: [UITab] = [
            makeTab(titleKey: "desk_tab", systemImage: "books.vertical", tab: .desk, provider: { deskViewController }),
        ]
        if includePublicLibrary {
            tabs.append(
                makeTab(titleKey: "public_library_tab", systemImage: "text.book.closed", tab: .publicLibrary, provider: publicLibraryProvider)
            )
        }
        tabs.append(contentsOf: [
            makeTab(titleKey: "remote_tab", systemImage: "book.pages", tab: .remote, provider: remoteProvider),
            makeTab(titleKey: "journal_tab", systemImage: "sparkles", tab: .journal, provider: journalProvider),
        ])
        return tabs
    }

    @available(iOS 18.0, *)
    private func makeModernTabBarController(
        deskViewController: UIViewController,
        includePublicLibrary: Bool,
        publicLibraryProvider: @escaping () -> UIViewController,
        remoteProvider: @escaping () -> UIViewController,
        journalProvider: @escaping () -> UIViewController
    ) -> UITabBarController {
        let tabs = makeModernTabs(
            deskViewController: deskViewController,
            includePublicLibrary: includePublicLibrary,
            publicLibraryProvider: publicLibraryProvider,
            remoteProvider: remoteProvider,
            journalProvider: journalProvider
        )
        let tabBarController = UITabBarController(tabs: tabs)
        tabBarController.delegate = self
        tabBarController.customizationIdentifier = "com.panyang.PagePilot.main.v4"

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
        if let app {
            if viewController === app.home.rootViewController {
                PostHogAnalytics.shared.screen(MainAppTab.desk.rawValue)
            } else if PublicLibraryAvailabilityService.shared.isAvailable,
                      viewController === app.publicLibraryRootViewController {
                PostHogAnalytics.shared.screen(MainAppTab.publicLibrary.rawValue)
            } else if viewController === app.remoteRootViewController {
                PostHogAnalytics.shared.screen(MainAppTab.remote.rawValue)
            } else if viewController === app.journalRootViewController {
                PostHogAnalytics.shared.screen(MainAppTab.journal.rawValue)
            }
        }
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) {
        PostHogAnalytics.shared.screen(tab.identifier)
    }

    private func makeLegacyTabBarController(
        deskViewController: UIViewController,
        publicLibraryViewController: UIViewController?,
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
        remoteViewController.tabBarItem = makeItem(title: "remote_tab", systemImage: "book.pages")
        journalViewController.tabBarItem = makeItem(title: "journal_tab", systemImage: "sparkles")

        var controllers: [UIViewController] = [deskViewController]
        if let publicLibraryViewController {
            publicLibraryViewController.tabBarItem = makeItem(title: "public_library_tab", systemImage: "text.book.closed")
            controllers.append(publicLibraryViewController)
        }
        controllers.append(contentsOf: [remoteViewController, journalViewController])

        let tabBarController = UITabBarController()
        tabBarController.viewControllers = controllers
        tabBarController.delegate = self
        return tabBarController
    }

    private func configureTabBarAppearance(for tabBarController: UITabBarController) {
        let tabBarAppearance = UITabBarAppearance()
        tabBarAppearance.configureWithDefaultBackground()
        tabBarController.tabBar.tintColor = AppColors.uiAccentBlue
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
            let titles: [(MainAppTab, String)] = [
                (.desk, NSLocalizedString("desk_tab", comment: "Tab bar item")),
                (.publicLibrary, NSLocalizedString("public_library_tab", comment: "Tab bar item")),
                (.remote, NSLocalizedString("remote_tab", comment: "Tab bar item")),
                (.journal, NSLocalizedString("journal_tab", comment: "Tab bar item")),
            ]
            let titleByID = Dictionary(uniqueKeysWithValues: titles.map { ($0.0.rawValue, $0.1) })
            let tabs = tabBarController.tabs
            let selection = tabBarController.selectedTab
            // The floating bar caches its labels. Reattach the same tabs to keep
            // each navigation stack and its selection when the app language changes.
            UIView.performWithoutAnimation {
                tabBarController.setTabs([], animated: false)
                for tab in tabs {
                    if let title = titleByID[tab.identifier] { tab.title = title }
                }
                tabBarController.setTabs(tabs, animated: false)
                if let selection {
                    // UIKit may keep the old selection without highlighting the reattached item.
                    if let other = tabs.first(where: { $0 !== selection }) {
                        tabBarController.selectedTab = other
                    }
                    tabBarController.selectedTab = selection
                }
            }
            return
        }

        app.home.rootViewController.tabBarItem.title = NSLocalizedString("desk_tab", comment: "Tab bar item")
        if PublicLibraryAvailabilityService.shared.isAvailable {
            app.publicLibraryRootViewController.tabBarItem.title = NSLocalizedString("public_library_tab", comment: "Tab bar item")
        }
        app.remoteRootViewController.tabBarItem.title = NSLocalizedString("remote_tab", comment: "Tab bar item")
        app.journalRootViewController.tabBarItem.title = NSLocalizedString("journal_tab", comment: "Tab bar item")
    }

    private func observePublicLibraryAvailability() {
        PublicLibraryAvailabilityService.shared.$isAvailable
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isAvailable in
                self?.syncPublicLibraryTab(isAvailable: isAvailable)
            }
            .store(in: &subscriptions)
    }

    @MainActor
    private func syncPublicLibraryTab(isAvailable: Bool) {
        guard let app, let tabBarController = app.tabBarController else { return }

        if #available(iOS 18.0, *) {
            let currentlyHasTab = tabBarController.tab(forIdentifier: MainAppTab.publicLibrary.rawValue) != nil
            guard currentlyHasTab != isAvailable else { return }

            let previousIdentifier = tabBarController.selectedTab?.identifier ?? MainAppTab.desk.rawValue
            // Reuse existing UITab instances so UIKit never sees two UITabs sharing one UIViewController.
            var updatedTabs = tabBarController.tabs
            if isAvailable {
                let publicTab = UITab(
                    title: NSLocalizedString("public_library_tab", comment: "Tab bar item"),
                    image: UIImage(systemName: "text.book.closed"),
                    identifier: MainAppTab.publicLibrary.rawValue,
                    viewControllerProvider: { [weak app] _ in
                        app?.publicLibraryRootViewController ?? UIViewController()
                    }
                )
                let insertIndex = min(1, updatedTabs.count)
                updatedTabs.insert(publicTab, at: insertIndex)
            } else {
                updatedTabs.removeAll { $0.identifier == MainAppTab.publicLibrary.rawValue }
            }
            tabBarController.setTabs(updatedTabs, animated: false)
            if let restored = tabBarController.tab(forIdentifier: previousIdentifier) {
                tabBarController.selectedTab = restored
            } else if let desk = tabBarController.tab(forIdentifier: MainAppTab.desk.rawValue) {
                tabBarController.selectedTab = desk
            }
            return
        }

        let currentVCs = tabBarController.viewControllers ?? []
        let currentlyHasTab = currentVCs.count >= 4
        guard currentlyHasTab != isAvailable else { return }

        let previousSelectedVC = tabBarController.selectedViewController
        var nextVCs: [UIViewController] = [app.home.rootViewController]
        if isAvailable {
            let publicVC = app.publicLibraryRootViewController
            publicVC.tabBarItem = UITabBarItem(
                title: NSLocalizedString("public_library_tab", comment: "Tab bar item"),
                image: UIImage(systemName: "text.book.closed"),
                tag: 0
            )
            nextVCs.append(publicVC)
        }
        nextVCs.append(contentsOf: [app.remoteRootViewController, app.journalRootViewController])
        tabBarController.setViewControllers(nextVCs, animated: false)
        if let previousSelectedVC, let idx = nextVCs.firstIndex(where: { $0 === previousSelectedVC }) {
            tabBarController.selectedIndex = idx
        } else {
            tabBarController.selectedIndex = 0
        }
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

    /// The reminder before a trial ends follows the subscription.
    private func observeSubscription() {
        ProPurchaseManager.shared.$subscriptionStatus
            .removeDuplicates()
            .sink { status in
                Task { await ReadingReminderScheduler.shared.refreshTrialReminder(status) }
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

        app.selectTab(.desk)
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

        app.selectTab(.desk)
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

    func launchController(
        in window: UIWindow,
        main: UIViewController,
        initialURL: AbsoluteURL?
    ) -> UIViewController {
        guard app != nil, !UserDefaults.standard.bool(forKey: hasSeenOnboardingKey) else {
            return main
        }

        // Install the tour before the first visible frame. Keep the tabs offscreen until exit.
        let platform: OnboardingFlow.Platform = PagePilotReaderHost.isSupported
            ? .iPad
            : .iPhone
        let progressStore = OnboardingProgressStore()
        let flow = progressStore.load(platform: platform)

        let onboardingView = OnboardingView(
            flow: flow,
            importPublication: { [weak self, weak window] url in
                guard let self,
                      let presentingViewController = window?.rootViewController,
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
            onFlowChange: { flow in
                progressStore.save(flow)
            },
            onOpenPublication: { [weak self, weak window] rawBookID, _ in
                guard let self, let window else { return }
                window.rootViewController = main
                Task {
                    guard let book = try? await self.app.books.get(Book.Id(rawValue: rawBookID)) else { return }
                    await self.openBookAfterOnboarding(book, from: main)
                }
            },
            onFinish: { [weak self, weak window] in
                guard let self, let window else { return }
                UserDefaults.standard.set(true, forKey: self.hasSeenOnboardingKey)
                // From the last painting into the desk. Only the dissolve animates, not the tabs' first layout.
                UIView.transition(with: window, duration: 0.45, options: .transitionCrossDissolve) {
                    UIView.performWithoutAnimation { window.rootViewController = main }
                }
            },
            initialURL: initialURL?.url
        )
        return PaintedHostingController(rootView: onboardingView)
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Whoever is here already needs no reminder to read.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier == TrialEndingReminderPolicy.identifier ? [.banner, .list, .sound] : []
    }

    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        let kind = request.identifier == TrialEndingReminderPolicy.identifier ? "trial" : request.content.userInfo["kind"] as? String
        Analytics.shared.log(.notificationOpened(kind: kind ?? "unknown"))
        if kind == "trial" {
            AppIntentNavigationCoordinator.shared.request(.openProStatus)
        } else if kind == ReadingReminder.Kind.recap.rawValue {
            AppIntentNavigationCoordinator.shared.request(.openJournal)
        } else if let id = request.content.userInfo["book"] as? Int64 {
            AppIntentNavigationCoordinator.shared.request(.openBook(bookId: Book.Id(rawValue: id)))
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
        // Lets the paintings reach the top edge of the window.
        windowScene.titlebar?.titleVisibility = .hidden
        #endif
        let rawInitialURL = connectionOptions.urlContexts.first?.url
        let appDeepLink = rawInitialURL.flatMap(WebArticleToEPUBConverter.parseAppDeepLink)
        let initialURL = appDeepLink == nil ? rawInitialURL?.anyURL.absoluteURL : nil
        let hasSeenOnboarding = UserDefaults.standard.bool(forKey: appDelegate.hasSeenOnboardingKey)
        let rootViewController = appDelegate.makeRootViewController()
        let window = UIWindow(windowScene: windowScene)
        window.tintColor = AppColors.uiAccentBlue
        self.window = window
        window.rootViewController = appDelegate.launchController(
            in: window, main: rootViewController, initialURL: initialURL
        )
        AppAppearancePreferences.applyTheme(to: window)
        window.makeKeyAndVisible()

        let args = ProcessInfo.processInfo.arguments
        let wantsSettings = args.contains("-SelectMeTab") || args.contains("-SelectSettingsTab")
        let wantsRemote = args.contains("-SelectRemoteTab")
        let wantsJournal = args.contains("-SelectJournalTab")
        let wantsLibrary = args.contains("-SelectLibraryTab")
        let wantsPublicLibrary = args.contains("-SelectPublicLibraryTab")

        if wantsJournal {
            appDelegate.selectMainTab(.journal)
        } else if wantsPublicLibrary {
            appDelegate.selectMainTab(.publicLibrary)
        } else if wantsRemote {
            appDelegate.selectMainTab(.remote)
        } else if wantsLibrary {
            appDelegate.selectMainTab(.desk)
        }

        if wantsSettings {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                Task { @MainActor in
                    self?.appDelegate.app?.presentSettings(from: rootViewController)
                }
            }
        }

        let hasPendingIntent = AppIntentNavigationCoordinator.shared.hasPendingDestination
            || AppIntentNavigationCoordinator.shared.hasClaimedExplicitNavigation
        if let appDeepLink {
            AppIntentNavigationCoordinator.shared.cancelAutoResume()
            handleAppDeepLink(appDeepLink, from: rootViewController, delayIfModal: true)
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
            hasIncomingURL: initialURL != nil || appDeepLink != nil || connectionOptions.notificationResponse != nil,
            hasDebugTabOverride: wantsSettings || wantsJournal || wantsLibrary || wantsRemote || wantsPublicLibrary,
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

    func sceneDidBecomeActive(_ scene: UIScene) {
        ReadingReminderScheduler.shared.removeDelivered()
    }

    /// Nobody knows how long the app stays away, so the coming evenings are planned now.
    func sceneDidEnterBackground(_ scene: UIScene) {
        guard UserDefaults.standard.bool(forKey: appDelegate.hasSeenOnboardingKey) else { return }
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func finish() {
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: "ReadingReminders", expirationHandler: finish)
        Task {
            // The reader writes down the last minutes first.
            try? await Task.sleep(for: .milliseconds(500))
            await ReadingReminderScheduler.shared.reschedule()
            await ReadingReminderScheduler.shared.refreshTrialReminder(ProPurchaseManager.shared.subscriptionStatus)
            finish()
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let rawURL = URLContexts.first?.url else {
            return
        }
        #if DEBUG
        if VolumeKeyService.shared.handleDebugDeepLink(rawURL) {
            return
        }
        #endif
        AppIntentNavigationCoordinator.shared.cancelAutoResume()

        if let appDeepLink = WebArticleToEPUBConverter.parseAppDeepLink(rawURL) {
            handleAppDeepLink(appDeepLink, from: window?.rootViewController, delayIfModal: false)
            return
        }

        // Several files from the share sheet: all of them come to the desk.
        if URLContexts.count > 1, UserDefaults.standard.bool(forKey: appDelegate.hasSeenOnboardingKey) {
            appDelegate.app?.selectTab(.desk)
            appDelegate.app?.importFiles(URLContexts.map(\.url))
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

    private func handleAppDeepLink(
        _ deepLink: WebArticleToEPUBConverter.AppDeepLink,
        from presenter: UIViewController?,
        delayIfModal: Bool
    ) {
        switch deepLink {
        case .importWeb(let webURL):
            let openImport: () -> Void = { [weak self] in
                self?.appDelegate.app?.homeDidRequestWebArticleImport(
                    initialURL: webURL.absoluteString,
                    autoStart: true
                )
            }
            if delayIfModal {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: openImport)
            } else {
                openImport()
            }
        case .tab(let tab):
            let resolved: MainAppTab = (tab == .publicLibrary && !PublicLibraryAvailabilityService.shared.isAvailable)
                ? .desk
                : tab
            appDelegate.selectMainTab(resolved)
        case .settings:
            let openSettings: () -> Void = { [weak self] in
                Task { @MainActor in
                    self?.appDelegate.app?.presentSettings(from: presenter)
                }
            }
            if delayIfModal {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: openSettings)
            } else {
                openSettings()
            }
        case .unhandledAppScheme:
            appDelegate.selectMainTab(.desk)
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
        window.tintColor = AppColors.uiAccentBlue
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
