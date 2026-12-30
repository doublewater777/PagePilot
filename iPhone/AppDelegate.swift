//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Combine
import QuartzCore
import ReadiumShared
import SwiftUI
import UIKit
import UserNotifications

@main
class AppDelegate: UIResponder, UIApplicationDelegate, UITabBarControllerDelegate {
    private struct TabSpec {
        let tab: MainAppTab
        let titleKey: String
        let systemImage: String

        var title: String { NSLocalizedString(titleKey, comment: "Tab bar item") }
    }

    private static let allTabSpecs: [TabSpec] = [
        TabSpec(tab: .desk, titleKey: "desk_tab", systemImage: "books.vertical"),
        TabSpec(tab: .publicLibrary, titleKey: "public_library_tab", systemImage: "text.book.closed"),
        TabSpec(tab: .remote, titleKey: "remote_tab", systemImage: "book.pages"),
        TabSpec(tab: .journal, titleKey: "journal_tab", systemImage: "sparkles"),
    ]

    @MainActor
    private func activeTabSpecs(includePublicLibrary: Bool? = nil) -> [TabSpec] {
        let showPublic = includePublicLibrary ?? PublicLibraryAvailabilityService.shared.isAvailable
        return Self.allTabSpecs.filter { showPublic || $0.tab != .publicLibrary }
    }

    // MARK: - Global keyboard shortcuts

