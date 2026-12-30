//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit
import WatchConnectivity

private extension UIImage {
    /// Paper that fades out at its lower end so the page ends softly beneath the navigation bar.
    static func paperEdge(_ paper: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 1, height: 120)).image { context in
            let colors = [paper.cgColor, paper.cgColor, paper.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.86, 1]) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 120), options: [])
        }
    }
}

enum WatchGuidePresentationPolicy {
    static func shouldShow(
        isPhone: Bool,
        onboardingStep: OnboardingFlow.Step,
        availability: WatchAvailability,
        installReminderDismissed: Bool,
        hasCompletedWatchTurn: Bool = false
    ) -> Bool {
        guard isPhone, !hasCompletedWatchTurn else { return false }
        if onboardingStep == .reader {
            switch availability {
            case .unsupported, .checking, .connectionFailed, .unpaired: return false
            case .appNotInstalled, .unreachable, .ready: return true
            }
        }
        return availability == .appNotInstalled && !installReminderDismissed
    }
}

struct WatchInstallReminderStore {
    private let defaults: UserDefaults
    private let key = "watchInstallReminder.dismissed.v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var isDismissed: Bool { defaults.bool(forKey: key) }
    func dismiss() { defaults.set(true, forKey: key) }
    func reset() { defaults.removeObject(forKey: key) }
}

/// Base class for the reader view controller of a `VisualNavigator`.
class VisualReaderViewController<N: UIViewController & Navigator>: ReaderViewController<N>, VisualNavigatorDelegate, ReaderPositionIndicatorProviding {
    override var supportsDetailedReadingSessions: Bool { true }
    override var isContinuousReadingActive: Bool {
        ttsViewModel?.state.isPlaying == true || autoTurnController.shouldKeepScreenAwake
    }

    // MARK: - Keyboard shortcuts (Mac Catalyst)

    override var keyCommands: [UIKeyCommand]? {
        var commands = (super.keyCommands ?? []) + [
            UIKeyCommand(title: NSLocalizedString("sc_reader_dismiss", comment: ""), action: #selector(readerEscape), input: UIKeyCommand.inputEscape),
            UIKeyCommand(title: NSLocalizedString("sc_toggle_tts", comment: ""), action: #selector(toggleTTS), input: "t", modifierFlags: [.command, .shift]),
        ]
        if ReadingIntelligenceEngine.shared.isFeatureAvailable && !publication.isProtected {
            commands += [
                UIKeyCommand(title: NSLocalizedString("ai_recap_title", comment: ""), action: #selector(presentReadingRecap), input: "r", modifierFlags: [.command, .shift]),
                UIKeyCommand(title: NSLocalizedString("ai_chapter_summary_title", comment: ""), action: #selector(presentChapterSummary), input: "s", modifierFlags: [.command, .shift]),
            ]
        }
        #if targetEnvironment(macCatalyst)
        for command in commands where command.modifierFlags.contains(.command) || command.input == UIKeyCommand.inputEscape {
            command.wantsPriorityOverSystemBehavior = true
        }
        #endif
        return commands
    }

    @objc private func readerEscape() {
        if let presented = presentedViewController {
            presented.dismiss(animated: true)
            return
        }
        toggleNavigationBar()
    }

    @objc private func toggleTTS() {
        guard let ttsViewModel else { return }
        if ttsViewModel.state.isPlaying || ttsViewModel.state.showControls {
            ttsViewModel.pauseOrResume()
        } else {
            ttsViewModel.start()
        }
    }

    private lazy var positionLabel = UILabel()
    var positionIndicatorView: UIView { positionLabel }

    private var ttsViewModel: TTSViewModel?
    private var ttsControlsViewController: UIHostingController<TTSControls>?
    private var bottomBarModel = ReaderBottomBarModel()
    private var bottomBarHost: UIHostingController<ReaderBottomControlBar>?
    private var pageSideConstraints: (leading: NSLayoutConstraint, trailing: NSLayoutConstraint)?
    private var positionLabelCenterXConstraint: NSLayoutConstraint?
    private var bottomBarCenterXConstraint: NSLayoutConstraint?
    private var bottomBarWidthConstraint: NSLayoutConstraint?
    private var ttsControlsCenterXConstraint: NSLayoutConstraint?
    private var ttsControlsMaxWidthConstraint: NSLayoutConstraint?
    private var watchFeedbackPillCenterXConstraint: NSLayoutConstraint?
    private var lastAppliedFloatingPlacement: DuoLayoutPolicy.FloatingControlPlacement?
    private var activeReaderThemeAppearance: ReaderThemeAppearance?
    private var positionCount: Int?
    private var positions: [Locator] = []
    private var directionalNavigationAdapter: DirectionalNavigationAdapter?
    #if targetEnvironment(macCatalyst)
    private var scrollPageTurnController: MacScrollPageTurnController?
    private var isTurningPageWithScroll = false
    #endif
    private var pageTurnPan: PageTurnPan?
    private var quickPositionJumpController: QuickPositionJumpInteractionController?
    private var wasTTSPlayingBeforeQuickPositionJump = false
    private var quickPositionJumpSuppressionToken: UUID?
    private var onboardingWatchGuideViewController: UIHostingController<OnboardingWatchGuideView>?
    private var onboardingWatchSuccessCancellable: AnyCancellable?
    private var onboardingIPadHintViewController: UIHostingController<OnboardingIPadReaderHintView>?
    private var didDismissWatchGuideThisSession = false
    private let watchInstallReminderStore = WatchInstallReminderStore()

    private var handsFreeState = HandsFreeReadingState()
    private let autoTurnController = AutoPageTurnController()
    private var autoTurnOverlayHost: UIHostingController<AutoPageTurnFloatingHUD>?
    private var isKeepingScreenAwake = false
    private var lastHardwareKeyTurnTimestamp: CFTimeInterval = 0
    private var handsFreeShieldView: UIView?
    private var handsFreeUnlockButton: UIButton?
    private var handsFreeFilamentTrack: UIView?
    private var handsFreeFilamentFill: UIView?
    private var handsFreeFilamentWidthConstraint: NSLayoutConstraint?
    private var watchFeedbackPill: UIView?
    private var watchFeedbackHideWorkItem: DispatchWorkItem?
    private var remotePeripheralPill: UIView?
    private var remotePeripheralHideWorkItem: DispatchWorkItem?
    private var remotePeripheralPillCenterXConstraint: NSLayoutConstraint?
    private var readerGuideHintPill: UIView?
    private var readerGuideHintHideWorkItem: DispatchWorkItem?
    static var readerPageTurnHintShownKey: String { "pagepilot.reader.pageTurnHintShown" }

    init(
        navigator: N,
        publication: Publication,
        bookId: Book.Id,
        books: BookRepository,
        bookmarks: BookmarkRepository,
        highlights: HighlightRepository?
    ) {
        self.highlights = highlights
        super.init(navigator: navigator, publication: publication, bookId: bookId, books: books, bookmarks: bookmarks)
        setupUserInteraction()
        addHighlightDecorationsObserverOnce()
        updateHighlightDecorations()

        Task { [weak self] in
            let positions = (try? await publication.positions().get()) ?? []
            await MainActor.run {
                self?.positions = positions
                self?.positionCount = positions.count
                self?.quickPositionJumpController?.positions = positions
                self?.syncBottomBarState(with: self?.navigator.currentLocation)
            }
        }
    }

    private func setupUserInteraction() {
        guard let navigator = navigator as? VisualNavigator else { return }

        pageTurnPan = PageTurnPan(view: navigator.view, canTurn: { [weak self] in
            guard let self,
                  self.allowsPageTurnPanGesture,
                  !navigator.presentation.scroll,
                  navigator.currentLocation != nil,
                  !self.handsFreeState.isEnabled,
                  self.quickPositionJumpController?.isActive != true,
                  (navigator as? SelectableNavigator)?.currentSelection == nil,
                  self.presentedViewController == nil else { return false }
            if let pdf = (navigator as? PDFNavigatorViewController)?.pdfView,
               pdf.scaleFactor > pdf.scaleFactorForSizeToFit * 1.01 { return false }
            let style = PageTurnAnimationStyle.effectiveStyle(requested: .current, reduceMotion: UIAccessibility.isReduceMotionEnabled)
            return style == .curl || style == .fade
        }, turn: { [weak self] direction, drag in
            Task {
                guard let self, !self.isReadingProgressPersistenceSuppressed, self.quickPositionJumpController?.isActive != true else { return }
                let positionJump = self.quickPositionJumpController
                let acceptsPositionGestures = positionJump?.acceptsGestures ?? false
                if drag != nil {
                    positionJump?.acceptsGestures = false
                    self.beginSuppressingReadingProgressPersistence()
                }
                let advanced = await PageTurnAnimator.turn(navigator: navigator, direction: direction, drag: drag)
                if advanced {
                    self.dismissReaderGuideHintPill(animated: true)
                    self.autoTurnController.recordManualPageTurn()
                }
                if drag != nil {
                    positionJump?.acceptsGestures = acceptsPositionGestures
                    self.endSuppressingReadingProgressPersistence(commit: advanced)
                    if advanced, let location = navigator.currentLocation { self.publishWatchProgress(location) }
                }
            }
        })

        navigator.addObserver(.key { [weak self] event in
            guard let self, self.presentedViewController == nil, self.quickPositionJumpController?.isActive != true else { return false }
            if let mapped = self.resolveHardwareKeyEvent(event) {
                self.performKeyboardPageTurn(mapped)
                return true
            }
            #if targetEnvironment(macCatalyst)
            if event.key == .escape, event.modifiers.isEmpty {
                self.readerEscape()
                return true
            }
            guard case let .character(character) = event.key else { return false }
            let key = character.lowercased()
            switch (key, event.modifiers) {
            case ("o", [.command, .shift]): self.presentOutline()
            case ("f", .command): self.showSearchUI()
            case ("d", .command): self.bookmarkCurrentPosition()
            case ("p", [.command, .shift]): self.presentUserPreferences()
            case ("t", [.command, .shift]): self.toggleTTS()
            case ("k", [.command, .shift]): self.cycleQuickReaderTheme()
            case ("l", [.command, .shift]): self.toggleHandsFreeMode()
            case ("a", [.command, .shift]): self.toggleAutoPageTurn()
            case ("1", .command), ("2", .command), ("3", .command):
                guard let tab = Int(key) else { return false }
                (UIApplication.shared.delegate as? AppDelegate)?.selectMainTab(tab - 1)
            default: return false
            }
            return true
            #else
            return false
            #endif
        })

        navigator.addObserver(.activate { [weak self] event in
            await self?.turnPage(tappedAt: event.location.x) ?? false
        })

        let adapter = DirectionalNavigationAdapter(pointerPolicy: .init(types: [.mouse, .touch]))
        adapter.bind(to: navigator)
        directionalNavigationAdapter = adapter

        navigator.addObserver(.activate { [weak self] _ in
            guard let searchViewModel = self?.searchViewModel, searchViewModel.selectedLocator != nil else { return false }
            searchViewModel.selectedLocator = nil
            return true
        })

        navigator.addObserver(.activate { [weak self] _ in
            self?.toggleNavigationBar()
            return true
        })
    }

    private func turnPage(tappedAt x: CGFloat) async -> Bool {
        guard !handsFreeState.isEnabled,
              searchViewModel?.selectedLocator == nil,
              quickPositionJumpController?.isActive != true,
              let visualNavigator = navigator as? VisualNavigator,
              !visualNavigator.presentation.scroll,
              let width = navigator.view?.bounds.width, width > 0 else { return false }
        let edge = max(80, width * 0.30)
        guard x < edge || x > width - edge else { return false }
        dismissReaderGuideHintPill(animated: true)
        autoTurnController.recordManualPageTurn()
        _ = await PageTurnAnimator.turn(navigator: visualNavigator, direction: x < edge ? .left : .right)
        return true
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = PageTouchView(frame: DuoLayoutPolicy.activeDisplayScreen()?.bounds ?? .zero)
    }

    func navigatorContentInset(_ navigator: VisualNavigator) -> UIEdgeInsets? { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ShowNavigationBar") { navigationBarHidden = false }
        #endif

        updateNavigationBar(animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, previous: UITraitCollection) in
            guard self.traitCollection.hasDifferentColorAppearance(comparedTo: previous) else { return }
            self.applyChromeAppearance()
        }

        embedChild(navigator, clearBackground: false) { navView in
            #if targetEnvironment(macCatalyst)
            return [
                navView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                navView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                navView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
                navView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -32),
            ]
            #else
            let pageLeading = navView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor)
            let pageTrailing = navView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
            pageSideConstraints = (pageLeading, pageTrailing)
            return [
                navView.topAnchor.constraint(equalTo: view.topAnchor),
                pageLeading,
                pageTrailing,
                navView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ]
            #endif
        }

        if let touches = view as? PageTouchView {
            touches.page = navigator.view
            touches.onTapBesidePage = { [weak self] x in
                Task { @MainActor in
                    guard let self, await !self.turnPage(tappedAt: x) else { return }
                    self.toggleNavigationBar()
                }
            }
        }

        positionLabel.translatesAutoresizingMaskIntoConstraints = false
        positionLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        positionLabel.isAccessibilityElement = false
        view.addSubview(positionLabel)
        let positionCenterX = positionLabel.centerXAnchor.constraint(equalTo: view.leadingAnchor, constant: view.bounds.midX)
        positionLabelCenterXConstraint = positionCenterX
        NSLayoutConstraint.activate([
            positionCenterX,
            positionLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -QuickPositionJumpPolicy.positionIndicatorBottomSpacing),
        ])

        #if targetEnvironment(macCatalyst)
        setupPageTurnButtons()
        setupScrollPageTurning()
        #else
        title = publication.metadata.title
        setupBottomControlBar()
        #endif

        let jumpToLocator: @MainActor (Locator) async -> Bool = { [weak self] locator in
            guard let navigator = self?.navigator as? VisualNavigator else { return false }
            return await navigator.go(to: locator, options: NavigatorGoOptions(animated: false))
        }
        let quickPositionJumpController = QuickPositionJumpInteractionController(
            hostView: view,
            positionLabel: positionLabel,
            currentLocator: { [weak self] in self?.navigator.currentLocation },
            onTap: { [weak self] in self?.toggleNavigationBar() },
            onBegin: { [weak self] in await self?.beginQuickPositionJump() },
            onCommit: jumpToLocator,
            onRestore: jumpToLocator,
            onFinish: { [weak self] in self?.finishQuickPositionJump($0) },
            onDeferredCleanup: { [weak self] in self?.finishInterruptedQuickPositionJump(restored: $0) }
        )
        quickPositionJumpController.positions = positions
        self.quickPositionJumpController = quickPositionJumpController

        applyChromeAppearance()
        updateBottomControlBarVisibility(animated: false)
        setupTTSAsync()

        WatchPageTurnService.shared.activate()
        showOnboardingWatchGuideIfNeeded()
        showOnboardingIPadHintIfNeeded()
        observeHandsFreeApplicationState()
        observeRemotePeripheralNotices()

        if let visualNavigator = navigator as? VisualNavigator,
           let target = AppModule.shared?.pendingNavigationTarget,
           target.bookId == bookId {
            AppModule.shared?.pendingNavigationTarget = nil
            Task { await navigateToLocator(target.locator, on: visualNavigator) }
        }
    }

