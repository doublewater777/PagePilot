import AVFoundation
import MediaPlayer
import UIKit

enum VolumeKeyBehavior { case turnPage, controlVolume }

enum VolumeKeyMapping: String, CaseIterable, Identifiable {
    case downForwardUpBackward = "down_forward_up_backward"
    case upForwardDownBackward = "up_forward_down_backward"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .downForwardUpBackward: return NSLocalizedString("settings_volume_key_down_forward", comment: "")
        case .upForwardDownBackward: return NSLocalizedString("settings_volume_key_up_forward", comment: "")
        }
    }
}

protocol VolumeKeyBehaviorProvider: AnyObject {
    var volumeKeyBehavior: VolumeKeyBehavior { get }
    @MainActor var volumeKeyIsActiveInWindow: Bool { get }
}

extension VolumeKeyBehaviorProvider {
    @MainActor
    var volumeKeyIsActiveInWindow: Bool {
        if let vc = self as? UIViewController {
            let hasModal = vc.presentedViewController != nil || vc.navigationController?.presentedViewController != nil
            return vc.viewIfLoaded?.window?.isKeyWindow == true && !hasModal
        }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains(where: \.isKeyWindow)
    }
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
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var audioObservers: [NSObjectProtocol] = []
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

    private override init() { super.init() }

