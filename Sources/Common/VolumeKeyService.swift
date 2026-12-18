import AVFoundation
import MediaPlayer
import UIKit

enum VolumeKeyBehavior {
    case turnPage
    case controlVolume
}

enum VolumeKeyMapping: String, CaseIterable, Identifiable {
    case downForwardUpBackward = "down_forward_up_backward"
    case upForwardDownBackward = "up_forward_down_backward"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .downForwardUpBackward:
            return NSLocalizedString("settings_volume_key_down_forward", comment: "")
        case .upForwardDownBackward:
            return NSLocalizedString("settings_volume_key_up_forward", comment: "")
        }
    }
}

protocol VolumeKeyBehaviorProvider: AnyObject {
    var volumeKeyBehavior: VolumeKeyBehavior { get }
}

enum VolumeKeyAudioRoute {
    static func isBluetooth(_ port: AVAudioSession.Port) -> Bool {
        [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(port)
    }

    static func isExternalAudio(_ port: AVAudioSession.Port) -> Bool {
        isBluetooth(port) || port == .headphones || port == .usbAudio
    }
}

final class VolumeKeyService: NSObject {
    static let shared = VolumeKeyService()

    weak var behaviorProvider: VolumeKeyBehaviorProvider?
    var onTurn: ((VolumeKeyAction) -> Void)?

    private var volumeHostView: UIView?
    private var volumeView: MPVolumeView?
    private var volumeSlider: UISlider?
    private var signal = VolumeKeySignal(level: 0.5)
    private var signalGeneration = 0
    private var volumeObservation: NSKeyValueObservation?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var didBecomeActiveObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var restoreWorkItem: DispatchWorkItem?
    private var railRecenterWorkItem: DispatchWorkItem?
    private var savedOriginalVolume: Float?
    private var didModifySystemVolume = false
    private var outputIDs: [String] = []
    private var isObserving = false
    private var audioSessionGeneration = 0

    static let volumeKeyEnabledKey = "volume_key_turn_page"
    static let headphonePlaybackKey = "volume_key_headphone_playback"
    static let volumeKeyMappingKey = "volume_key_mapping"
    static let defaultVolumeKeyMapping: VolumeKeyMapping = .downForwardUpBackward

    private static let recenterDelay: TimeInterval = 0.25
    private static let musicRestoreDelay: TimeInterval = 0.15
    private static let musicRestoreRetryDelay: TimeInterval = 0.12
    private static let initialRailCheckDelay: TimeInterval = 0.08

    private override init() {
        super.init()
    }