    private func setupTTSAsync() {
        Task { [weak self] in
            guard let self else { return }
            let ttsVM = TTSViewModel(navigator: self.navigator, publication: self.publication)
            await MainActor.run {
                self.ttsViewModel = ttsVM
                self.bottomBarModel.supportsTTS = (ttsVM != nil)
                guard let ttsViewModel = self.ttsViewModel else { return }
                let controls = UIHostingController(rootView: TTSControls(viewModel: ttsViewModel))
                self.ttsControlsViewController = controls
                controls.view.isHidden = true
                self.embedChild(controls) { v in
                    let centerX = v.centerXAnchor.constraint(equalTo: self.view.leadingAnchor, constant: self.view.bounds.midX)
                    let maxWidth = v.widthAnchor.constraint(lessThanOrEqualToConstant: 460)
                    self.ttsControlsCenterXConstraint = centerX
                    self.ttsControlsMaxWidthConstraint = maxWidth
                    return [
                        centerX, maxWidth,
                        v.leadingAnchor.constraint(greaterThanOrEqualTo: self.view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                        v.trailingAnchor.constraint(lessThanOrEqualTo: self.view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
                        v.bottomAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
                    ]
                }
                self.updateFloatingControlPlacements(force: true)

                ttsViewModel.$playingUtterance
                    .removeDuplicates()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] locator in
                        self?.applyTTSUtteranceHighlight(locator: locator)
                    }
                    .store(in: &self.subscriptions)

                var wasTTSPlaying = false
                ttsViewModel.$state
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] state in
                        controls.view.isHidden = !state.showControls
                        self?.bottomBarModel.isTTSPlaying = state.isPlaying
                        self?.updateBottomControlBarVisibility(animated: true)
                        if !state.showControls {
                            self?.applyTTSUtteranceHighlight(locator: nil)
                        }
                        let didStopTTS = wasTTSPlaying && !state.isPlaying
                        wasTTSPlaying = state.isPlaying
                        if let self, didStopTTS { VolumeKeyService.shared.refresh(for: self) }
                    }
                    .store(in: &self.subscriptions)
                self.navigationItem.rightBarButtonItems = self.makeNavigationBarButtons()
            }
        }
    }

    private func showOnboardingWatchGuideIfNeeded() {
        reconcileOnboardingWatchGuide()
        WatchPageTurnService.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcileOnboardingWatchGuide() }
            .store(in: &subscriptions)
    }

    private func reconcileOnboardingWatchGuide() {
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let availability = WatchPageTurnService.shared.watchAvailability
        let flow = OnboardingProgressStore().load(platform: .iPhone)

        if availability != .appNotInstalled, availability.hasKnownInstallation {
            watchInstallReminderStore.reset()
        }

        let shouldShow = WatchGuidePresentationPolicy.shouldShow(
            isPhone: isPhone,
            onboardingStep: flow.step,
            availability: availability,
            installReminderDismissed: watchInstallReminderStore.isDismissed,
            hasCompletedWatchTurn: flow.isWatchSetupComplete || WatchPageTurnService.shared.hasVerifiedWatchTurn
        )

        if shouldShow, !didDismissWatchGuideThisSession, onboardingWatchGuideViewController == nil {
            presentOnboardingWatchGuide()
        } else if !shouldShow, onboardingWatchGuideViewController != nil {
            removeOnboardingWatchGuide()
        }
    }

    private func presentOnboardingWatchGuide() {
        let flow = OnboardingProgressStore().load(platform: .iPhone)
        let isActivationGuide = flow.step == .reader
        let dismissTitle: LocalizedStringKey = flow.step == .reader
            ? "onboarding_watch_skip"
            : "close_button"
        let guide = OnboardingWatchGuideView(
            service: WatchPageTurnService.shared,
            dismissTitle: dismissTitle,
            onDismiss: { [weak self] in self?.dismissOnboardingWatchGuide() },
            onCollapse: { if isActivationGuide { Analytics.shared.log(.onboardingWatchGuideCollapsed) } },
            onOpenPhoneRemote: { [weak self] in self?.switchOnboardingWatchGuideToPhoneRemote() }
        )
        let hostingController = UIHostingController(rootView: guide)
        embedChild(hostingController) { v in [
            v.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            v.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            v.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            v.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            v.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -68),
        ] }
        onboardingWatchGuideViewController = hostingController
        if isActivationGuide {
            Analytics.shared.log(.onboardingWatchGuideShown(availability: watchAvailabilityAnalyticsName))
        }

        onboardingWatchSuccessCancellable = NotificationCenter.default.publisher(for: .watchPageTurnDidSucceed)
            .prefix(1)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.completeOnboardingWatchGuide() }
    }

    private func showOnboardingIPadHintIfNeeded() {
        guard PagePilotReaderHost.isSupported else { return }
        let store = OnboardingProgressStore()
        var flow = store.load(platform: .iPad)
        guard flow.platform == .iPad, flow.step == .reader else { return }
        if WatchPageTurnService.shared.peerHostState.connectedPeerCount > 0
            || !WatchPageTurnService.shared.activityLog.entries.isEmpty
            || WatchPageTurnService.shared.hasVerifiedWatchTurn {
            flow.finish()
            store.save(flow)
            return
        }

        let hint = OnboardingIPadReaderHintView(onDismiss: { [weak self] in
            let store = OnboardingProgressStore()
            var flow = store.load(platform: .iPad)
            flow.finish()
            store.save(flow)
            self?.removeOnboardingIPadHint()
            self?.showFirstTimeReaderPageTurnHintIfNeeded()
        })
        let hostingController = UIHostingController(rootView: hint)
        embedChild(hostingController) { v in [
            v.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            v.widthAnchor.constraint(lessThanOrEqualToConstant: 480),
            v.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            v.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            v.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            v.bottomAnchor.constraint(equalTo: positionLabel.topAnchor, constant: -16),
        ] }
        onboardingIPadHintViewController = hostingController
    }

    private func completeOnboardingWatchGuide() {
        didDismissWatchGuideThisSession = true
        let store = OnboardingProgressStore()
        var flow = store.load(platform: .iPhone)
        flow.didCompleteWatchPageTurn()
        store.save(flow)
        watchInstallReminderStore.reset()
        Analytics.shared.log(.onboardingWatchActivationCompleted)

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        toast(NSLocalizedString("onboarding_watch_success", comment: ""), on: view, duration: 1.2)

        guard let guideView = onboardingWatchGuideViewController?.view else { return }
        if UIAccessibility.isReduceMotionEnabled {
            removeOnboardingWatchGuide()
            return
        }
        guideView.layer.shadowColor = AppColors.uiActionFill.cgColor
        guideView.layer.shadowOpacity = 0.55
        guideView.layer.shadowRadius = 22
        UIView.animate(withDuration: 0.25, animations: {
            guideView.transform = CGAffineTransform(scaleX: 1.03, y: 1.03)
        }) { [weak self] _ in
            UIView.animate(withDuration: 0.3, animations: { guideView.alpha = 0 }) { _ in
                self?.removeOnboardingWatchGuide()
            }
        }
    }

    private func dismissOnboardingWatchGuide() {
        let progressStore = OnboardingProgressStore()
        var flow = progressStore.load(platform: .iPhone)
        let isActivationGuide = flow.step == .reader
        if isActivationGuide {
            flow.finish()
            progressStore.save(flow)
            Analytics.shared.log(.onboardingWatchGuideDismissed(availability: watchAvailabilityAnalyticsName))
        }

        let availability = WatchPageTurnService.shared.watchAvailability
        if availability == .appNotInstalled {
            watchInstallReminderStore.dismiss()
        }

        didDismissWatchGuideThisSession = true
        removeOnboardingWatchGuide()
        showFirstTimeReaderPageTurnHintIfNeeded()
    }

    private func switchOnboardingWatchGuideToPhoneRemote() {
        let progressStore = OnboardingProgressStore()
        var flow = progressStore.load(platform: .iPhone)
        if flow.step == .reader {
            flow.finish()
            progressStore.save(flow)
        }
        Analytics.shared.log(.onboardingWatchGuideFallbackSelected(availability: watchAvailabilityAnalyticsName, fallback: "phone_remote"))
        didDismissWatchGuideThisSession = true
        removeOnboardingWatchGuide()

        let remoteController = UIHostingController(rootView: PhoneControlView())
        remoteController.modalPresentationStyle = .fullScreen
        present(remoteController, animated: true)
    }

    private func removeOnboardingWatchGuide() {
        onboardingWatchSuccessCancellable?.cancel()
        onboardingWatchSuccessCancellable = nil
        removeChild(onboardingWatchGuideViewController)
        onboardingWatchGuideViewController = nil
    }

    private var watchAvailabilityAnalyticsName: String {
        switch WatchPageTurnService.shared.watchAvailability {
        case .unsupported: "unsupported"
        case .checking: "checking"
        case .connectionFailed: "connection_failed"
        case .unpaired: "unpaired"
        case .appNotInstalled: "app_not_installed"
        case .unreachable: "unreachable"
        case .ready: "ready"
        }
    }

    private func removeOnboardingIPadHint() {
        removeChild(onboardingIPadHintViewController)
        onboardingIPadHintViewController = nil
    }

    override func navigateToReadingLocation(_ locator: Locator) {
        guard let visualNavigator = navigator as? VisualNavigator else { return }
        Task { await navigateToLocator(locator, on: visualNavigator) }
    }

    private func navigateToLocator(_ locator: Locator, on navigator: VisualNavigator) async {
        for _ in 0 ..< 30 {
            if await navigator.go(to: locator, options: NavigatorGoOptions(animated: false)) { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func beginQuickPositionJump() async {
        directionalNavigationAdapter?.pointerPolicy.types = []
        directionalNavigationAdapter?.keyboardPolicy = .init(handleArrowKeys: false, handleSpaceKey: false)
        quickPositionJumpSuppressionToken = WatchPageTurnService.shared.beginPageTurnSuppression()
        beginSuppressingReadingProgressPersistence()
        await ttsViewModel?.suspendNavigation()
        wasTTSPlayingBeforeQuickPositionJump = ttsViewModel?.state.isPlaying == true
        if wasTTSPlayingBeforeQuickPositionJump { ttsViewModel?.pause() }
    }

    private func finishQuickPositionJump(_ outcome: QuickPositionJumpInteractionController.Outcome) {
        switch outcome {
        case .interrupted:
            return
        case let .committed(target):
            restoreAfterQuickPositionJump(commit: true, restartAt: target, showFailureToast: false)
        case .cancelled:
            restoreAfterQuickPositionJump(commit: false, restartAt: nil, showFailureToast: false)
        case .failed:
            restoreAfterQuickPositionJump(commit: false, restartAt: nil, showFailureToast: true)
        }
    }

    private func finishInterruptedQuickPositionJump(restored: Bool) {
        restoreAfterQuickPositionJump(commit: false, restartAt: nil, showFailureToast: !restored && viewIfLoaded?.window != nil)
    }

    private func restoreAfterQuickPositionJump(commit: Bool, restartAt target: Locator?, showFailureToast: Bool) {
        directionalNavigationAdapter?.pointerPolicy.types = [.mouse, .touch]
        directionalNavigationAdapter?.keyboardPolicy = .init()
        if let token = quickPositionJumpSuppressionToken {
            WatchPageTurnService.shared.endPageTurnSuppression(token)
            quickPositionJumpSuppressionToken = nil
        }
        endSuppressingReadingProgressPersistence(commit: commit)
        if let target { publishWatchProgress(navigator.currentLocation ?? target) }
        ttsViewModel?.resumeNavigation()
        let shouldResumeTTS = wasTTSPlayingBeforeQuickPositionJump
        wasTTSPlayingBeforeQuickPositionJump = false
        if shouldResumeTTS {
            if let target { ttsViewModel?.restart(from: target) } else { ttsViewModel?.pauseOrResume() }
        }
        if showFailureToast {
            toast(NSLocalizedString("reader_quick_position_failure", comment: ""), on: view, duration: 2)
        }
    }

    private let volumeTurns = VolumeKeyTurns()

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isReadingWindowActiveForAppearance, let visualNavigator = navigator as? VisualNavigator {
            WatchPageTurnService.shared.registerNavigator(visualNavigator, publication: publication)
            ReadingLiveActivityCoordinator.shared.prewarm(
                title: publication.metadata.title ?? "",
                progression: visualNavigator.currentLocation?.locations.totalProgression ?? 0.0
            )
        }

        VolumeKeyService.shared.register(self)
        VolumeKeyService.shared.onTurn = { [weak self] action in
            guard let self, self.quickPositionJumpController?.isActive != true else { return }
            self.autoTurnController.recordManualPageTurn()
            self.volumeTurns.enqueue(action) { [weak self] direction in
                guard let self, self.volumeKeyBehavior == .turnPage,
                      self.viewIfLoaded?.window?.isKeyWindow == true,
                      let navigator = self.navigator as? VisualNavigator else { return }
                let forward = direction == .forward
                let turned = await PageTurnAnimator.turn(navigator: navigator, direction: forward ? .forward : .backward)
                if turned { self.recordNonWatchTurnMethod("volume_key") }
                PostHogAnalytics.shared.capture("volume_key_page_turn", properties: [
                    "direction": (forward ? PageCommand.next : PageCommand.prev).rawValue,
                    "turned": turned,
                ])
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        if isReadingWindowActive, let visualNavigator = navigator as? VisualNavigator {
            WatchPageTurnService.shared.registerNavigator(visualNavigator, publication: publication)
        }
        super.viewDidAppear(animated)
        VolumeKeyService.shared.refresh(for: self)
        showFirstTimeReaderPageTurnHintIfNeeded()
    }

    override func readingWindowDidActivate() {
        if isReadingWindowActive, let visualNavigator = navigator as? VisualNavigator {
            WatchPageTurnService.shared.registerNavigator(visualNavigator, publication: publication)
        }
        VolumeKeyService.shared.refresh(for: self)
        super.readingWindowDidActivate()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        volumeTurns.cancel()
        VolumeKeyService.shared.unregister(self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        dismissReaderGuideHintPill(animated: false)
        dismissRemotePeripheralPill(animated: false)
        autoTurnController.stop()
        setHandsFreeMode(false, announce: false)
        navigationController?.navigationBar.overrideUserInterfaceStyle = .unspecified
        wasTTSPlayingBeforeQuickPositionJump = false
        quickPositionJumpController?.cancel()
        ttsViewModel?.stop()
        if let visualNavigator = navigator as? VisualNavigator {
            WatchPageTurnService.shared.unregisterNavigator(visualNavigator)
        }
        Task { @MainActor in await ReadingLiveActivityCoordinator.shared.cancelPrewarmIfNeeded() }
    }

    deinit {
        if isKeepingScreenAwake {
            DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }

    @MainActor
    override func performKeyboardPageTurn(_ command: PageCommand) {
        guard !isTextInputFirstResponder, presentedViewController == nil,
              quickPositionJumpController?.isActive != true,
              let visualNavigator = navigator as? VisualNavigator else { return }
        let now = CACurrentMediaTime()
        guard now - lastHardwareKeyTurnTimestamp >= 0.12 else { return }
        lastHardwareKeyTurnTimestamp = now

        autoTurnController.recordManualPageTurn()
        Task { @MainActor in
            let turned = await PageTurnAnimator.turn(navigator: visualNavigator, direction: command == .next ? .forward : .backward)
            if turned { self.recordNonWatchTurnMethod("hardware_key") }
            PostHogAnalytics.shared.capture("hardware_key_page_turn", properties: [
                "direction": command.rawValue,
                "preset": HardwareKeyTurnSettings.shared.preset.rawValue,
                "turned": turned,
            ])
        }
    }

    private func resolveHardwareKeyEvent(_ event: KeyEvent) -> PageCommand? {
        guard event.phase == .down, !isTextInputFirstResponder,
              event.modifiers.isDisjoint(with: [.command, .control, .option]) else { return nil }
        let normalizedKey: HardwarePageTurnKey? = switch event.key {
        case .arrowLeft: .leftArrow
        case .arrowRight: .rightArrow
        case .arrowUp: .upArrow
        case .arrowDown: .downArrow
        case .pageUp: .pageUp
        case .pageDown: .pageDown
        case .space: event.modifiers.contains(.shift) ? .shiftSpace : .space
        case .enter: .returnKey
        case let .character(ch) where event.modifiers.isEmpty:
            ["j", "k", "n", "p"].contains(ch.lowercased()) ? .character(ch.lowercased()) : nil
        default: nil
        }
        return normalizedKey.flatMap { HardwareKeyTurnSettings.shared.resolve(key: $0) }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        quickPositionJumpController?.cancel()
        super.viewWillTransition(to: size, with: coordinator)
        PostHogAnalytics.shared.recordPostureChange(size: size)
    }

    #if targetEnvironment(macCatalyst)
    private func setupScrollPageTurning() {
        scrollPageTurnController = MacScrollPageTurnController(
            view: navigator.view,
            canTurn: { [weak self] in
                guard let self, let visualNavigator = self.navigator as? VisualNavigator else { return false }
                if let pdfView = (self.navigator as? PDFNavigatorViewController)?.pdfView,
                   pdfView.scaleFactor > pdfView.minScaleFactor * 1.01 { return false }
                return !visualNavigator.presentation.scroll
                    && self.presentedViewController == nil
                    && self.quickPositionJumpController?.isActive != true
            },
            onTurn: { [weak self] translation in
                guard let self, !self.isTurningPageWithScroll, let visualNavigator = self.navigator as? VisualNavigator else { return }
                self.isTurningPageWithScroll = true
                Task {
                    defer { self.isTurningPageWithScroll = false }
                    let options = NavigatorGoOptions(animated: true)
                    if abs(translation.x) > abs(translation.y) {
                        _ = translation.x < 0 ? await visualNavigator.goRight(options: options) : await visualNavigator.goLeft(options: options)
                    } else {
                        _ = translation.y < 0 ? await self.navigator.goForward(options: options) : await self.navigator.goBackward(options: options)
                    }
                }
            }
        )
    }

    private func setupPageTurnButtons() {
        for forward in [false, true] {
            let button = UIButton(type: .system)
            let title = NSLocalizedString(forward ? "sc_next_page" : "sc_prev_page", comment: "")
            button.setImage(UIImage(systemName: forward ? "chevron.forward" : "chevron.backward"), for: .normal)
            button.accessibilityLabel = title
            button.addInteraction(UIToolTipInteraction(defaultToolTip: title))
            button.addAction(UIAction { [weak self] _ in
                guard let self, self.presentedViewController == nil, self.quickPositionJumpController?.isActive != true else { return }
                Task {
                    let options = NavigatorGoOptions(animated: true)
                    _ = forward ? await self.navigator.goForward(options: options) : await self.navigator.goBackward(options: options)
                }
            }, for: .primaryActionTriggered)
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 28),
                button.heightAnchor.constraint(equalToConstant: 28),
                button.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -2),
                forward
                    ? button.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20)
                    : button.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            ])
        }
    }
    #endif

    // MARK: - Navigation bar & Bottom Floating Control Bar

    override var usesBottomControlBar: Bool { !PagePilotReaderHost.isMac }
    var allowsPageTurnPanGesture: Bool { true }
    var supportsQuickThemeCycle: Bool { false }
    func cycleQuickReaderTheme() {}
    func applyPaperPreset(_ preset: ReaderPaperPreset) {}

    func updateActivePaperPreset(_ preset: ReaderPaperPreset?) {
        bottomBarModel.activePaperPreset = preset
        if PagePilotReaderHost.isMac { navigationItem.rightBarButtonItems = makeNavigationBarButtons() }
    }

    // MARK: - Hands-Free Bedside Mode & Auto-Turn

    private func observeHandsFreeApplicationState() {
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.autoTurnController.setPaused(true)
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.viewIfLoaded?.window != nil else { return }
                self.syncIdleTimerDisabled()
            }
            .store(in: &subscriptions)

        setupAutoPageTurn()
    }

    private func syncIdleTimerDisabled() {
        let shouldKeep = handsFreeState.shouldKeepScreenAwake || autoTurnController.shouldKeepScreenAwake
        isKeepingScreenAwake = shouldKeep
        UIApplication.shared.isIdleTimerDisabled = shouldKeep
    }

    private func setupAutoPageTurn() {
        autoTurnController.onRequestNextPage = { [weak self] in
            guard let self else { return .reachedEnd }
            guard self.presentedViewController == nil, self.navigationBarHidden,
                  self.quickPositionJumpController?.isActive != true else { return .temporarilyBlocked }
            guard let visualNavigator = self.navigator as? VisualNavigator else { return .reachedEnd }
            let turned = await PageTurnAnimator.turn(navigator: visualNavigator, direction: .forward)
            if turned { self.recordNonWatchTurnMethod("auto_turn") }
            return turned ? .turned : .reachedEnd
        }
        autoTurnController.onActiveStateChanged = { [weak self] _ in
            guard let self else { return }
            self.bottomBarModel.isAutoTurnActive = self.autoTurnController.isActive
            self.syncIdleTimerDisabled()
            self.updateAutoTurnOverlayVisibility()
        }
        autoTurnController.onSleepTimerExpired = { [weak self] in
            self?.showTopMicroPill(icon: "moon.zzz.fill", text: NSLocalizedString("auto_turn_sleep_finished_toast", comment: ""))
        }
    }

    func toggleAutoPageTurn() {
        if autoTurnController.isActive {
            autoTurnController.stop()
        } else {
            guard ProPurchaseManager.shared.hasProAccess else {
                let paywall = UIHostingController(rootView: PaywallView(context: .autoPageTurn, analyticsSource: "reader_auto_turn"))
                paywall.modalPresentationStyle = .formSheet
                present(paywall, animated: true)
                return
            }
            installAutoTurnOverlayIfNeeded()
            navigationBarHidden = true
            autoTurnController.start()
            updateAutoTurnOverlayVisibility()
        }
    }

    private func installAutoTurnOverlayIfNeeded() {
        guard autoTurnOverlayHost == nil else { return }
        let hud = AutoPageTurnFloatingHUD(controller: autoTurnController, bottomBarModel: bottomBarModel) { [weak self] in
            self?.autoTurnController.stop()
        }
        let host = UIHostingController(rootView: hud)
        host.sizingOptions = .intrinsicContentSize
        let bottomOffset: CGFloat = view.safeAreaInsets.bottom > 0 ? 8 : -2
        embedChild(host) { v in [
            v.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            v.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: bottomOffset),
        ] }
        autoTurnOverlayHost = host
    }

    private func updateAutoTurnOverlayVisibility() {
        let shouldSuspend = !navigationBarHidden || presentedViewController != nil
        autoTurnController.setSystemSuspended(shouldSuspend)
        guard let host = autoTurnOverlayHost else { return }
        let showHUD = autoTurnController.isActive && !shouldSuspend
        host.view.isHidden = !showHUD
        handsFreeFilamentTrack?.isHidden = !handsFreeState.isEnabled || autoTurnController.isActive
        if showHUD { view.bringSubviewToFront(host.view) }
    }

    func toggleHandsFreeMode() { setHandsFreeMode(!handsFreeState.isEnabled, announce: true) }

    private func setHandsFreeMode(_ enabled: Bool, announce: Bool) {
        guard handsFreeState.isEnabled != enabled else { return }
        if enabled { handsFreeState.enable() } else { handsFreeState.disable() }
        bottomBarModel.isHandsFreeMode = handsFreeState.isEnabled
        syncIdleTimerDisabled()

        if enabled {
            navigationBarHidden = true
            installHandsFreeOverlayIfNeeded()
            updateHandsFreeFilamentProgress()
        }
        handsFreeShieldView?.isHidden = !enabled
        handsFreeUnlockButton?.isHidden = !enabled
        handsFreeFilamentTrack?.isHidden = !enabled || autoTurnController.isActive
        positionLabel.isHidden = enabled
        if announce {
            UIImpactFeedbackGenerator(style: enabled ? .medium : .light).impactOccurred()
            showTopMicroPill(
                icon: enabled ? "moon.stars.fill" : "lock.open.fill",
                text: NSLocalizedString(enabled ? "reader_handsfree_enabled_toast" : "reader_handsfree_disabled_toast", comment: "")
            )
        }
    }

    private func installHandsFreeOverlayIfNeeded() {
        guard handsFreeShieldView == nil else { return }

        let shield = UIView()
        shield.backgroundColor = .clear
        shield.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleHandsFreeShieldTap)))
        shield.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleHandsFreeShieldPan)))
        view.addSubview(shield)
        shield.pinEdges(to: view)
        handsFreeShieldView = shield

        let track = UIView()
        track.translatesAutoresizingMaskIntoConstraints = false
        track.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.18)
        track.layer.cornerRadius = 1
        track.clipsToBounds = true
        track.isUserInteractionEnabled = false
        view.addSubview(track)

        let fill = UIView()
        fill.translatesAutoresizingMaskIntoConstraints = false
        fill.backgroundColor = AppColors.uiAccentTeal
        fill.layer.cornerRadius = 1
        track.addSubview(fill)

        let widthConstraint = fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(0.01, CGFloat(bottomBarModel.progress)))
        NSLayoutConstraint.activate([
            track.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            track.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            track.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            track.heightAnchor.constraint(equalToConstant: 2),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            widthConstraint,
        ])
        handsFreeFilamentTrack = track
        handsFreeFilamentFill = fill
        handsFreeFilamentWidthConstraint = widthConstraint

        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = AppColors.uiAccentTeal.withAlphaComponent(0.16)
        config.baseForegroundColor = AppColors.uiAccentTeal
        config.image = UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        config.attributedTitle = AttributedString(
            NSLocalizedString("reader_handsfree_unlock_pill", comment: ""),
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12, weight: .semibold)])
        )
        let unlockBtn = UIButton(configuration: config)
        unlockBtn.translatesAutoresizingMaskIntoConstraints = false
        unlockBtn.addAction(UIAction { [weak self] _ in self?.setHandsFreeMode(false, announce: true) }, for: .primaryActionTriggered)
        view.addSubview(unlockBtn)
        NSLayoutConstraint.activate([
            unlockBtn.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
            unlockBtn.bottomAnchor.constraint(equalTo: track.topAnchor, constant: -12),
        ])
        handsFreeUnlockButton = unlockBtn
    }

    private func updateHandsFreeFilamentProgress() {
        guard let track = handsFreeFilamentTrack, let fill = handsFreeFilamentFill else { return }
        handsFreeFilamentWidthConstraint?.isActive = false
        let updated = fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(0.01, min(1.0, CGFloat(bottomBarModel.progress))))
        updated.isActive = true
        handsFreeFilamentWidthConstraint = updated
        UIView.animate(withDuration: 0.25) { track.layoutIfNeeded() }
    }

    @objc private func handleHandsFreeShieldTap() {
        guard let unlockBtn = handsFreeUnlockButton else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        UIView.animate(withDuration: 0.14, animations: {
            unlockBtn.transform = CGAffineTransform(scaleX: 1.07, y: 1.07)
        }) { _ in
            UIView.animate(withDuration: 0.22) { unlockBtn.transform = .identity }
        }
    }

    @objc private func handleHandsFreeShieldPan() {}

    private func showTopMicroPill(icon: String, text: String) {
        watchFeedbackHideWorkItem?.cancel()
        watchFeedbackPill?.removeFromSuperview()

        let pill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.applyCardSurface(cornerRadius: 16, borderColor: UIColor.white.withAlphaComponent(0.14), borderWidth: 0.6)
        pill.clipsToBounds = true
        pill.isUserInteractionEnabled = false
        pill.alpha = 0
        pill.transform = CGAffineTransform(translationX: 0, y: -10).scaledBy(x: 0.94, y: 0.94)

        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = AppColors.uiAccentTeal
        dot.layer.cornerRadius = 3
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 6), dot.heightAnchor.constraint(equalToConstant: 6)])

        let iconView = UIImageView.symbol(icon, pointSize: 11, weight: .semibold, tint: AppColors.uiAccentTeal)
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white

        let stack = UIStackView(axis: .horizontal, alignment: .center, spacing: 6, arrangedSubviews: [dot, iconView, label])
        pill.contentView.addSubview(stack)
        view.addSubview(pill)
        stack.pinEdges(to: pill.contentView, insets: UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 14))

        let pillCenterX = pill.centerXAnchor.constraint(equalTo: view.leadingAnchor, constant: currentFloatingControlPlacement().centerX)
        watchFeedbackPillCenterXConstraint = pillCenterX
        NSLayoutConstraint.activate([pillCenterX, pill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)])
        watchFeedbackPill = pill

        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.3) {
            pill.alpha = 1
            pill.transform = .identity
        }

        let workItem = DispatchWorkItem { [weak self, weak pill] in
            guard let pill else { return }
            UIView.animate(withDuration: 0.25, animations: {
                pill.alpha = 0
                pill.transform = CGAffineTransform(translationX: 0, y: -8)
            }) { _ in
                pill.removeFromSuperview()
                if self?.watchFeedbackPill === pill {
                    self?.watchFeedbackPill = nil
                    self?.watchFeedbackPillCenterXConstraint = nil
                }
            }
        }
        watchFeedbackHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35, execute: workItem)
    }

    private func observeRemotePeripheralNotices() {
        NotificationCenter.default.publisher(for: .remotePeripheralNotice)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self,
                      self.viewIfLoaded?.window != nil,
                      self.isReadingWindowActive,
                      let notice = notification.object as? RemotePeripheralNotice else { return }
                self.showRemotePeripheralPill(notice)
            }
            .store(in: &subscriptions)
    }

    /// Whisper-quiet peripheral proxy notice shown on the reading screen (where the reader's eyes already are)
    /// only for remote connect/disconnect, slumber bookmark guard, or book boundary — never for routine turns.
    private func showRemotePeripheralPill(_ notice: RemotePeripheralNotice) {
        dismissRemotePeripheralPill(animated: false)

        let isDark = activeReaderThemeAppearance?.isDarkSurface ?? (traitCollection.userInterfaceStyle == .dark)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let pill = UIVisualEffectView(effect: UIBlurEffect(style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight))
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.applyCardSurface(
            cornerRadius: 14,
            borderColor: isDark ? UIColor.white.withAlphaComponent(0.11) : UIColor.black.withAlphaComponent(0.08),
            borderWidth: 0.6
        )
        pill.clipsToBounds = true
        pill.isUserInteractionEnabled = false
        pill.isAccessibilityElement = false
        pill.alpha = 0
        if !reduceMotion {
            pill.transform = CGAffineTransform(translationX: 0, y: navigationBarHidden ? 6 : -6)
        }

        let iconTint: UIColor = {
            if notice.isAlert {
                return isDark
                    ? UIColor(red: 0.90, green: 0.60, blue: 0.34, alpha: 0.94)
                    : UIColor(red: 0.76, green: 0.38, blue: 0.16, alpha: 0.94)
            }
            return isDark
                ? UIColor(red: 0.733, green: 0.584, blue: 0.420, alpha: 0.92)
                : UIColor(red: 0.54, green: 0.40, blue: 0.26, alpha: 0.92)
        }()

        let iconView = UIImageView.symbol(notice.systemImage, pointSize: 11, weight: .medium, tint: iconTint)
        let label = UILabel()
        label.text = notice.text
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = isDark
            ? UIColor(red: 0.78, green: 0.75, blue: 0.71, alpha: 0.90)
            : UIColor(white: 0.18, alpha: 0.86)
        label.numberOfLines = 1

        let stack = UIStackView(axis: .horizontal, alignment: .center, spacing: 6, arrangedSubviews: [iconView, label])
        pill.contentView.addSubview(stack)
        view.addSubview(pill)
        stack.pinEdges(to: pill.contentView, insets: UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 12))

        let pillCenterX = pill.centerXAnchor.constraint(equalTo: view.leadingAnchor, constant: currentFloatingControlPlacement().centerX)
        remotePeripheralPillCenterXConstraint = pillCenterX
        let verticalAnchor = navigationBarHidden
            ? pill.bottomAnchor.constraint(equalTo: positionLabel.topAnchor, constant: -10)
            : pill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10)
        NSLayoutConstraint.activate([
            pillCenterX,
            verticalAnchor,
            pill.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])
        remotePeripheralPill = pill

        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: notice.text)
        }

        UIView.animate(withDuration: reduceMotion ? 0.18 : 0.24, delay: 0, options: [.curveEaseOut]) {
            pill.alpha = 1
            pill.transform = .identity
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.dismissRemotePeripheralPill(animated: true)
        }
        remotePeripheralHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: workItem)
    }

    private func dismissRemotePeripheralPill(animated: Bool) {
        remotePeripheralHideWorkItem?.cancel()
        remotePeripheralHideWorkItem = nil
        guard let pill = remotePeripheralPill else { return }
        remotePeripheralPill = nil
        remotePeripheralPillCenterXConstraint = nil
        if animated {
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            UIView.animate(withDuration: reduceMotion ? 0.18 : 0.26, delay: 0, options: [.curveEaseIn], animations: {
                pill.alpha = 0
                if !reduceMotion {
                    pill.transform = CGAffineTransform(translationX: 0, y: 4)
                }
            }) { _ in
                pill.removeFromSuperview()
            }
        } else {
            pill.removeFromSuperview()
        }
    }

    func presentQuotePostcard(_ payload: QuotePostcardPayload) {
        presentHostingSheet(QuotePostcardView(payload: payload), regularSize: CGSize(width: 480, height: 660), detents: [.large()])
    }

    func presentReadingIntelligence(task: ReadingIntelligenceTask, contextLoader: (() async -> ReadingIntelligenceTask?)? = nil) {
        guard ReadingIntelligenceEngine.shared.isFeatureAvailable else { return }
        presentHostingSheet(
            ReadingIntelligenceSheet(task: task, contextLoader: contextLoader),
            regularSize: CGSize(width: 520, height: 620),
            detents: [.medium(), .large()],
            selectedDetent: .medium
        )
    }

    @objc func presentReadingRecap() { presentBookIntelligence(isRecap: true) }
    @objc func presentChapterSummary() { presentBookIntelligence(isRecap: false) }

    private func presentBookIntelligence(isRecap: Bool) {
        guard ReadingIntelligenceEngine.shared.isFeatureAvailable, !publication.isProtected else { return }
        let bookTitle = publication.metadata.title ?? "PagePilot"
        let locator = navigator.currentLocation
        let rawChapter = locator?.title ?? bottomBarModel.chapterTitle
        let chapterTitle = rawChapter.isEmpty ? nil : rawChapter
        let placeholder: ReadingIntelligenceTask = isRecap
            ? .recap(bookTitle: bookTitle, chapterTitle: chapterTitle, priorExcerpt: "")
            : .chapterSummary(bookTitle: bookTitle, chapterTitle: chapterTitle, chapterExcerpt: "")
        let pub = publication
        presentReadingIntelligence(task: placeholder) {
            let excerpt = isRecap
                ? await ReadingExcerptExtractor.extractPriorContext(from: pub, currentLocator: locator)
                : await ReadingExcerptExtractor.extractCurrentChapter(from: pub, currentLocator: locator)
            guard !excerpt.isEmpty else { return nil }
            return isRecap
                ? .recap(bookTitle: bookTitle, chapterTitle: chapterTitle, priorExcerpt: excerpt)
                : .chapterSummary(bookTitle: bookTitle, chapterTitle: chapterTitle, chapterExcerpt: excerpt)
        }
    }

    var bottomControlBarAnchorView: UIView? { bottomBarHost?.view }

    func presentReaderPreferencesSheet<C: Configurable, ST: UserPreferencesStore>(
        store: ST,
        configurable: C,
        popoverHeight: CGFloat,
        previewId: String,
        previewMaxHeight: CGFloat,
        previewFraction: CGFloat,
        prefersScrollingExpands: Bool = false,
        shown: @escaping (ST.Preferences) -> ST.Preferences = { $0 }
    ) where C.Preferences == ST.Preferences, C.Editor.Preferences == ST.Preferences {
        Task {
            do {
                let preferences = try await store.preferences(for: bookId)
                let userPrefs = UserPreferences(
                    model: UserPreferencesViewModel(
                        bookId: bookId,
                        preferences: preferences,
                        configurable: configurable,
                        store: store,
                        shown: shown
                    ),
                    onClose: { self.dismiss(animated: true) }
                )
                let vc = UIHostingController(rootView: userPrefs)
                if traitCollection.horizontalSizeClass == .regular, let anchor = bottomControlBarAnchorView {
                    vc.modalPresentationStyle = .popover
                    vc.preferredContentSize = CGSize(width: 390, height: popoverHeight)
                    if let popover = vc.popoverPresentationController {
                        popover.sourceView = anchor
                        popover.sourceRect = CGRect(x: anchor.bounds.midX, y: anchor.bounds.minY, width: 1, height: 1)
                        popover.permittedArrowDirections = [.down, .up]
                    }
                } else {
                    vc.modalPresentationStyle = .pageSheet
                    if let sheet = vc.sheetPresentationController {
                        let id = UISheetPresentationController.Detent.Identifier(previewId)
                        let detent = UISheetPresentationController.Detent.custom(identifier: id) { min(previewMaxHeight, $0.maximumDetentValue * previewFraction) }
                        sheet.detents = [detent, .large()]
                        sheet.selectedDetentIdentifier = id
                        sheet.largestUndimmedDetentIdentifier = id
                        sheet.prefersGrabberVisible = true
                        if prefersScrollingExpands { sheet.prefersScrollingExpandsWhenScrolledToEdge = true }
                    }
                }
                vc.configureReaderPanelKeyboard()
                present(vc, animated: true)
            } catch {
                moduleDelegate?.presentError(UserError(error), from: self)
            }
        }
    }

    private var colorPickerPopover: UIHostingController<HighlightContextMenu>?
    private var colorPickerSubscriptions = Set<AnyCancellable>()

    func presentColorPicker(for locator: Locator, quotedText: String, sourceRect: CGRect) {
        colorPickerPopover?.dismiss(animated: false)
        colorPickerSubscriptions.removeAll()

        let menuView = HighlightContextMenu(colors: [.yellow, .green, .blue, .red], showsNoteButton: true, showsCopyButton: false, showsDeleteButton: false)
        menuView.selectedColorPublisher.sink { [weak self] color in
            guard let self else { return }
            self.saveHighlight(Highlight(bookId: self.bookId, locator: locator, color: color))
            (self.navigator as? SelectableNavigator)?.clearSelection()
            self.colorPickerPopover?.dismiss(animated: true)
            self.colorPickerPopover = nil
        }.store(in: &colorPickerSubscriptions)

        menuView.selectedNotePublisher.sink { [weak self] _ in
            guard let self else { return }
            self.colorPickerPopover?.dismiss(animated: true) {
                self.saveHighlight(Highlight(bookId: self.bookId, locator: locator, color: .yellow)) { [weak self] highlightID in
                    (self?.navigator as? SelectableNavigator)?.clearSelection()
                    self?.presentHighlightNoteEditor(for: highlightID, quotedText: quotedText)
                }
            }
            self.colorPickerPopover = nil
        }.store(in: &colorPickerSubscriptions)

        colorPickerPopover = presentHighlightPopover(menuView, sourceRect: sourceRect)
    }

    @discardableResult
    func presentHighlightPopover(_ menuView: HighlightContextMenu, sourceRect: CGRect) -> UIHostingController<HighlightContextMenu> {
        let hosting = UIHostingController(rootView: menuView)
        hosting.modalPresentationStyle = .popover
        hosting.preferredContentSize = menuView.preferredSize
        if #available(iOS 16.4, *) { hosting.sizingOptions = [.intrinsicContentSize] }
        if let popover = hosting.popoverPresentationController {
            popover.permittedArrowDirections = [.down, .up]
            popover.sourceRect = sourceRect
            popover.sourceView = view
            popover.delegate = self
            present(hosting, animated: true)
        }
        return hosting
    }

    private var navigationBarHidden: Bool = !PagePilotReaderHost.isMac {
        didSet {
            guard navigationBarHidden != oldValue else { return }
            updateNavigationBar()
        }
    }

    var isNavigationBarHidden: Bool { navigationBarHidden }

    override func makeNavigationBarButtons() -> [UIBarButtonItem] {
        var buttons = super.makeNavigationBarButtons()

        if PagePilotReaderHost.isMac {
            if supportsQuickThemeCycle {
                let activePreset = bottomBarModel.activePaperPreset
                let actions = ReaderPaperPreset.allCases.map { preset in
                    UIAction(title: preset.localizedTitle, image: UIImage(systemName: preset.iconName), state: activePreset == preset ? .on : .off) { [weak self] _ in
                        self?.applyPaperPreset(preset)
                    }
                }
                buttons.append(makeBarButton(
                    image: activePreset?.iconName ?? "sun.max",
                    titleKey: "reader_prefs_theme_section",
                    menu: UIMenu(title: NSLocalizedString("reader_prefs_theme_section", comment: ""), children: actions)
                ))
            }

            buttons.append(makeBarButton(
                image: handsFreeState.isEnabled ? "lock.fill" : "lock.open",
                titleKey: "reader_bar_handsfree",
                action: #selector(toggleHandsFreeFromToolbar)
            ))

            if ReadingIntelligenceEngine.shared.isFeatureAvailable && !publication.isProtected {
                let aiMenu = UIMenu(title: NSLocalizedString("ai_badge_apple_intelligence", comment: ""), children: [
                    UIAction(title: NSLocalizedString("ai_recap_title", comment: ""), image: UIImage(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")) { [weak self] _ in
                        self?.presentReadingRecap()
                    },
                    UIAction(title: NSLocalizedString("ai_chapter_summary_title", comment: ""), image: UIImage(systemName: "text.document")) { [weak self] _ in
                        self?.presentChapterSummary()
                    },
                ])
                buttons.append(makeBarButton(image: "sparkles", titleKey: "ai_badge_apple_intelligence", menu: aiMenu))
            }

            if let ttsViewModel {
                buttons.append(makeBarButton(image: "headphones", titleKey: "reader_bar_listen", target: ttsViewModel, action: #selector(TTSViewModel.start)))
            }
        }

        buttons.append(makeBarButton(image: "questionmark.circle", titleKey: "guide_sheet_title", action: #selector(presentPageTurnGuide)))
        return buttons
    }

    @objc private func presentPageTurnGuide() {
        dismissReaderGuideHintPill(animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let guideView = PageTurnGuideView(initialTopic: .readerGestures) { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.presentAfterDismissingCurrentSheet {
                    let host = UIHostingController(
                        rootView: NavigationStack {
                            Group {
                                if UIDevice.current.userInterfaceIdiom == .phone { WatchSettingsView() } else { IPadWatchConnectionView() }
                            }
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button(NSLocalizedString("done_button", comment: "")) { [weak self] in
                                        self?.presentedViewController?.dismiss(animated: true)
                                    }
                                }
                            }
                        }
                        .appSheetStyle(.content)
                    )
                    self.present(host, animated: true)
                }
            }
        }
        present(UIHostingController(rootView: guideView.appSheetStyle(.content)), animated: true)
    }

    private func presentTurnDevices() {
        dismissReaderGuideHintPill(animated: false)
        guard presentedViewController == nil else { return }
        present(UIHostingController(rootView: PageTurnDevicesSheet()), animated: true)
    }

    private func presentAfterDismissingCurrentSheet(_ presentNext: @escaping () -> Void) {
        if let presented = presentedViewController {
            presented.dismiss(animated: true, completion: presentNext)
        } else {
            presentNext()
        }
    }

    private func showFirstTimeReaderPageTurnHintIfNeeded() {
        guard !ProcessInfo.processInfo.arguments.contains("-AutoDismissOnboarding"),
              viewIfLoaded?.window != nil,
              navigationBarHidden,
              onboardingWatchGuideViewController == nil,
              onboardingIPadHintViewController == nil,
              !UserDefaults.standard.bool(forKey: Self.readerPageTurnHintShownKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.readerPageTurnHintShownKey)

        let tip = UIView()
        tip.applyCardSurface(background: view.backgroundColor, cornerRadius: 18, borderColor: positionLabel.textColor.withAlphaComponent(0.2), borderWidth: 0.75)
        tip.layer.shadowOpacity = 0.12
        tip.layer.shadowRadius = 10
        tip.layer.shadowOffset = CGSize(width: 0, height: 3)
        tip.alpha = 0
        tip.accessibilityIdentifier = "reader.firstTimeGestureHint"
        tip.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = NSLocalizedString("guide_reader_floating_hint", comment: "")
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = activeReaderThemeAppearance?.primaryTextColor ?? .label
        label.textAlignment = .center
        label.numberOfLines = 0
        tip.addSubview(label)
        view.addSubview(tip)
        label.pinEdges(to: tip, insets: UIEdgeInsets(top: 12, left: 18, bottom: 12, right: 18))

        let centerY = tip.centerYAnchor.constraint(equalTo: positionLabel.centerYAnchor)
        centerY.priority = .defaultHigh
        NSLayoutConstraint.activate([
            tip.centerXAnchor.constraint(equalTo: navigator.view.centerXAnchor),
            tip.widthAnchor.constraint(lessThanOrEqualTo: navigator.view.widthAnchor, constant: -32),
            tip.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -12),
            centerY,
        ])
        readerGuideHintPill = tip
        UIView.animate(withDuration: 0.35, delay: 0.5, options: [.curveEaseOut, .allowUserInteraction]) { tip.alpha = 1 }

        let workItem = DispatchWorkItem { [weak self] in self?.dismissReaderGuideHintPill(animated: true) }
        readerGuideHintHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: workItem)
    }

    private func dismissReaderGuideHintPill(animated: Bool) {
        readerGuideHintHideWorkItem?.cancel()
        readerGuideHintHideWorkItem = nil
        guard let pill = readerGuideHintPill else { return }
        readerGuideHintPill = nil
        if animated {
            UIView.animate(withDuration: 0.22, animations: {
                pill.alpha = 0
                pill.transform = CGAffineTransform(translationX: 0, y: 8)
            }, completion: { _ in pill.removeFromSuperview() })
        } else {
            pill.removeFromSuperview()
        }
    }

    @objc private func toggleHandsFreeFromToolbar() { toggleHandsFreeMode() }
    func toggleNavigationBar() { navigationBarHidden = !navigationBarHidden }

    func updateNavigationBar(animated: Bool = true) {
        if !navigationBarHidden { dismissReaderGuideHintPill(animated: animated) }
        UIView.performWithoutAnimation {
            navigationController?.setNavigationBarHidden(navigationBarHidden, animated: false)
            setNeedsStatusBarAppearanceUpdate()
        }
        clearTopEdges()
        updateBottomControlBarVisibility(animated: animated)
        updateAutoTurnOverlayVisibility()
    }

    private func clearTopEdges() {
        guard #available(iOS 26, *), !navigationBarHidden else { return }
        var views: [UIView] = [navigator.view]
        while let current = views.popLast() {
            (current as? UIScrollView)?.topEdgeEffect.isHidden = true
            views += current.subviews
        }
    }

    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .none }
    override var prefersStatusBarHidden: Bool { navigationBarHidden }
    override var preferredStatusBarStyle: UIStatusBarStyle {
        activeReaderThemeAppearance.map { $0.isDarkSurface ? .lightContent : .darkContent } ?? .default
    }

    func updateReaderThemeAppearance(_ appearance: ReaderThemeAppearance) {
        activeReaderThemeAppearance = appearance
        applyChromeAppearance()
    }

    func updateQuickThemeIndicator(iconName: String, label: String) {
        bottomBarModel.supportsQuickTheme = supportsQuickThemeCycle
        bottomBarModel.themeIconName = iconName
        bottomBarModel.themeLabel = label
    }

    private func applyChromeAppearance() {
        if let appearance = activeReaderThemeAppearance {
            view.backgroundColor = appearance.backgroundColor
            positionLabel.textColor = appearance.secondaryTextColor
            bottomBarModel.isDarkChrome = appearance.isDarkSurface
            navigationController?.navigationBar.overrideUserInterfaceStyle = appearance.isDarkSurface ? .dark : .light
        } else {
            view.backgroundColor = AppColors.uiBackground
            positionLabel.textColor = .secondaryLabel
            bottomBarModel.isDarkChrome = (traitCollection.userInterfaceStyle == .dark)
            navigationController?.navigationBar.overrideUserInterfaceStyle = .unspecified
        }
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.backgroundImage = .paperEdge(view.backgroundColor?.resolvedColor(with: traitCollection) ?? AppColors.uiBackground)
        navigationItem.standardAppearance = bar
        navigationItem.scrollEdgeAppearance = bar
        setNeedsStatusBarAppearanceUpdate()
    }

    private func setupBottomControlBar() {
        bottomBarModel.supportsQuickTheme = supportsQuickThemeCycle
        bottomBarModel.supportsIntelligence = ReadingIntelligenceEngine.shared.isFeatureAvailable && !publication.isProtected
        ReadingIntelligenceEngine.shared.refreshAvailability(prewarm: true)
        ReadingIntelligenceEngine.shared.$simulationEnabled
            .combineLatest(ReadingIntelligenceEngine.shared.$nativeAvailability)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                self.bottomBarModel.supportsIntelligence = ReadingIntelligenceEngine.shared.isFeatureAvailable && !self.publication.isProtected
                if PagePilotReaderHost.isMac { self.navigationItem.rightBarButtonItems = self.makeNavigationBarButtons() }
            }
            .store(in: &subscriptions)

        let controlBar = ReaderBottomControlBar(
            model: bottomBarModel,
            onOutline: { [weak self] in self?.presentOutline() },
            onAppearance: { [weak self] in self?.presentUserPreferences() },
            onSelectPaperPreset: { [weak self] in self?.applyPaperPreset($0) },
            onTurnDevices: { [weak self] in self?.presentTurnDevices() },
            onToggleHandsFree: { [weak self] in self?.toggleHandsFreeMode() },
            onToggleAutoTurn: { [weak self] in self?.toggleAutoPageTurn() },
            onToggleTTS: { [weak self] in self?.toggleTTS() },
            onIntelligenceRecap: { [weak self] in self?.presentReadingRecap() },
            onIntelligenceSummary: { [weak self] in self?.presentChapterSummary() },
            onScrubPreview: { [weak self] in self?.previewBottomBarPosition(at: $0) },
            onScrubCommit: { [weak self] in self?.commitBottomBarPosition(at: $0) }
        )

        let host = UIHostingController(rootView: controlBar)
        let placement = currentFloatingControlPlacement()
        embedChild(host) { v in
            let centerX = v.centerXAnchor.constraint(equalTo: view.leadingAnchor, constant: placement.centerX)
            let width = v.widthAnchor.constraint(equalToConstant: placement.maxWidth)
            width.priority = .defaultHigh
            bottomBarCenterXConstraint = centerX
            bottomBarWidthConstraint = width
            return [
                centerX, width,
                v.widthAnchor.constraint(lessThanOrEqualToConstant: 500),
                v.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            ]
        }
        bottomBarHost = host
        updateFloatingControlPlacements(force: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let page = DuoLayoutPolicy.pageFrame(in: view.bounds, insets: view.safeAreaInsets)
        pageSideConstraints?.leading.constant = page.minX - view.safeAreaInsets.left
        pageSideConstraints?.trailing.constant = page.maxX - view.bounds.maxX + view.safeAreaInsets.right
        updateFloatingControlPlacements()
    }

    private func currentFloatingControlPlacement() -> DuoLayoutPolicy.FloatingControlPlacement {
        let safeBounds = DuoLayoutPolicy.pageFrame(in: view.bounds, insets: view.safeAreaInsets)
        guard safeBounds.width > 0 else {
            return .init(centerX: max(180, view.bounds.midX), maxWidth: 360, avoidsVerticalDivision: false)
        }
        var activeDivision: CGRect?
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) { activeDivision = view.reservedRegions(kind: .division).first?.frame }
        #endif
        return DuoLayoutPolicy.floatingControlPlacement(safeBounds: safeBounds, activeDivision: activeDivision, preferredMaxWidth: 500, horizontalMargin: 14)
    }

    private func updateFloatingControlPlacements(force: Bool = false) {
        let placement = currentFloatingControlPlacement()
        guard force || placement != lastAppliedFloatingPlacement else { return }
        lastAppliedFloatingPlacement = placement
        positionLabelCenterXConstraint?.constant = placement.centerX
        bottomBarCenterXConstraint?.constant = placement.centerX
        bottomBarWidthConstraint?.constant = placement.maxWidth
        ttsControlsCenterXConstraint?.constant = placement.centerX
        ttsControlsMaxWidthConstraint?.constant = min(460, placement.maxWidth)
        watchFeedbackPillCenterXConstraint?.constant = placement.centerX
        remotePeripheralPillCenterXConstraint?.constant = placement.centerX
    }

    private func updateBottomControlBarVisibility(animated: Bool) {
        guard let barView = bottomBarHost?.view else { return }
        let isTTSVisible = ttsViewModel?.state.showControls == true
        let shouldShowBar = !navigationBarHidden && !isTTSVisible
        let applyState = {
            barView.alpha = shouldShowBar ? 1 : 0
            barView.transform = shouldShowBar ? .identity : CGAffineTransform(translationX: 0, y: 18)
            self.positionLabel.alpha = (shouldShowBar || isTTSVisible) ? 0 : 1
        }
        if shouldShowBar { barView.isHidden = false }
        barView.isUserInteractionEnabled = shouldShowBar

        if animated {
            UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: applyState) { finished in
                if finished && !shouldShowBar && !barView.isUserInteractionEnabled { barView.isHidden = true }
            }
        } else {
            applyState()
            barView.isHidden = !shouldShowBar
        }
    }

    private func formattedPosition(_ position: Int, total: Int) -> String {
        positionsArePages
            ? "\(position) / \(total)"
            : String(format: NSLocalizedString("reader_position_format", comment: "Reader footer: current reading position out of total positions"), position, total)
    }

    private func syncBottomBarState(with locator: Locator?) {
        let total = positions.count
        bottomBarModel.totalPositions = total
        let title = locator?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        bottomBarModel.chapterTitle = (title?.isEmpty == false) ? title! : (publication.metadata.title ?? "")

        if let position = locator?.locations.position, total > 0 {
            let clamped = max(1, min(total, position))
            bottomBarModel.currentPositionIndex = clamped - 1
            let pct = QuickPositionJumpPolicy.percentage(totalProgression: locator?.locations.totalProgression, targetPosition: clamped, positionCount: total)
            bottomBarModel.percentageText = "\(pct)%"
            bottomBarModel.positionText = formattedPosition(clamped, total: total)
            bottomBarModel.progress = total > 1 ? Double(clamped - 1) / Double(total - 1) : 1.0
            bottomBarModel.remainingTimeText = ReadingTimeEstimator
                .remainingMinutes(currentPosition: clamped, targetEndPosition: total)
                .map { ReadingTimeEstimator.localizedRemainingText(minutes: $0) } ?? ""
        } else if let totalProgression = locator?.locations.totalProgression {
            let clamped = min(max(totalProgression, 0), 1)
            bottomBarModel.progress = clamped
            bottomBarModel.percentageText = "\(Int((clamped * 100).rounded()))%"
            bottomBarModel.positionText = ""
            bottomBarModel.remainingTimeText = ""
        }
        if handsFreeState.isEnabled { updateHandsFreeFilamentProgress() }
    }

    private func previewBottomBarPosition(at index: Int) {
        guard positions.indices.contains(index) else { return }
        let locator = positions[index]
        let total = positions.count
        let pos = index + 1
        let pct = QuickPositionJumpPolicy.percentage(totalProgression: locator.locations.totalProgression, targetPosition: pos, positionCount: total)
        if let title = locator.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            bottomBarModel.chapterTitle = title
        }
        bottomBarModel.percentageText = "\(pct)%"
        bottomBarModel.positionText = formattedPosition(pos, total: total)
    }

    private func commitBottomBarPosition(at index: Int) {
        guard positions.indices.contains(index), let visualNavigator = navigator as? VisualNavigator else { return }
        let target = positions[index]
        Task { _ = await visualNavigator.go(to: target, options: NavigatorGoOptions(animated: false)) }
    }

    // MARK: - VisualNavigatorDelegate

    var positionsArePages: Bool { publication.metadata.layout == .fixed }

    override func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
        super.navigator(navigator, locationDidChange: locator)
        if let positionCount, let position = locator.locations.position {
            let base = formattedPosition(position, total: positionCount)
            if !positionsArePages, PagePilotReaderHost.isMac,
               let remainingMin = ReadingTimeEstimator.remainingMinutes(currentPosition: position, targetEndPosition: positionCount) {
                positionLabel.text = "\(base) · \(ReadingTimeEstimator.localizedRemainingText(minutes: remainingMin))"
            } else {
                positionLabel.text = base
            }
        } else {
            positionLabel.text = nil
        }

        syncBottomBarState(with: locator)
        clearTopEdges()
        if !isReadingProgressPersistenceSuppressed { publishWatchProgress(locator) }
    }

    private func publishWatchProgress(_ locator: Locator) {
        guard isReadingWindowActive else { return }
        WatchPageTurnService.shared.updateProgress(title: publication.metadata.title ?? "", progression: locator.locations.totalProgression)
    }

    // MARK: - Highlights

    let highlights: HighlightRepository?
    private var highlightContextMenu: UIHostingController<HighlightContextMenu>?
    private let highlightDecorationGroup = "highlights"
    private var currentHighlightCancellable: AnyCancellable?

    func saveHighlight(_ highlight: Highlight, onSaved: (@MainActor (Highlight.Id) -> Void)? = nil) {
        guard let highlights else { return }
        Task {
            do {
                let decision = NotesQuota.evaluateAdd(currentCount: try await highlights.totalCount(), hasProAccess: ProPurchaseManager.shared.hasProAccess)
                if case .blocked = decision {
                    await MainActor.run { presentHighlightLimitPaywall() }
                    return
                }
                let highlightID = try await highlights.add(highlight)
                PostHogAnalytics.shared.capture("highlight_created", properties: ["color": "\(highlight.color)"])
                await MainActor.run {
                    if let onSaved {
                        onSaved(highlightID)
                        return
                    }
                    switch decision {
                    case .allowWithWarning(let remaining):
                        toast(String(format: NSLocalizedString("reader_highlight_quota_warning", comment: ""), remaining), on: view, duration: 2)
                    case .allow, .blocked:
                        toast(NSLocalizedString("reader_highlight_success_message", comment: "Success message when adding a highlight"), on: view, duration: 1)
                    }
                }
            } catch {
                print(error)
                await MainActor.run {
                    toast(NSLocalizedString("reader_highlight_failure_message", comment: "Error message when adding a new highlight failed"), on: view, duration: 2)
                }
            }
        }
    }

    private func presentHighlightLimitPaywall() {
        let alert = UIAlertController(
            title: NSLocalizedString("reader_highlight_limit_title", comment: ""),
            message: String(format: NSLocalizedString("reader_highlight_limit_message", comment: ""), ProPurchaseManager.freeHighlightLimit),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("cancel_button", comment: ""), style: .cancel))
        alert.addAction(UIAlertAction(title: NSLocalizedString("reader_highlight_limit_upgrade", comment: ""), style: .default) { [weak self] _ in
            guard let self else { return }
            let paywall = UIHostingController(rootView: PaywallView(context: .notesLimit, analyticsSource: "notes_limit"))
            paywall.modalPresentationStyle = .formSheet
            self.present(paywall, animated: true)
        })
        present(alert, animated: true)
    }

    func updateHighlight(_ highlightID: Highlight.Id, withColor color: HighlightColor) {
        guard let highlights else { return }
        Task { try! await highlights.update(highlightID, color: color) }
    }

    func updateHighlightNote(_ highlightID: Highlight.Id, note: String?) {
        guard let highlights else { return }
        Task { try! await highlights.update(highlightID, note: note) }
    }

    func deleteHighlight(_ highlightID: Highlight.Id) {
        guard let highlights else { return }
        Task { try! await highlights.remove(highlightID) }
    }

    private func addHighlightDecorationsObserverOnce() {
        guard highlights != nil, let decorator = navigator as? DecorableNavigator else { return }
        decorator.observeDecorationInteractions(inGroup: highlightDecorationGroup) { [weak self] in self?.activateDecoration($0) }
    }

    private func updateHighlightDecorations() {
        guard let highlights else { return }
        highlights.all(for: bookId)
            .receive(on: DispatchQueue.main)
            .assertNoFailure()
            .sink { [weak self] highlights in
                self?.applyHighlights(highlights)
            }
            .store(in: &subscriptions)
    }

    func applyHighlights(_ highlights: [Highlight]) {
        guard let decorator = navigator as? DecorableNavigator else { return }
        let decorations = highlights.map { Decoration(id: $0.id!.string, locator: $0.locator, style: .highlight(tint: $0.color.uiColor, isActive: false)) }
        decorator.apply(decorations: decorations, in: highlightDecorationGroup)
    }

    func applyTTSUtteranceHighlight(locator: Locator?) {}

    private func activateDecoration(_ event: OnDecorationActivatedEvent) {
        guard let highlights else { return }
        currentHighlightCancellable = highlights.highlight(for: event.decoration.highlightID)
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { _ in }) { [weak self] highlight in
                guard let self else { return }
                let rect = event.rect ?? CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                self.presentHighlightContextMenu(for: highlight, sourceRect: rect)
            }
    }

    func presentHighlightContextMenu(for highlight: Highlight, sourceRect: CGRect) {
        guard let highlightID = highlight.id else { return }
        highlightContextMenu?.dismiss(animated: false)
        highlightContextMenu = nil

        let quotedText = highlight.locator.text.sanitized().highlight ?? ""
        let existingNote = highlight.note ?? ""
        let menuView = HighlightContextMenu(
            colors: [.yellow, .green, .blue, .red],
            selectedColor: highlight.color,
            hasNote: !existingNote.isEmpty,
            showsNoteButton: true,
            showsCopyButton: !quotedText.isEmpty,
            showsPostcardButton: !quotedText.isEmpty && !publication.isProtected,
            showsIntelligenceButton: ReadingIntelligenceEngine.shared.isFeatureAvailable && !quotedText.isEmpty && !publication.isProtected,
            showsDeleteButton: true
        )

        func onMenu<T>(_ publisher: AnyPublisher<T, Never>, beforeDismiss: ((T) -> Void)? = nil, afterDismiss: ((T) -> Void)? = nil) {
            publisher.sink { [weak self] value in
                guard let self else { return }
                self.currentHighlightCancellable?.cancel()
                beforeDismiss?(value)
                self.highlightContextMenu?.dismiss(animated: true) { afterDismiss?(value) }
            }.store(in: &subscriptions)
        }

        onMenu(menuView.selectedColorPublisher, beforeDismiss: { [weak self] in self?.updateHighlight(highlightID, withColor: $0) })
        onMenu(menuView.selectedDeletePublisher, beforeDismiss: { [weak self] _ in self?.deleteHighlight(highlightID) })
        onMenu(menuView.selectedNotePublisher) { [weak self] _ in
            self?.presentHighlightNoteEditor(for: highlightID, quotedText: quotedText, initialNote: existingNote, initialColor: highlight.color)
        }
        onMenu(menuView.selectedCopyPublisher, beforeDismiss: { _ in UIPasteboard.general.string = quotedText }) { [weak self] _ in
            guard let self else { return }
            toast(NSLocalizedString("reader_copy", comment: ""), on: self.view, duration: 1.0)
        }
        onMenu(menuView.selectedPostcardPublisher) { [weak self] _ in
            guard let self else { return }
            let authors = self.publication.metadata.authors.map(\.name).joined(separator: ", ")
            self.presentQuotePostcard(QuotePostcardPayload(
                quote: quotedText,
                note: existingNote.isEmpty ? nil : existingNote,
                bookTitle: self.publication.metadata.title ?? "PagePilot",
                author: authors.isEmpty ? nil : authors,
                chapterTitle: highlight.locator.title ?? self.navigator.currentLocation?.title,
                date: highlight.created
            ))
        }
        onMenu(menuView.selectedIntelligencePublisher) { [weak self] _ in
            guard let self else { return }
            self.presentReadingIntelligence(task: .explainSelection(
                text: quotedText,
                bookTitle: self.publication.metadata.title ?? "PagePilot",
                chapterTitle: highlight.locator.title ?? self.navigator.currentLocation?.title
            ))
        }

        highlightContextMenu = presentHighlightPopover(menuView, sourceRect: sourceRect)
    }

    func presentHighlightNoteEditor(
        for highlightID: Highlight.Id,
        quotedText: String,
        initialNote: String = "",
        initialColor: HighlightColor = .yellow
    ) {
        let editor = HighlightNoteEditor(
            highlightID: highlightID,
            quotedText: quotedText,
            initialNote: initialNote,
            initialColor: initialColor,
            onColorChange: { [weak self] in self?.updateHighlight(highlightID, withColor: $0) },
            onSave: { [weak self] text in
                self?.dismiss(animated: true)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.updateHighlightNote(highlightID, note: trimmed.isEmpty ? nil : trimmed)
            },
            onCancel: { [weak self] in self?.dismiss(animated: true) }
        )
        presentHostingSheet(editor, detents: [.medium(), .large()])
    }
}