    private var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.volumeKeyEnabledKey) }

    @MainActor
    func register(_ provider: VolumeKeyBehaviorProvider) {
        behaviorProvider = provider
        installLifecycleObserversIfNeeded()
        reconcileObservingState()
    }

    @MainActor
    func refresh(for provider: VolumeKeyBehaviorProvider) {
        guard behaviorProvider === provider else { return }
        reconcileObservingState()
        guard isObserving else { return }
        reactivateObservation()
    }

    @MainActor
    func unregister(_ provider: VolumeKeyBehaviorProvider) {
        guard behaviorProvider === provider else { return }
        behaviorProvider = nil
        onTurn = nil
        removeObservers(&lifecycleObservers)
        stopObserving(restoreOriginalVolume: true)
    }

    // MARK: - Lifecycle & Notification Helpers

    private func observe(
        _ name: Notification.Name,
        object: Any? = nil,
        into bag: inout [NSObjectProtocol],
        action: @escaping @MainActor (VolumeKeyService) -> Void
    ) {
        bag.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                action(self)
            }
        })
    }

    private func removeObservers(_ bag: inout [NSObjectProtocol]) {
        bag.forEach(NotificationCenter.default.removeObserver)
        bag.removeAll()
    }

    @MainActor
    private func installLifecycleObserversIfNeeded() {
        guard !PagePilotReaderHost.isMac, lifecycleObservers.isEmpty else { return }
        observe(UserDefaults.didChangeNotification, into: &lifecycleObservers) { service in
            if service.isEnabled != service.isObserving { service.reconcileObservingState() }
        }
        observe(UIApplication.didBecomeActiveNotification, into: &lifecycleObservers) { service in
            guard service.isObserving, service.behaviorProvider != nil else { return }
            service.reactivateObservation()
        }
    }

    @MainActor
    private func reactivateObservation() {
        _ = ensureVolumeViewAttached()
        configureAndActivateAudioSessionIfNeeded(AVAudioSession.sharedInstance())
        scheduleInitialRailCheckIfNeeded()
    }

    @MainActor
    private func reconcileObservingState() {
        guard !PagePilotReaderHost.isMac, behaviorProvider != nil, isEnabled else {
            stopObserving(restoreOriginalVolume: true)
            return
        }
        startObservingIfNeeded()
    }

    // MARK: - Setup & Teardown

    @MainActor
    private func startObservingIfNeeded() {
        guard !PagePilotReaderHost.isMac, !isObserving else { return }
        _ = ensureVolumeViewAttached()

        let session = AVAudioSession.sharedInstance()
        isObserving = true
        savedOriginalVolume = session.isOtherAudioPlaying ? nil : session.outputVolume
        didModifySystemVolume = false
        audioSessionGeneration += 1
        resetSignal(session)

        observe(AVAudioSession.routeChangeNotification, object: session, into: &audioObservers) { service in
            guard service.isObserving else { return }
            service.resetForCurrentRoute(session)
        }
        audioObservers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] notification in
            let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor [weak self] in
                guard let self, self.isObserving, let type else { return }
                switch type {
                case .began:
                    self.cancelPendingWorkItems()
                    self.signal.cancelRestore()
                case .ended:
                    self.configureAndActivateAudioSessionIfNeeded(session)
                    self.scheduleInitialRailCheckIfNeeded()
                @unknown default: break
                }
            }
        })
        observe(AVAudioSession.mediaServicesWereResetNotification, object: session, into: &audioObservers) { service in
            guard service.isObserving else { return }
            service.stopObserving(restoreOriginalVolume: false)
            service.reconcileObservingState()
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
        removeObservers(&audioObservers)

        let shouldDeactivateSession = behaviorProvider?.volumeKeyBehavior != .controlVolume
        let volumeToRestore = (restoreOriginalVolume && didModifySystemVolume) ? savedOriginalVolume : nil
        savedOriginalVolume = nil
        didModifySystemVolume = false

        let (detachedHost, detachedSlider) = (volumeHostView, volumeSlider)
        volumeHostView = nil
        volumeView = nil
        volumeSlider = nil
        isObserving = false

        if let target = volumeToRestore, !session.isOtherAudioPlaying,
           abs(session.outputVolume - target) >= 0.01,
           let slider = detachedSlider, slider.window != nil {
            slider.setValue(target, animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { detachedHost?.removeFromSuperview() }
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

    @MainActor
    private func resetForCurrentRoute(_ session: AVAudioSession) {
        cancelPendingWorkItems()
        savedOriginalVolume = session.isOtherAudioPlaying ? nil : session.outputVolume
        didModifySystemVolume = false
        resetSignal(session)
        scheduleInitialRailCheckIfNeeded()
    }

    // MARK: - Hidden MPVolumeView Management

    @MainActor
    private func preferredWindow() -> UIWindow? {
        if let providerWindow = (behaviorProvider as? UIViewController)?.viewIfLoaded?.window { return providerWindow }
        let scene = DuoLayoutPolicy.activeWindowScene()
        return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first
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

        if let host = volumeHostView, let window, host.superview !== window { window.addSubview(host) }
        volumeView?.layoutIfNeeded()
        if volumeSlider == nil || volumeSlider?.window == nil { volumeSlider = findVolumeSlider(in: volumeView) }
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
            resetForCurrentRoute(session)
            return
        }

        let state = currentState()
        let intercept = VolumeKeyDecisionPolicy.shouldIntercept(state)
        let now = ProcessInfo.processInfo.systemUptime

        guard intercept else {
            cancelPendingWorkItems()
            savedOriginalVolume = nil
            didModifySystemVolume = false
            _ = signal.receive(value, intercept: false, now: now)
            return
        }
        guard let delta = signal.receive(value, intercept: true, now: now) else { return }

        railRecenterWorkItem?.cancel()
        railRecenterWorkItem = nil
        if !state.isOtherAudioPlaying { didModifySystemVolume = true }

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

    private func centerTarget(for slider: UISlider, requested: Float) -> Float {
        abs(slider.value - requested) < 0.01 ? VolumeKeySignal.alternateCenterLevel : requested
    }

    @MainActor
    private func scheduleSliderRestore(to requestedTarget: Float, isRecenter: Bool, delay: TimeInterval, allowRetryIfSliderStale: Bool) {
        restoreWorkItem?.cancel()
        let generation = signalGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isObserving, self.signalGeneration == generation else { return }
            self.restoreWorkItem = nil
            guard VolumeKeyDecisionPolicy.shouldIntercept(self.currentState()) else { return }

            let liveVolume = AVAudioSession.sharedInstance().outputVolume
            if isRecenter && !VolumeKeySignal.needsRailRecenter(for: liveVolume) { return }
            guard let slider = self.ensureVolumeViewAttached(), slider.window != nil else { return }

            let target = isRecenter ? self.centerTarget(for: slider, requested: requestedTarget) : requestedTarget
            guard abs(liveVolume - target) >= VolumeKeySignal.epsilon else {
                self.signal.cancelRestore()
                return
            }
            if !isRecenter && abs(slider.value - target) < VolumeKeySignal.epsilon {
                if allowRetryIfSliderStale {
                    self.scheduleSliderRestore(to: target, isRecenter: false, delay: Self.musicRestoreRetryDelay, allowRetryIfSliderStale: false)
                }
                return
            }

            self.signal.beginRestore(to: target, isRecenter: isRecenter, at: ProcessInfo.processInfo.systemUptime)
            if isRecenter { self.didModifySystemVolume = true }
            slider.setValue(target, animated: false)
        }
        restoreWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @MainActor
    private func scheduleInitialRailCheckIfNeeded() {
        railRecenterWorkItem?.cancel()
        let generation = signalGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isObserving, self.signalGeneration == generation else { return }
            self.railRecenterWorkItem = nil

            let state = self.currentState()
            guard VolumeKeyDecisionPolicy.shouldIntercept(state), !state.isOtherAudioPlaying else { return }
            let liveVolume = AVAudioSession.sharedInstance().outputVolume
            guard VolumeKeySignal.needsRailRecenter(for: liveVolume),
                  let slider = self.ensureVolumeViewAttached(), slider.window != nil else { return }

            let target = self.centerTarget(for: slider, requested: VolumeKeySignal.centerLevel)
            if self.savedOriginalVolume == nil { self.savedOriginalVolume = liveVolume }
            self.didModifySystemVolume = true
            self.signal.sync(level: liveVolume)
            self.signal.beginRestore(to: target, isRecenter: true, at: ProcessInfo.processInfo.systemUptime)
            slider.setValue(target, animated: false)
        }
        railRecenterWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.initialRailCheckDelay, execute: item)
    }

    #if DEBUG
    @MainActor
    func handleDebugDeepLink(_ url: URL) -> Bool {
        guard url.scheme == "pagepilot", url.host == "debug-volume",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        if let resetRaw = items.first(where: { $0.name == "reset" })?.value, let level = Float(resetRaw) {
            cancelPendingWorkItems()
            signal.sync(level: level)
            return true
        }
        guard let rawValue = items.first(where: { $0.name == "value" })?.value, let value = Float(rawValue) else { return false }
        var state = currentState()
        if items.first(where: { $0.name == "otherAudio" })?.value == "1" {
            state = VolumeKeyState(
                isEnabled: state.isEnabled, isKeyWindow: state.isKeyWindow, isOtherAudioPlaying: true,
                providerBehavior: state.providerBehavior, headphonePlaybackAllowed: true,
                hasHeadphoneOutput: true, hasCarOutput: state.hasCarOutput
            )
        }
        let intercept = VolumeKeyDecisionPolicy.shouldIntercept(state)
        guard let delta = signal.receive(value, intercept: intercept, now: ProcessInfo.processInfo.systemUptime) else { return true }
        if let target = signal.recommendedRestoreTarget(isOtherAudioPlaying: state.isOtherAudioPlaying) {
            let isRecenter = !state.isOtherAudioPlaying
            DispatchQueue.main.asyncAfter(deadline: .now() + (isRecenter ? Self.recenterDelay : Self.musicRestoreDelay)) { [weak self] in
                guard let self else { return }
                self.signal.beginRestore(to: target, isRecenter: isRecenter, at: ProcessInfo.processInfo.systemUptime)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                    guard let self, let leaked = self.signal.receive(target + 0.012, intercept: true, now: ProcessInfo.processInfo.systemUptime) else { return }
                    self.onTurn?(VolumeKeyDecisionPolicy.direction(for: leaked, mapping: Self.currentVolumeKeyMapping))
                }
            }
        }
        onTurn?(VolumeKeyDecisionPolicy.direction(for: delta, mapping: Self.currentVolumeKeyMapping))
        return true
    }
    #endif

    @MainActor
    private func currentState() -> VolumeKeyState {
        let provider = behaviorProvider
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        return VolumeKeyState(
            isEnabled: isEnabled,
            isKeyWindow: provider?.volumeKeyIsActiveInWindow == true && UIApplication.shared.applicationState == .active,
            isOtherAudioPlaying: session.isOtherAudioPlaying,
            providerBehavior: provider?.volumeKeyBehavior ?? .controlVolume,
            headphonePlaybackAllowed: UserDefaults.standard.bool(forKey: Self.headphonePlaybackKey),
            hasHeadphoneOutput: outputs.contains { VolumeKeyAudioRoute.isExternalAudio($0.portType) },
            hasCarOutput: outputs.contains { $0.portType == .carAudio }
        )
    }

    // MARK: - AVAudioSession Activation

    @MainActor
    private func configureAndActivateAudioSessionIfNeeded(_ session: AVAudioSession) {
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
            .flatMap(VolumeKeyMapping.init(rawValue:)) ?? Self.defaultVolumeKeyMapping
    }
}