    private var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.volumeKeyEnabledKey)
    }

    @MainActor
    func register(_ provider: VolumeKeyBehaviorProvider) {
        behaviorProvider = provider
        installLifecycleObserversIfNeeded()
        reconcileObservingState()
    }

    /// Re-attaches the hidden volume view once the reader's window is live (e.g. `viewDidAppear`,
    /// `readingWindowDidActivate`, or when TTS stops) and re-activates the audio session if needed.
    @MainActor
    func refresh(for provider: VolumeKeyBehaviorProvider) {
        guard behaviorProvider === provider else { return }
        reconcileObservingState()
        guard isObserving else { return }
        _ = ensureVolumeViewAttached()
        let session = AVAudioSession.sharedInstance()
        configureAndActivateAudioSessionIfNeeded(session)
        scheduleInitialRailCheckIfNeeded()
    }

    @MainActor
    func unregister(_ provider: VolumeKeyBehaviorProvider) {
        guard behaviorProvider === provider else { return }
        behaviorProvider = nil
        onTurn = nil
        removeLifecycleObservers()
        stopObserving(restoreOriginalVolume: true)
    }

    // MARK: - Lifecycle Observers

    @MainActor
    private func installLifecycleObserversIfNeeded() {
        guard !PagePilotReaderHost.isMac else { return }
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isEnabled != self.isObserving else { return }
                    self.reconcileObservingState()
                }
            }
        }
        if didBecomeActiveObserver == nil {
            didBecomeActiveObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleAppDidBecomeActive()
                }
            }
        }
    }

    private func removeLifecycleObservers() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        if let didBecomeActiveObserver { NotificationCenter.default.removeObserver(didBecomeActiveObserver) }
        didBecomeActiveObserver = nil
    }

    @MainActor
    private func reconcileObservingState() {
        guard !PagePilotReaderHost.isMac, behaviorProvider != nil else {
            stopObserving(restoreOriginalVolume: true)
            return
        }
        if isEnabled {
            startObservingIfNeeded()
        } else {
            stopObserving(restoreOriginalVolume: true)
        }
    }

    @MainActor
    private func handleAppDidBecomeActive() {
        guard isObserving, behaviorProvider != nil else { return }
        _ = ensureVolumeViewAttached()
        let session = AVAudioSession.sharedInstance()
        configureAndActivateAudioSessionIfNeeded(session)
        scheduleInitialRailCheckIfNeeded()
    }

    // MARK: - Setup & Teardown

    @MainActor
    private func startObservingIfNeeded() {
        guard !PagePilotReaderHost.isMac else { return }
        guard !isObserving else { return }

        _ = ensureVolumeViewAttached()

        let session = AVAudioSession.sharedInstance()
        isObserving = true
        savedOriginalVolume = session.isOtherAudioPlaying ? nil : session.outputVolume
        didModifySystemVolume = false
        audioSessionGeneration += 1
        resetSignal(session)

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isObserving else { return }
                self.cancelPendingWorkItems()
                self.savedOriginalVolume = session.isOtherAudioPlaying ? nil : session.outputVolume
                self.didModifySystemVolume = false
                self.resetSignal(session)
                self.scheduleInitialRailCheckIfNeeded()
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor [weak self] in
                guard let self, self.isObserving, let type else { return }
                switch type {
                case .began:
                    self.cancelPendingWorkItems()
                    self.signal.cancelRestore()
                case .ended:
                    self.configureAndActivateAudioSessionIfNeeded(session)
                    self.scheduleInitialRailCheckIfNeeded()
                @unknown default:
                    break
                }
            }
        }

        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isObserving else { return }
                self.stopObserving(restoreOriginalVolume: false)
                self.reconcileObservingState()
            }
        }

        configureAndActivateAudioSessionIfNeeded(session)
        scheduleInitialRailCheckIfNeeded()
    }

    @MainActor
    private func stopObserving(restoreOriginalVolume: Bool) {
        guard isObserving else { return }
        cancelPendingWorkItems()

        let session = AVAudioSession.sharedInstance()
        volumeObservation = nil
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        if let mediaResetObserver { NotificationCenter.default.removeObserver(mediaResetObserver) }
        mediaResetObserver = nil

        let shouldDeactivateSession = behaviorProvider?.volumeKeyBehavior != .controlVolume
        let volumeToRestore = (restoreOriginalVolume && didModifySystemVolume) ? savedOriginalVolume : nil
        savedOriginalVolume = nil
        didModifySystemVolume = false

        let detachedHost = volumeHostView
        let detachedSlider = volumeSlider
        volumeHostView = nil
        volumeView = nil
        volumeSlider = nil
        isObserving = false

        if let target = volumeToRestore,
           !session.isOtherAudioPlaying,
           abs(session.outputVolume - target) >= 0.01,
           let slider = detachedSlider,
           slider.window != nil {
            slider.setValue(target, animated: false)
            // Keep the detached volume view mounted briefly so restoring the pre-reading volume hides the HUD.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                detachedHost?.removeFromSuperview()
            }
        } else {
            detachedHost?.removeFromSuperview()
        }

        if shouldDeactivateSession {
            audioSessionGeneration += 1
            deactivateAudioSession(session)
        }
    }

    private func cancelPendingWorkItems() {
        restoreWorkItem?.cancel()
        restoreWorkItem = nil
        railRecenterWorkItem?.cancel()
        railRecenterWorkItem = nil
    }

    // MARK: - Hidden MPVolumeView Management

    @MainActor
    private func preferredWindow() -> UIWindow? {
        if let providerWindow = (behaviorProvider as? UIViewController)?.viewIfLoaded?.window {
            return providerWindow
        }
        return DuoLayoutPolicy.activeWindowScene()?.windows.first(where: { $0.isKeyWindow })
            ?? DuoLayoutPolicy.activeWindowScene()?.windows.first
    }

    @MainActor
    private func ensureVolumeViewAttached() -> UISlider? {
        guard !PagePilotReaderHost.isMac else { return nil }
        let window = preferredWindow()

        if volumeHostView == nil || volumeView == nil {
            let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            host.clipsToBounds = true
            host.alpha = 0.01
            host.isUserInteractionEnabled = false
            host.isAccessibilityElement = false
            host.accessibilityElementsHidden = true

            let vv = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 160, height: 44))
            vv.isHidden = false
            vv.alpha = 1.0
            vv.isUserInteractionEnabled = false
            host.addSubview(vv)

            volumeHostView = host
            volumeView = vv
        }

        if let host = volumeHostView, let window, host.superview !== window {
            window.addSubview(host)
        }
        volumeView?.layoutIfNeeded()

        if volumeSlider == nil || volumeSlider?.window == nil {
            volumeSlider = findVolumeSlider(in: volumeView)
        }
        return volumeSlider
    }

    private func findVolumeSlider(in view: UIView?) -> UISlider? {
        guard let view else { return nil }
        for subview in view.subviews {
            if let slider = subview as? UISlider { return slider }
            if let nested = findVolumeSlider(in: subview) { return nested }
        }
        return nil
    }

    // MARK: - Signal Observation & Restoration

    @MainActor
    private func resetSignal(_ session: AVAudioSession) {
        volumeObservation = nil
        signal = VolumeKeySignal(level: session.outputVolume)
        outputIDs = session.currentRoute.outputs.map(\.uid)
        signalGeneration += 1
        let generation = signalGeneration
        volumeObservation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            DispatchQueue.main.async {
                guard let self, self.isObserving, self.signalGeneration == generation else { return }
                self.handleVolume(value)
            }
        }
    }

    @MainActor
    private func handleVolume(_ value: Float) {
        let session = AVAudioSession.sharedInstance()
        guard outputIDs == session.currentRoute.outputs.map(\.uid) else {
            cancelPendingWorkItems()
            savedOriginalVolume = session.isOtherAudioPlaying ? nil : session.outputVolume
            didModifySystemVolume = false
            resetSignal(session)
            scheduleInitialRailCheckIfNeeded()
            return
        }

        let state = currentState()
        let intercept = VolumeKeyDecisionPolicy.shouldIntercept(state)
        let now = ProcessInfo.processInfo.systemUptime

        if !intercept {
            cancelPendingWorkItems()
            savedOriginalVolume = nil
            didModifySystemVolume = false
            _ = signal.receive(value, intercept: false, now: now)
            return
        }

        guard let delta = signal.receive(value, intercept: true, now: now) else {
            return
        }

        railRecenterWorkItem?.cancel()
        railRecenterWorkItem = nil

        if !state.isOtherAudioPlaying {
            didModifySystemVolume = true
        }

        // In silent reading, `recommendedRestoreTarget` is nil across the entire middle band
        // (0.125 ..< 0.875) — ZERO slider writes, ZERO bounce-back!
        // Only when hitting a rail (<= 0.125 or >= 0.875), or during headphone music playback,
        // do we schedule a single clean slider write.
        if let target = signal.recommendedRestoreTarget(isOtherAudioPlaying: state.isOtherAudioPlaying) {
            scheduleSliderRestore(
                to: target,
                isRecenter: !state.isOtherAudioPlaying,
                delay: state.isOtherAudioPlaying ? Self.musicRestoreDelay : Self.recenterDelay,
                allowRetryIfSliderStale: state.isOtherAudioPlaying
            )
        } else {
            restoreWorkItem?.cancel()
            restoreWorkItem = nil
        }

        onTurn?(VolumeKeyDecisionPolicy.direction(for: delta, mapping: Self.currentVolumeKeyMapping))
    }

    @MainActor
    private func scheduleSliderRestore(
        to requestedTarget: Float,
        isRecenter: Bool,
        delay: TimeInterval,
        allowRetryIfSliderStale: Bool
    ) {
        restoreWorkItem?.cancel()
        let generation = signalGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isObserving, self.signalGeneration == generation else { return }
            self.restoreWorkItem = nil

            let session = AVAudioSession.sharedInstance()
            let state = self.currentState()
            guard VolumeKeyDecisionPolicy.shouldIntercept(state) else { return }

            let liveVolume = session.outputVolume
            if isRecenter && !VolumeKeySignal.needsRailRecenter(for: liveVolume) {
                return
            }
            guard let slider = self.ensureVolumeViewAttached(), slider.window != nil else { return }

            var target = requestedTarget
            if isRecenter && abs(slider.value - target) < 0.01 {
                // If an uninitialized MPVolumeSlider happens to hold 0.50, pick the adjacent midpoint 0.4375
                // so a single clean `setValue` is guaranteed to commit without double-setting the slider.
                target = VolumeKeySignal.alternateCenterLevel
            }

            guard abs(liveVolume - target) >= VolumeKeySignal.epsilon else {
                self.signal.cancelRestore()
                return
            }

            if !isRecenter && abs(slider.value - target) < VolumeKeySignal.epsilon {
                // MPVolumeSlider hasn't synced the hardware press yet; wait briefly instead of double-writing.
                if allowRetryIfSliderStale {
                    self.scheduleSliderRestore(
                        to: target,
                        isRecenter: false,
                        delay: Self.musicRestoreRetryDelay,
                        allowRetryIfSliderStale: false
                    )
                }
                return
            }

            let now = ProcessInfo.processInfo.systemUptime
            self.signal.beginRestore(to: target, isRecenter: isRecenter, at: now)
            if isRecenter {
                self.didModifySystemVolume = true
            }
            slider.setValue(target, animated: false)
        }
        restoreWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Re-centers volume to `0.50` once on reader entry/resume if the user's phone is pinned at
    /// `0%` / `100%` (or within the rail), so both Volume Up and Volume Down immediately work.
    @MainActor
    private func scheduleInitialRailCheckIfNeeded() {
        railRecenterWorkItem?.cancel()
        let generation = signalGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isObserving, self.signalGeneration == generation else { return }
            self.railRecenterWorkItem = nil

            let session = AVAudioSession.sharedInstance()
            let state = self.currentState()
            guard VolumeKeyDecisionPolicy.shouldIntercept(state),
                  !state.isOtherAudioPlaying else { return }

            let liveVolume = session.outputVolume
            guard VolumeKeySignal.needsRailRecenter(for: liveVolume) else { return }
            guard let slider = self.ensureVolumeViewAttached(), slider.window != nil else { return }

            let target: Float = abs(slider.value - VolumeKeySignal.centerLevel) < 0.01
                ? VolumeKeySignal.alternateCenterLevel
                : VolumeKeySignal.centerLevel

            if self.savedOriginalVolume == nil {
                self.savedOriginalVolume = liveVolume
            }
            self.didModifySystemVolume = true
            self.signal.sync(level: liveVolume)
            let now = ProcessInfo.processInfo.systemUptime
            self.signal.beginRestore(to: target, isRecenter: true, at: now)
            slider.setValue(target, animated: false)
        }
        railRecenterWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.initialRailCheckDelay, execute: item)
    }

    #if DEBUG
    /// Debug-only simulator verification hook (never compiled into Release/TestFlight builds).
    /// Drives the exact live `VolumeKeySignal` + `onTurn` + reader pipeline without hardware buttons.
    @MainActor
    func handleDebugDeepLink(_ url: URL) -> Bool {
        guard url.scheme == "pagepilot", url.host == "debug-volume",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return false
        }
        if let resetRaw = items.first(where: { $0.name == "reset" })?.value,
           let level = Float(resetRaw) {
            cancelPendingWorkItems()
            signal.sync(level: level)
            return true
        }
        if let rawValue = items.first(where: { $0.name == "value" })?.value,
           let value = Float(rawValue) {
            let simulatedOtherAudio = items.first(where: { $0.name == "otherAudio" })?.value == "1"
            let now = ProcessInfo.processInfo.systemUptime
            var state = currentState()
            if simulatedOtherAudio {
                state = VolumeKeyState(
                    isEnabled: state.isEnabled,
                    isKeyWindow: state.isKeyWindow,
                    isOtherAudioPlaying: true,
                    providerBehavior: state.providerBehavior,
                    headphonePlaybackAllowed: true,
                    hasHeadphoneOutput: true,
                    hasCarOutput: state.hasCarOutput
                )
            }
            let intercept = VolumeKeyDecisionPolicy.shouldIntercept(state)
            guard let delta = signal.receive(value, intercept: intercept, now: now) else {
                return true
            }
            if let target = signal.recommendedRestoreTarget(isOtherAudioPlaying: state.isOtherAudioPlaying) {
                let isRecenter = !state.isOtherAudioPlaying
                let delay: TimeInterval = isRecenter ? Self.recenterDelay : Self.musicRestoreDelay
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    let t = ProcessInfo.processInfo.systemUptime
                    self.signal.beginRestore(to: target, isRecenter: isRecenter, at: t)
                    // Simulate a slow (0.45s) slightly quantized (+0.012) iOS mediaserverd restore echo.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                        guard let self else { return }
                        let echoTime = ProcessInfo.processInfo.systemUptime
                        if let leaked = self.signal.receive(target + 0.012, intercept: true, now: echoTime) {
                            self.onTurn?(VolumeKeyDecisionPolicy.direction(for: leaked, mapping: Self.currentVolumeKeyMapping))
                        }
                    }
                }
            }
            onTurn?(VolumeKeyDecisionPolicy.direction(for: delta, mapping: Self.currentVolumeKeyMapping))
            return true
        }
        return false
    }
    #endif

    /// Captures the live gate inputs for `VolumeKeyDecisionPolicy` from
    /// UserDefaults, the audio session, and the registered provider's window.
    @MainActor
    private func currentState() -> VolumeKeyState {
        let provider = behaviorProvider
        let vc = provider as? UIViewController
        let hasPresentedModal = (vc?.presentedViewController != nil)
            || (vc?.navigationController?.presentedViewController != nil)
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        return VolumeKeyState(
            isEnabled: isEnabled,
            isKeyWindow: vc?.viewIfLoaded?.window?.isKeyWindow == true
                && !hasPresentedModal
                && UIApplication.shared.applicationState == .active,
            isOtherAudioPlaying: session.isOtherAudioPlaying,
            providerBehavior: provider?.volumeKeyBehavior ?? .controlVolume,
            headphonePlaybackAllowed: UserDefaults.standard.bool(forKey: Self.headphonePlaybackKey),
            hasHeadphoneOutput: outputs.contains { VolumeKeyAudioRoute.isExternalAudio($0.portType) },
            hasCarOutput: outputs.contains { $0.portType == .carAudio }
        )
    }

    // MARK: - AVAudioSession Activation

    /// iOS 27 treats synchronous `setActive` on the main thread as a hang risk.
    /// A later `register` can overlap an in-flight `deactivate`, so the completion
    /// re-activates only when this service is still observing a newer session.
    @MainActor
    private func configureAndActivateAudioSessionIfNeeded(_ session: AVAudioSession) {
        // Never fight an active TTS / audio playback session category.
        guard behaviorProvider?.volumeKeyBehavior == .turnPage else { return }
        try? session.setCategory(.playback, mode: .spokenAudio, options: .mixWithOthers)
        activateAudioSession(session)
    }

    @MainActor
    private func activateAudioSession(_ session: AVAudioSession) {
        audioSessionGeneration += 1
        let generation = audioSessionGeneration
        if #available(iOS 27.0, *) {
            session.activate(options: []) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, self.isObserving, self.audioSessionGeneration == generation else { return }
                    self.resetSignal(session)
                    self.scheduleInitialRailCheckIfNeeded()
                }
            }
        } else {
            try? session.setActive(true)
            resetSignal(session)
        }
    }

    private func deactivateAudioSession(_ session: AVAudioSession) {
        let generation = audioSessionGeneration
        if #available(iOS 27.0, *) {
            session.deactivate(options: []) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, self.isObserving, self.audioSessionGeneration != generation else { return }
                    self.configureAndActivateAudioSessionIfNeeded(session)
                }
            }
        } else {
            try? session.setActive(false)
        }
    }

    static var currentVolumeKeyMapping: VolumeKeyMapping {
        UserDefaults.standard.string(forKey: Self.volumeKeyMappingKey)
            .flatMap(VolumeKeyMapping.init(rawValue:))
            ?? Self.defaultVolumeKeyMapping
    }
}