extension Decoration {
    var highlightID: Highlight.Id { Highlight.Id(string: id)! }
}

extension VisualReaderViewController: VolumeKeyBehaviorProvider {
    var volumeKeyBehavior: VolumeKeyBehavior {
        (quickPositionJumpController?.isActive == true || ttsViewModel?.state.isPlaying == true) ? .controlVolume : .turnPage
    }
}

#if targetEnvironment(macCatalyst)
@MainActor
private final class MacScrollPageTurnController: NSObject, UIGestureRecognizerDelegate {
    private let canTurn: () -> Bool
    private let onTurn: (CGPoint) -> Void
    private let wheel = UIPanGestureRecognizer()
    private let trackpad = UIPanGestureRecognizer()
    private var trackpadSession = TrackpadPageTurnSession()
    private var lastWheelTurn: TimeInterval = 0

    init(view: UIView, canTurn: @escaping () -> Bool, onTurn: @escaping (CGPoint) -> Void) {
        self.canTurn = canTurn
        self.onTurn = onTurn
        super.init()
        wheel.allowedScrollTypesMask = .discrete
        trackpad.allowedScrollTypesMask = .continuous
        for gesture in [wheel, trackpad] {
            gesture.allowedTouchTypes = []
            gesture.delegate = self
            gesture.addTarget(self, action: #selector(handleScroll(_:)))
            view.addGestureRecognizer(gesture)
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { canTurn() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer !== wheel && otherGestureRecognizer !== trackpad
    }

    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: gesture.view)
        if gesture === trackpad {
            if let turn = trackpadSession.update(state: canTurn() ? gesture.state : .cancelled, translation: translation) { onTurn(turn) }
            return
        }
        guard [.began, .changed, .ended].contains(gesture.state), canTurn(), max(abs(translation.x), abs(translation.y)) >= 12 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWheelTurn >= 0.25 else { return }
        lastWheelTurn = now
        gesture.setTranslation(.zero, in: gesture.view)
        onTurn(translation)
    }
}
#endif

/// A continuous two-finger swipe may turn once, including its final displacement.
struct TrackpadPageTurnSession {
    private var isActive = false
    private var didTurn = false