    override var keyCommands: [UIKeyCommand]? {
        var specs: [(String, String, Selector, String)] = [
            ("sc_go_home", "Keyboard shortcut: go to Desk tab", #selector(selectHomeTab), "1"),
            ("remote_tab", "Keyboard shortcut: go to Remote tab", #selector(selectRemoteTab), "2"),
            ("sc_go_journal", "Keyboard shortcut: go to Journal tab", #selector(selectJournalTab), "3"),
            ("sc_open_settings", "Keyboard shortcut: open Settings", #selector(openSettingsDrawer), ","),
        ]
        #if targetEnvironment(macCatalyst)
        specs.append(("sc_import_book", "Keyboard shortcut: import a book", #selector(importBooksFromShortcut), "o"))
        #endif
        let commands = specs.map { key, comment, action, input in
            UIKeyCommand(title: NSLocalizedString(key, comment: comment), action: action, input: input, modifierFlags: .command)
        }
        #if targetEnvironment(macCatalyst)
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        #endif
        return commands
    }

    func selectMainTab(_ index: Int) {
        let ordered = activeTabSpecs().map(\.tab)
        guard ordered.indices.contains(index) else { return }
        selectMainTab(ordered[index])
    }

    func selectMainTab(_ tab: MainAppTab) {
        Task { @MainActor in app?.selectTab(tab) }
    }

    @objc private func selectHomeTab() { selectMainTab(.desk) }
    @objc private func selectRemoteTab() { selectMainTab(.remote) }
    @objc private func selectJournalTab() { selectMainTab(.journal) }
    @objc private func openSettingsDrawer() { Task { @MainActor in app?.presentSettings() } }
    @objc private func importBooksFromShortcut() { app?.homeDidRequestImportLocalFiles() }

    let hasSeenOnboardingKey = "hasSeenOnboarding"
    private(set) var app: AppModule!
    private var launchError: Error?
    private var subscriptions = Set<AnyCancellable>()

    fileprivate var hasSeenOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: hasSeenOnboardingKey) }
        set { UserDefaults.standard.set(newValue, forKey: hasSeenOnboardingKey) }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        StartupProfiler.shared.record("AppDelegate didFinishLaunching Start")
        UNUserNotificationCenter.current().delegate = self
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ResetOnboarding") {
            for key in [hasSeenOnboardingKey, "pagepilot.reader.pageTurnHintShown", OnboardingSamplePublication.initialSeedDoneKey, PostReadingTrialOfferPolicy.defaultsKey] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            DayZeroOnboardingPaywallPolicy.reset()
            OnboardingProgressStore().reset()
        }
        #endif
        AppAppearancePreferences.configureLocalization()
        WatchPageTurnSettings.migrateDefaultTargetIfNeeded()
        RemoteControlWhatsNewPolicy.bootstrapIfNeeded()
        do {
            app = try AppModule()
            observeAppearancePreferences()
            observePublicLibraryAvailability()
            ReviewPromptManager.shared.recordAppLaunch()
        } catch {
            launchError = error
            print("Failed to initialize AppModule: \(error)")
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in self?.configureAudioSession() }
        // Activate WCSession before return so background Watch wake messages are never dropped.
        WatchPageTurnService.shared.refreshWatchConnection()

        DispatchQueue.main.async {
            PostHogAnalytics.configure()
            PostHogAnalytics.shared.capture("$app_open")
            WatchPageTurnService.shared.activate()
            self.observeSubscription()
        }
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            PagePilotShortcuts.updateAppShortcutParameters()
        }
        Task { @MainActor in await ReadingLiveActivityCoordinator.shared.reconcileOnLaunch() }
        if hasSeenOnboarding {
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

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
    }

    private func rootViewController(for tab: MainAppTab) -> UIViewController {
        switch tab {
        case .desk: return app.home.rootViewController
        case .publicLibrary: return app.publicLibraryRootViewController
        case .remote: return app.remoteRootViewController
        case .journal: return app.journalRootViewController
        }
    }

    func makeRootViewController() -> UIViewController {
        guard app != nil else { return makeLaunchFailureViewController() }
        let showPublicLibrary = PublicLibraryAvailabilityService.shared.isAvailable
        let tabBarController: UITabBarController
        if #available(iOS 18.0, *) {
            let tabs = activeTabSpecs(includePublicLibrary: showPublicLibrary).map(makeModernTab)
            let controller = UITabBarController(tabs: tabs)
            controller.delegate = self
            controller.customizationIdentifier = "com.panyang.PagePilot.main.v4"
            if PagePilotReaderHost.isSupported {
                controller.mode = .tabSidebar
                controller.sidebar.preferredLayout = .tile
            }
            tabBarController = controller
        } else {
            let controllers = activeTabSpecs(includePublicLibrary: showPublicLibrary).map { spec -> UIViewController in
                let vc = rootViewController(for: spec.tab)
                vc.tabBarItem = UITabBarItem(title: spec.title, image: UIImage(systemName: spec.systemImage), tag: 0)
                return vc
            }
            let controller = UITabBarController()
            controller.viewControllers = controllers
            controller.delegate = self
            tabBarController = controller
        }
        configureTabBarAppearance(for: tabBarController)
        app.tabBarController = tabBarController
        return tabBarController
    }

    @available(iOS 18.0, *)
    private func makeModernTab(for spec: TabSpec) -> UITab {
        UITab(
            title: spec.title,
            image: UIImage(systemName: spec.systemImage),
            identifier: spec.tab.rawValue,
            viewControllerProvider: { [weak self] _ in
                guard let self, self.app != nil else { return UIViewController() }
                return self.rootViewController(for: spec.tab)
            }
        )
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool { true }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, displayedViewControllersFor tab: UITab, proposedViewControllers: [UIViewController]) -> [UIViewController] {
        proposedViewControllers
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        guard app != nil else { return }
        if let spec = activeTabSpecs().first(where: { rootViewController(for: $0.tab) === viewController }) {
            PostHogAnalytics.shared.screen(spec.tab.rawValue)
        }
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) {
        PostHogAnalytics.shared.screen(tab.identifier)
    }

    private func configureTabBarAppearance(for tabBarController: UITabBarController) {
        let tabBarAppearance = UITabBarAppearance()
        if #available(iOS 26.0, *) {
            tabBarAppearance.configureWithDefaultBackground()
            tabBarController.tabBar.standardAppearance = tabBarAppearance
            tabBarController.tabBar.scrollEdgeAppearance = nil
        } else {
            tabBarAppearance.configureWithTransparentBackground()
            tabBarAppearance.backgroundColor = .clear
            tabBarAppearance.shadowColor = .clear
            tabBarController.tabBar.standardAppearance = tabBarAppearance
            tabBarController.tabBar.scrollEdgeAppearance = tabBarAppearance
        }
        tabBarController.tabBar.tintColor = AppColors.uiAccentBlue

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
        return UIHostingController(rootView: VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(.red)
            Text("PagePilot").font(.title2.bold())
            Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(24))
    }