    mutating func update(state: UIGestureRecognizer.State, translation: CGPoint) -> CGPoint? {
        switch state {
        case .began:
            isActive = true
            didTurn = false
        case .changed, .ended:
            break
        default:
            isActive = false
            return nil
        }
        defer { if state == .ended { isActive = false } }
        guard isActive, !didTurn, max(abs(translation.x), abs(translation.y)) >= 48 else { return nil }
        didTurn = true
        return translation
    }
}

// MARK: - Floating Reader Bottom Control Bar

@MainActor
final class ReaderBottomBarModel: ObservableObject {
    @Published var chapterTitle: String = ""
    @Published var positionText: String = ""
    @Published var percentageText: String = ""
    @Published var remainingTimeText: String = ""
    @Published var progress: Double = 0
    @Published var totalPositions: Int = 0
    @Published var currentPositionIndex: Int = 0
    @Published var supportsQuickTheme: Bool = false
    @Published var activePaperPreset: ReaderPaperPreset? = .morningPaper
    @Published var themeIconName: String = "sun.max"
    @Published var themeLabel: String = NSLocalizedString("reader_bar_theme", comment: "")
    @Published var supportsTTS: Bool = false
    @Published var isTTSPlaying: Bool = false
    @Published var isHandsFreeMode: Bool = false
    @Published var isAutoTurnActive: Bool = false
    @Published var supportsIntelligence: Bool = false
    @Published var isDarkChrome: Bool = false
}

struct ReaderBottomControlBar: View {
    @ObservedObject var model: ReaderBottomBarModel
    let onOutline: () -> Void
    let onAppearance: () -> Void
    let onSelectPaperPreset: (ReaderPaperPreset) -> Void
    let onTurnDevices: () -> Void
    let onToggleHandsFree: () -> Void
    let onToggleAutoTurn: () -> Void
    let onToggleTTS: () -> Void
    let onIntelligenceRecap: () -> Void
    let onIntelligenceSummary: () -> Void
    let onScrubPreview: (Int) -> Void
    let onScrubCommit: (Int) -> Void

    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var lastHapticIndex: Int = -1

    private func clampedIndex(for value: Double) -> Int {
        max(0, min(model.totalPositions - 1, Int(value.rounded())))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(model.chapterTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        HStack(spacing: 5) {
                            if !model.remainingTimeText.isEmpty {
                                Text(model.remainingTimeText).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            } else if !model.positionText.isEmpty {
                                Text(model.positionText).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                            }
                            if !model.percentageText.isEmpty {
                                Text(model.percentageText).font(.system(size: 12, weight: .bold)).foregroundStyle(AppColors.accentBlue)
                            }
                        }
                        .monospacedDigit()
                    }

                    if model.totalPositions > 1 {
                        Slider(
                            value: Binding(
                                get: { isScrubbing ? scrubValue : Double(model.currentPositionIndex) },
                                set: { newValue in
                                    scrubValue = newValue
                                    let idx = clampedIndex(for: newValue)
                                    if idx != lastHapticIndex {
                                        lastHapticIndex = idx
                                        UISelectionFeedbackGenerator().selectionChanged()
                                    }
                                    onScrubPreview(idx)
                                }
                            ),
                            in: 0...Double(max(1, model.totalPositions - 1)),
                            onEditingChanged: { editing in
                                if editing {
                                    isScrubbing = true
                                    scrubValue = Double(model.currentPositionIndex)
                                    lastHapticIndex = model.currentPositionIndex
                                } else {
                                    isScrubbing = false
                                    onScrubCommit(clampedIndex(for: scrubValue))
                                }
                            }
                        )
                        .tint(AppColors.accentBlue)
                    }
                }
                PageTurnDevicesButton(action: onTurnDevices)
            }