    func updateTabBarLocalization() {
        guard app != nil, let tabBarController = app.tabBarController else { return }
        if #available(iOS 18.0, *) {
            let titleByID = Dictionary(uniqueKeysWithValues: Self.allTabSpecs.map { ($0.tab.rawValue, $0.title) })
            let tabs = tabBarController.tabs
            let selection = tabBarController.selectedTab
            // Reattach the same tabs to flush cached floating-bar labels without losing nav stacks.
            UIView.performWithoutAnimation {
                tabBarController.setTabs([], animated: false)
                tabs.forEach { if let title = titleByID[$0.identifier] { $0.title = title } }
                tabBarController.setTabs(tabs, animated: false)
                if let selection {
                    if let other = tabs.first(where: { $0 !== selection }) { tabBarController.selectedTab = other }
                    tabBarController.selectedTab = selection
                }
            }
            return
        }
        for spec in activeTabSpecs() {
            rootViewController(for: spec.tab).tabBarItem.title = spec.title
        }
    }

    private func observePublicLibraryAvailability() {
        PublicLibraryAvailabilityService.shared.$isAvailable
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.syncPublicLibraryTab(isAvailable: $0) }
            .store(in: &subscriptions)
    }

    @MainActor
    private func syncPublicLibraryTab(isAvailable: Bool) {
        guard app != nil, let tabBarController = app.tabBarController else { return }
        if #available(iOS 18.0, *) {
            guard (tabBarController.tab(forIdentifier: MainAppTab.publicLibrary.rawValue) != nil) != isAvailable else { return }
            let previousID = tabBarController.selectedTab?.identifier ?? MainAppTab.desk.rawValue
            var updatedTabs = tabBarController.tabs
            if isAvailable, let publicSpec = Self.allTabSpecs.first(where: { $0.tab == .publicLibrary }) {
                updatedTabs.insert(makeModernTab(for: publicSpec), at: min(1, updatedTabs.count))
            } else {
                updatedTabs.removeAll { $0.identifier == MainAppTab.publicLibrary.rawValue }
            }
            tabBarController.setTabs(updatedTabs, animated: false)
            tabBarController.selectedTab = tabBarController.tab(forIdentifier: previousID)
                ?? tabBarController.tab(forIdentifier: MainAppTab.desk.rawValue)
            return
        }

        let currentVCs = tabBarController.viewControllers ?? []
        guard (currentVCs.count >= 4) != isAvailable else { return }
        let previousSelectedVC = tabBarController.selectedViewController
        let nextVCs = activeTabSpecs(includePublicLibrary: isAvailable).map { spec -> UIViewController in
            let vc = rootViewController(for: spec.tab)
            if spec.tab == .publicLibrary {
                vc.tabBarItem = UITabBarItem(title: spec.title, image: UIImage(systemName: spec.systemImage), tag: 0)
            }
            return vc
        }
        tabBarController.setViewControllers(nextVCs, animated: false)
        tabBarController.selectedIndex = previousSelectedVC.flatMap { prev in nextVCs.firstIndex(where: { $0 === prev }) } ?? 0
    }

    private func observeAppearancePreferences() {
        NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTabBarLocalization() }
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

    private func observeSubscription() {
        ProPurchaseManager.shared.$subscriptionStatus
            .removeDuplicates()
            .sink { status in Task { await ReadingReminderScheduler.shared.refreshTrialReminder(status) } }
            .store(in: &subscriptions)
    }

    @MainActor
    func openBookAfterOnboarding(_ book: Book, from rootViewController: UIViewController) async {
        await openBookOnDesk(book, markOnboardingSeen: true)
    }

    @MainActor
    private func openBookOnDesk(_ book: Book, markOnboardingSeen: Bool = false) async {
        guard let app else { return }
        app.selectTab(.desk)
        let nav = app.home.rootViewController
        nav.popToRootViewController(animated: false)
        do {
            guard let publication = try await app.library.openBook(book, sender: nav) else { return }
            if markOnboardingSeen { hasSeenOnboarding = true }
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
        guard let vc = activeRootViewController else { return false }
        if !hasSeenOnboarding {
            NotificationCenter.default.post(name: .onboardingImportURLRequested, object: url)
            return true
        }
        importPublication(from: url, sender: vc)
        return true
    }

    func importPublication(from url: URL, sender vc: UIViewController, source: String = "open_in") {
        guard app != nil else { return }
        Task {
            do {
                let book = try await app.library.service.importExternalURL(url, sender: vc, progress: { _ in })
                PostHogAnalytics.shared.capture("book_imported", properties: ["count": 1, "source": source])
                await openBookOnDesk(book)
            } catch LibraryError.bookLimitReached {
                await MainActor.run {
                    let controller = UIHostingController(rootView: PaywallView(context: .bookLimit, analyticsSource: "library_book_limit"))
                    controller.modalPresentationStyle = .formSheet
                    vc.present(controller, animated: true)
                }
            } catch {
                await MainActor.run { presentErrorIfPossible(error, from: vc) }
            }
        }
    }

    func importShareInboxFiles(_ files: [URL], sender vc: UIViewController) async {
        guard app != nil, !files.isEmpty else { return }
        if files.count == 1, let singleFile = files.first {
            defer { ShareInboxStore.shared.removeStagedFile(at: singleFile) }
            do {
                let book = try await app.library.service.importExternalURL(singleFile, sender: vc, progress: { _ in })
                PostHogAnalytics.shared.capture("book_imported", properties: ["count": 1, "source": "share_extension"])
                await openBookOnDesk(book)
            } catch LibraryError.bookLimitReached {
                await MainActor.run {
                    let controller = UIHostingController(rootView: PaywallView(context: .bookLimit, analyticsSource: "library_book_limit"))
                    controller.modalPresentationStyle = .formSheet
                    vc.present(controller, animated: true)
                }
            } catch {
                await MainActor.run { presentErrorIfPossible(error, from: vc) }
            }
            return
        }

        await MainActor.run {
            app.selectTab(.desk)
            NotificationCenter.default.post(name: .deskImportDidChange, object: true)
        }
        defer {
            files.forEach { ShareInboxStore.shared.removeStagedFile(at: $0) }
            Task { @MainActor in NotificationCenter.default.post(name: .deskImportDidChange, object: false) }
        }
        do {
            try await app.library.service.importPublications(from: files, sender: app.home.rootViewController)
            PostHogAnalytics.shared.capture("book_imported", properties: ["count": files.count, "source": "share_extension"])
        } catch LibraryError.bookLimitReached {
            await MainActor.run {
                let controller = UIHostingController(rootView: PaywallView(context: .bookLimit, analyticsSource: "library_book_limit"))
                controller.modalPresentationStyle = .formSheet
                app.home.rootViewController.present(controller, animated: true)
            }
        } catch {
            await MainActor.run { presentErrorIfPossible(error, from: app.home.rootViewController) }
        }
    }

    private var activeRootViewController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }

    func launchController(in window: UIWindow, main: UIViewController, initialURL: URL?) -> UIViewController {
        guard app != nil, !hasSeenOnboarding else { return main }
        let platform: OnboardingFlow.Platform = PagePilotReaderHost.isSupported ? .iPad : .iPhone
        let progressStore = OnboardingProgressStore()
        let onboardingView = OnboardingView(
            flow: progressStore.load(platform: platform),
            importPublication: { [weak self, weak window] url in
                guard let self, let presenter = window?.rootViewController else {
                    throw LibraryError.importFailed(URLError(.badURL))
                }
                defer { ShareInboxStore.shared.removeStagedFile(at: url) }
                let book = try await self.app.library.service.importExternalURL(url, sender: presenter)
                guard let bookID = book.id?.rawValue else { throw LibraryError.importFailed(URLError(.cannotCreateFile)) }
                return OnboardingPublicationPresentation(bookID: bookID, title: book.title, coverURL: book.cover?.url)
            },
            loadPublication: { [weak self] rawBookID in
                guard let self, let book = try? await self.app.books.get(Book.Id(rawValue: rawBookID)) else { return nil }
                return OnboardingPublicationPresentation(bookID: rawBookID, title: book.title, coverURL: book.cover?.url)
            },
            onFlowChange: { progressStore.save($0) },
            onOpenPublication: { [weak self, weak window] rawBookID, _ in
                guard let self, let window else { return }
                DayZeroOnboardingPaywallPolicy.markEligibleOnOnboardingComplete()
                window.rootViewController = main
                Task {
                    guard let book = try? await self.app.books.get(Book.Id(rawValue: rawBookID)) else { return }
                    await self.openBookAfterOnboarding(book, from: main)
                }
            },
            onFinish: { [weak self, weak window] in
                guard let self, let window else { return }
                self.hasSeenOnboarding = true
                DayZeroOnboardingPaywallPolicy.markEligibleOnOnboardingComplete()
                UIView.transition(with: window, duration: 0.45, options: .transitionCrossDissolve) {
                    UIView.performWithoutAnimation { window.rootViewController = main }
                }
            },
            initialURL: initialURL
        )
        return PaintedHostingController(rootView: onboardingView)
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier == TrialEndingReminderPolicy.identifier ? [.banner, .list, .sound] : []
    }

    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        let userInfoKind = request.content.userInfo["kind"] as? String
        let kind = userInfoKind ?? (request.identifier == TrialEndingReminderPolicy.identifier ? "trial" : nil)
        Analytics.shared.log(.notificationOpened(kind: kind ?? "unknown"))
        if kind == TrialEndingReminderPolicy.cancelledOfferKind {
            AppIntentNavigationCoordinator.shared.request(.openTrialCancelOffer)
        } else if kind == "trial" {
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
    private var isDrainingShareInbox = false
    private var appDelegate: AppDelegate { UIApplication.shared.delegate as! AppDelegate }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        StartupProfiler.shared.record("SceneDelegate willConnectTo Start")
        guard let windowScene = scene as? UIWindowScene else { return }

        #if targetEnvironment(macCatalyst)
        if let existing = UIApplication.shared.connectedScenes.first(where: {
            $0 !== scene && ($0.delegate as? SceneDelegate)?.window != nil
        }) {
            UIApplication.shared.requestSceneSessionActivation(existing.session, userActivity: nil, options: nil)
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
            return
        }
        windowScene.sizeRestrictions?.minimumSize = CGSize(width: 600, height: 480)
        windowScene.titlebar?.titleVisibility = .hidden
        #endif

        let incomingURLs = connectionOptions.urlContexts.map(\.url)
        let rawInitialURL = incomingURLs.first
        let appDeepLink = rawInitialURL.flatMap(WebArticleToEPUBConverter.parseAppDeepLink)
        let externalFileURLs = appDeepLink == nil ? incomingURLs : []
        let hasSeenOnboarding = appDelegate.hasSeenOnboarding
        let onboardingInitialURL: URL? = {
            if let fileURL = externalFileURLs.first { return fileURL }
            if !hasSeenOnboarding, case .importInbox(let batchID) = appDeepLink {
                return ShareInboxStore.shared.pendingFiles(batchID: batchID).first
            }
            return nil
        }()
        let initialURL = externalFileURLs.first
        let rootViewController = appDelegate.makeRootViewController()

        let window = UIWindow(windowScene: windowScene)
        window.tintColor = AppColors.uiAccentBlue
        self.window = window
        window.rootViewController = appDelegate.launchController(in: window, main: rootViewController, initialURL: onboardingInitialURL)
        AppAppearancePreferences.applyTheme(to: window)
        window.makeKeyAndVisible()

        let args = ProcessInfo.processInfo.arguments
        let wantsSettings = args.contains("-SelectMeTab") || args.contains("-SelectSettingsTab")
        let debugTabOverrides: [(String, MainAppTab)] = [
            ("-SelectJournalTab", .journal), ("-SelectPublicLibraryTab", .publicLibrary),
            ("-SelectRemoteTab", .remote), ("-SelectLibraryTab", .desk),
        ]
        let debugTab = debugTabOverrides.first { args.contains($0.0) }?.1
        if let debugTab { appDelegate.selectMainTab(debugTab) }
        if wantsSettings {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                Task { @MainActor in self?.appDelegate.app?.presentSettings(from: rootViewController) }
            }
        }

        let coordinator = AppIntentNavigationCoordinator.shared
        let hasPendingIntent = coordinator.hasPendingDestination || coordinator.hasClaimedExplicitNavigation
        let hasPendingInbox = hasSeenOnboarding && !ShareInboxStore.shared.pendingFiles().isEmpty
        if let appDeepLink {
            coordinator.cancelAutoResume()
            if !(onboardingInitialURL != nil && !hasSeenOnboarding) {
                handleAppDeepLink(appDeepLink, from: rootViewController, delayIfModal: true)
            }
        } else if hasSeenOnboarding, externalFileURLs.count > 1 {
            coordinator.cancelAutoResume()
            appDelegate.app?.selectTab(.desk)
            appDelegate.app?.importFiles(externalFileURLs)
        } else if hasSeenOnboarding, let url = initialURL {
            coordinator.cancelAutoResume()
            appDelegate.importPublication(from: url, sender: rootViewController)
        } else if hasPendingInbox {
            coordinator.cancelAutoResume()
            drainShareInbox(batchID: nil, from: rootViewController)
        } else if hasSeenOnboarding, coordinator.hasPendingDestination {
            DispatchQueue.main.async { coordinator.consumePendingIfReady() }
        } else if LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
            hasSeenOnboarding: hasSeenOnboarding,
            launchDirectlyEnabled: ReadingPreferences.launchDirectlyToReader,
            hasIncomingURL: initialURL != nil || appDeepLink != nil || hasPendingInbox || connectionOptions.notificationResponse != nil,
            hasDebugTabOverride: wantsSettings || debugTab != nil,
            alreadyConsumedThisLaunch: Self.hasConsumedLaunchToReader,
            hasPendingIntent: hasPendingIntent
        ) {
            Self.hasConsumedLaunchToReader = true
            coordinator.scheduleAutoResumeIfUnclaimed(delaySeconds: 0.18) { [weak self] shouldStillOpen in
                await self?.appDelegate.app?.autoOpenLastReadBookIfAvailable(shouldStillOpen: shouldStillOpen)
            }
        }
        StartupProfiler.shared.record("SceneDelegate willConnectTo End")
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        InactivitySpecialOfferPolicy.recordAppActive()
        ReadingReminderScheduler.shared.removeDelivered()
        if appDelegate.hasSeenOnboarding {
            drainShareInbox(batchID: nil, from: window?.rootViewController)
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        guard appDelegate.hasSeenOnboarding else { return }
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func finish() {
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: "ReadingReminders", expirationHandler: finish)
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            await ReadingReminderScheduler.shared.reschedule()
            await ReadingReminderScheduler.shared.refreshTrialReminder(ProPurchaseManager.shared.subscriptionStatus)
            finish()
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let rawURL = URLContexts.first?.url else { return }
        #if DEBUG
        if VolumeKeyService.shared.handleDebugDeepLink(rawURL) { return }
        #endif
        AppIntentNavigationCoordinator.shared.cancelAutoResume()

        if let appDeepLink = WebArticleToEPUBConverter.parseAppDeepLink(rawURL) {
            handleAppDeepLink(appDeepLink, from: window?.rootViewController, delayIfModal: false)
            return
        }
        if URLContexts.count > 1, appDelegate.hasSeenOnboarding {
            appDelegate.app?.selectTab(.desk)
            appDelegate.app?.importFiles(URLContexts.map(\.url))
            return
        }
        guard let rootViewController = window?.rootViewController else { return }
        if appDelegate.hasSeenOnboarding {
            appDelegate.importPublication(from: rawURL, sender: rootViewController)
        } else {
            NotificationCenter.default.post(name: .onboardingImportURLRequested, object: rawURL)
        }
    }

    private func handleAppDeepLink(_ deepLink: WebArticleToEPUBConverter.AppDeepLink, from presenter: UIViewController?, delayIfModal: Bool) {
        func runModal(_ block: @escaping () -> Void) {
            if delayIfModal { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: block) } else { block() }
        }
        switch deepLink {
        case .importWeb(let webURL):
            runModal { [weak self] in
                self?.appDelegate.app?.homeDidRequestWebArticleImport(initialURL: webURL.absoluteString, autoStart: true)
            }
        case .importInbox(let batchID):
            drainShareInbox(batchID: batchID, from: presenter ?? window?.rootViewController)
        case .tab(let tab):
            let resolved: MainAppTab = (tab == .publicLibrary && !PublicLibraryAvailabilityService.shared.isAvailable) ? .desk : tab
            appDelegate.selectMainTab(resolved)
        case .continueReading:
            appDelegate.selectMainTab(.desk)
            runModal { [weak self] in
                Task { @MainActor in
                    await self?.appDelegate.app?.openContinueReadingFromWidget()
                }
            }
        case .settings:
            runModal { [weak self] in
                Task { @MainActor in self?.appDelegate.app?.presentSettings(from: presenter) }
            }
        case .unhandledAppScheme:
            appDelegate.selectMainTab(.desk)
        }
    }

    private func drainShareInbox(batchID: String?, from presenter: UIViewController?) {
        guard !isDrainingShareInbox, appDelegate.app != nil else { return }
        let files = ShareInboxStore.shared.pendingFiles(batchID: batchID)
        guard !files.isEmpty else {
            ShareInboxStore.shared.cleanupStaleBatches()
            return
        }
        if !appDelegate.hasSeenOnboarding {
            if let first = files.first {
                NotificationCenter.default.post(name: .onboardingImportURLRequested, object: first)
            }
            return
        }
        guard let presenter else { return }
        isDrainingShareInbox = true
        AppIntentNavigationCoordinator.shared.cancelAutoResume()
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isDrainingShareInbox = false
                ShareInboxStore.shared.cleanupStaleBatches()
            }
            await self.appDelegate.importShareInboxFiles(files, sender: presenter)
        }
    }
}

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
        startTime = CACurrentMediaTime()
        events.append(Event(name: "App Launch Start", timestamp: startTime, relativeTimeMs: 0.0))
    }

    func record(_ eventName: String) {
        let now = CACurrentMediaTime()
        let elapsed = (now - startTime) * 1000.0
        queue.async {
            self.events.append(Event(name: eventName, timestamp: now, relativeTimeMs: elapsed))
            self.saveToFile()
        }
    }

    func printSummary() {
        queue.async {
            print("=== StartupProfiler Summary ===")
            self.events.forEach { print(String(format: "[%.3f ms] %@", $0.relativeTimeMs, $0.name)) }
            print("===============================")
        }
    }

    private func saveToFile() {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            try encoder.encode(events).write(to: dir.appendingPathComponent("startup_performance.json"), options: .atomic)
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
           let reader = navigation.topViewController,
           let target = AppModule.shared?.pendingNavigationTarget, target.bookId == bookID {
            (reader as? ReaderLocationRouting)?.navigateToReadingLocation(target.locator)
            AppModule.shared?.pendingNavigationTarget = nil
        }
        UIApplication.shared.requestSceneSessionActivation(existing, userActivity: activity, options: nil) { error in
            presenter.alert(UserError(error))
        }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        activity = connectionOptions.userActivities.first(where: { $0.activityType == Self.activityType }) ?? session.stateRestorationActivity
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
        guard let rawID = activity?.userInfo?["bookID"] as? Int64, let app = AppModule.shared else { return }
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