            if model.supportsQuickTheme {
                HStack(spacing: 6) {
                    ForEach(ReaderPaperPreset.allCases) { preset in
                        let isSelected = model.activePaperPreset == preset
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onSelectPaperPreset(preset)
                        } label: {
                            Text(preset.localizedTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .bold : .semibold))
                                .foregroundStyle(preset.swiftUITextColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(preset.swiftUIBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(isSelected ? AppColors.accentBlue : Color.primary.opacity(0.14), lineWidth: isSelected ? 1.8 : 0.6)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.45)

            HStack(spacing: 4) {
                barActionButton(icon: "list.bullet", title: NSLocalizedString("reader_bar_contents", comment: ""), isActive: false, action: onOutline)
                barActionButton(icon: "textformat.size", title: NSLocalizedString("reader_bar_appearance", comment: ""), isActive: false, action: onAppearance)
                barActionButton(icon: model.isHandsFreeMode ? "lock.fill" : "lock.open", title: NSLocalizedString("reader_bar_handsfree", comment: ""), isActive: model.isHandsFreeMode, accentColor: AppColors.accentTeal, action: onToggleHandsFree)
                barActionButton(icon: model.isAutoTurnActive ? "pause.circle.fill" : "play.circle", title: NSLocalizedString("reader_bar_auto_turn", comment: ""), isActive: model.isAutoTurnActive, accentColor: AppColors.accentTeal, action: onToggleAutoTurn)
                if model.supportsTTS {
                    barActionButton(icon: model.isTTSPlaying ? "waveform" : "headphones", title: NSLocalizedString("reader_bar_listen", comment: ""), isActive: model.isTTSPlaying, action: onToggleTTS)
                }
                if model.supportsIntelligence {
                    Menu {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onIntelligenceRecap()
                        } label: {
                            Label(NSLocalizedString("ai_recap_title", comment: ""), systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        }
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onIntelligenceSummary()
                        } label: {
                            Label(NSLocalizedString("ai_chapter_summary_title", comment: ""), systemImage: "text.document")
                        }
                    } label: {
                        barButtonLabel(icon: "sparkles", title: NSLocalizedString("ai_bar_short_label", comment: ""), iconStyle: AppColors.accentGradient, titleColor: .secondary)
                    }
                    .accessibilityLabel(NSLocalizedString("ai_badge_apple_intelligence", comment: ""))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(model.isDarkChrome ? .thickMaterial : .ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(model.isDarkChrome ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(model.isDarkChrome ? 0.42 : 0.14), radius: 22, y: 10)
        .environment(\.colorScheme, model.isDarkChrome ? .dark : .light)
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private func barActionButton(
        icon: String,
        title: String,
        isActive: Bool,
        accentColor: SwiftUI.Color = AppColors.accentBlue,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            barButtonLabel(icon: icon, title: title, iconStyle: isActive ? accentColor : .primary, titleColor: isActive ? accentColor : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func barButtonLabel<S: ShapeStyle>(icon: String, title: String, iconStyle: S, titleColor: SwiftUI.Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(iconStyle)
                .frame(height: 22)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
