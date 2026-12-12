//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Combine
import CoreMotion
import Foundation
import MediaPlayer
import UIKit

// MARK: - AirPods Head Motion (CMHeadphoneMotionManager)

enum HeadMotionAxis: String, CaseIterable, Identifiable {
    /// Turn head right = Next page, turn head left = Previous page.
    case yawTurn
    /// Nod down = Next page, tilt up = Previous page.
    case pitchNod

    var id: String { rawValue }
}

enum HeadMotionSensitivity: String, CaseIterable, Identifiable {
    case gentle
    case standard
    case firm

    var id: String { rawValue }

    var thresholdDegrees: Double {
        switch self {
        case .gentle: return 3.0    // ~3 deg (ultra-responsive micro-shift, new default)
        case .standard: return 8.0  // ~8 deg (comfortable slight turn)
        case .firm: return 15.0     // ~15 deg (commute / anti-accidental)
        }
    }

    var thresholdRadians: Double {
        thresholdDegrees * .pi / 180.0
    }

    var cooldownSeconds: TimeInterval {
        Self.cooldownSeconds(forThresholdDegrees: thresholdDegrees)
    }

    static func cooldownSeconds(forThresholdDegrees degrees: Double) -> TimeInterval {
        if degrees <= 5.0 { return 0.42 }
        if degrees <= 10.0 { return 0.52 }
        return 0.70
    }
}

enum HeadMotionVerticalAction: String, CaseIterable, Identifiable {
    /// Disabled by default to prevent accidental triggers until opted in.
    case off
    /// Add or remove a bookmark on the current page.
    case toggleBookmark
    /// Start or pause TTS read-aloud.
    case toggleTTS
    /// Cycle through curated paper themes (Morning / Sepia / E-Ink / Midnight).
    case cyclePaperTheme
    /// Jump to the next chapter.
    case nextChapter

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .off: return "nosign"
        case .toggleBookmark: return "bookmark.fill"
        case .toggleTTS: return "speaker.wave.2.fill"
        case .cyclePaperTheme: return "paintpalette.fill"
        case .nextChapter: return "forward.end.fill"
        }
    }

    var resolvedAction: HeadphoneResolvedAction? {
        switch self {
        case .off: return nil
        case .toggleBookmark: return .toggleBookmark
        case .toggleTTS: return .toggleTTS
        case .cyclePaperTheme: return .cyclePaperTheme
        case .nextChapter: return .nextChapter
        }
    }
}

enum HeadMotionGesture: Equatable {
    case pageTurn(PageCommand)
    case nodDown
    case tiltUp
}

/// Pure, unit-testable dual-axis IMU gesture state machine with slow-drift posture adaptation,
/// cross-axis dominance isolation, and return-to-neutral hysteresis (eliminates return-bounce double triggers).
struct HeadMotionGestureDetector {
    enum State: Equatable {
        case armed
        case waitingReturn(triggered: HeadMotionGesture)
    }

    struct SampleOutput: Equatable {
        let relativeYawDegrees: Double
        let relativePitchDegrees: Double
        let triggeredGesture: HeadMotionGesture?

        /// Convenience accessor when a primary page turn fired.
        var triggeredCommand: PageCommand? {
            if case let .pageTurn(cmd) = triggeredGesture {
                return cmd
            }
            return nil
        }
    }

    private(set) var state: State = .armed
    private(set) var neutralYaw: Double?
    private(set) var neutralPitch: Double?
    private var lastTriggerTimestamp: TimeInterval = -1000

    mutating func recenter() {
        neutralYaw = nil
        neutralPitch = nil
        state = .armed
    }

    mutating func process(
        yaw: Double,
        pitch: Double,
        angularSpeed: Double,
        timestamp: TimeInterval,
        axis: HeadMotionAxis,
        sensitivity: HeadMotionSensitivity,
        enableNodDown: Bool = false,
        enableTiltUp: Bool = false,
        thresholdRadiansOverride: Double? = nil,
        cooldownOverride: TimeInterval? = nil
    ) -> SampleOutput {
        guard yaw.isFinite, pitch.isFinite, angularSpeed.isFinite else {
            return SampleOutput(relativeYawDegrees: 0, relativePitchDegrees: 0, triggeredGesture: nil)
        }

        if neutralYaw == nil || neutralPitch == nil {
            neutralYaw = yaw
            neutralPitch = pitch
            return SampleOutput(relativeYawDegrees: 0, relativePitchDegrees: 0, triggeredGesture: nil)
        }

        var baseYaw = neutralYaw!
        var basePitch = neutralPitch!
        let deltaYaw = Self.wrappedAngleDelta(yaw - baseYaw)
        let deltaPitch = Self.wrappedAngleDelta(pitch - basePitch)

        let threshold = max(0.035, thresholdRadiansOverride ?? sensitivity.thresholdRadians)
        let verticalThreshold = axis == .yawTurn ? max(threshold, 0.12) : threshold
        let returnThreshold = threshold * 0.45
        let cooldown = cooldownOverride ?? sensitivity.cooldownSeconds

        // Slowly adapt neutral posture only when head is genuinely still & armed
        // so even relaxed, slight intentional head turns keep 100% of their angle.
        if case .armed = state, angularSpeed < 0.12, abs(deltaYaw) < threshold * 0.65, abs(deltaPitch) < threshold * 0.65 {
            let alpha = 0.06
            baseYaw = Self.wrappedAngleDelta(baseYaw + deltaYaw * alpha)
            basePitch = Self.wrappedAngleDelta(basePitch + deltaPitch * alpha)
            neutralYaw = baseYaw
            neutralPitch = basePitch
        }

        // Apple AirPods frame: turning head right yields negative yaw; nodding chin down yields negative pitch.
        let rightTurnDelta = -deltaYaw
        let nodDownDelta = -deltaPitch

        var gesture: HeadMotionGesture?
        switch state {
        case .armed:
            let cooldownElapsed = (timestamp - lastTriggerTimestamp) >= cooldown
            if cooldownElapsed {
                switch axis {
                case .yawTurn:
                    let yawDominates = abs(deltaYaw) >= abs(deltaPitch) * 1.25
                    let pitchDominates = abs(deltaPitch) >= abs(deltaYaw) * 1.35

                    if yawDominates && rightTurnDelta >= threshold {
                        gesture = .pageTurn(.next)
                    } else if yawDominates && rightTurnDelta <= -threshold {
                        gesture = .pageTurn(.prev)
                    } else if enableNodDown && pitchDominates && nodDownDelta >= verticalThreshold {
                        gesture = .nodDown
                    } else if enableTiltUp && pitchDominates && nodDownDelta <= -verticalThreshold {
                        gesture = .tiltUp
                    }

                case .pitchNod:
                    let pitchDominates = abs(deltaPitch) >= abs(deltaYaw) * 1.25
                    if pitchDominates && nodDownDelta >= threshold {
                        gesture = .pageTurn(.next)
                    } else if pitchDominates && nodDownDelta <= -threshold {
                        gesture = .pageTurn(.prev)
                    }
                }

                if let triggered = gesture {
                    lastTriggerTimestamp = timestamp
                    state = .waitingReturn(triggered: triggered)
                }
            }

        case .waitingReturn(let triggered):
            let activeReturnDelta: Double
            switch triggered {
            case .pageTurn:
                activeReturnDelta = (axis == .yawTurn) ? abs(rightTurnDelta) : abs(nodDownDelta)
            case .nodDown, .tiltUp:
                activeReturnDelta = abs(nodDownDelta)
            }
            if activeReturnDelta <= returnThreshold {
                state = .armed
            }
        }

        return SampleOutput(
            relativeYawDegrees: deltaYaw * 180.0 / .pi,
            relativePitchDegrees: deltaPitch * 180.0 / .pi,
            triggeredGesture: gesture
        )
    }

    static func wrappedAngleDelta(_ raw: Double) -> Double {
        var value = raw
        while value > .pi { value -= 2 * .pi }
        while value < -.pi { value += 2 * .pi }
        return value
    }
}

// MARK: - Optional Headphone Stem Button Mapping (Reading-Only)

/// User-selectable mapping from AirPods / Bluetooth headphone button presses to reading actions.
enum HeadphoneGestureMapping: String, CaseIterable, Identifiable {
    /// System-consistent default: 1× = Next, 2× (⏭) = Next, 3× (⏮) = Prev.
    case systemConsistent
    /// Ergonomic single-hand preset: 1× = Next, 2× (⏭) = Prev, 3× (⏮) = Prev.
    case singlePressNext
    /// Reading-assistant preset: 1× = Toggle Read-Aloud TTS (local reader) / Next, 2× = Next, 3× = Prev.
    case trackSkip

    var id: String { rawValue }
}

enum HeadphoneButtonEvent: String, Equatable {
    case singlePress
    case doublePress
    case triplePress
}

enum HeadphoneResolvedAction: Equatable {
    case turn(PageCommand)
    case toggleBookmark
    case toggleTTS
    case cyclePaperTheme
    case nextChapter
}

enum HeadphoneRemoteDestination: Equatable {
    case localReader
    case nearbyDevice
    case none
}

/// User-selectable control scope for AirPods head-motion & button reading remote.
enum HeadphoneTargetPreference: String, CaseIterable, Equatable {
    /// Automatically controls local reader whenever a book is open on this device;
    /// otherwise relays to a selected nearby iPad / Mac.
    case auto = "auto"
    /// Always controls only this device's reader (never relays to nearby iPad / Mac).
    case localOnly = "local_only"
    /// Always controls the selected nearby iPad / Mac reader.
    case nearbyDevice = "nearby_device"
}

struct LocalReaderHeadphoneHandlers {
    let onPageTurn: (PageCommand) -> Void
    let onToggleBookmark: () -> Bool?
    let onToggleTTS: () -> Bool?
    let onCyclePaperTheme: () -> String?
    let onNextChapter: () -> Bool
}

enum HeadphoneRemoteDisplayState: Equatable {
    case disabled
    case waitingForHeadphones
    case ready(deviceName: String)
    case yieldedToAudio
}

enum HeadphoneEarconKind {
    case next
    case prev
    case fail
}

/// Pure, unit-testable mapping, routing, and PCM audio synthesis helpers (strictly scoped to reading).
enum HeadphoneRemotePolicy {
    static func resolveAction(
        for event: HeadphoneButtonEvent,
        mapping: HeadphoneGestureMapping,
        destination: HeadphoneRemoteDestination
    ) -> HeadphoneResolvedAction {
        switch mapping {
        case .systemConsistent:
            switch event {
            case .singlePress, .doublePress:
                return .turn(.next)
            case .triplePress:
                return .turn(.prev)
            }
        case .singlePressNext:
            switch event {
            case .singlePress:
                return .turn(.next)
            case .doublePress, .triplePress:
                return .turn(.prev)
            }
        case .trackSkip:
            switch event {
            case .singlePress:
                return destination == .localReader ? .toggleTTS : .turn(.next)
            case .doublePress:
                return .turn(.next)
            case .triplePress:
                return .turn(.prev)
            }
        }
    }

    static func resolveDestination(
        isPhoneControlVisible: Bool,
        phoneControlDestination: PhoneControlDestination,
        isLocalReaderReady: Bool,
        hasNearbyDevice: Bool,
        targetPreference: HeadphoneTargetPreference = .auto
    ) -> HeadphoneRemoteDestination {
        switch targetPreference {
        case .localOnly:
            return isLocalReaderReady ? .localReader : .none
        case .nearbyDevice:
            return hasNearbyDevice ? .nearbyDevice : .none
        case .auto:
            if isPhoneControlVisible && phoneControlDestination == .nearbyDevice && hasNearbyDevice {
                return .nearbyDevice
            }
            if isLocalReaderReady {
                return .localReader
            }
            if hasNearbyDevice {
                return .nearbyDevice
            }
            return .none
        }
    }

    /// Generates a tiny 1-second 8kHz 16-bit mono silent WAV buffer in memory.
    static func makeSilentWAVData(durationSeconds: Int = 1, sampleRate: Int = 8000) -> Data {
        let clampedDuration = max(1, durationSeconds)
        let samples = [Int16](repeating: 0, count: sampleRate * clampedDuration)
        return encodeMonoPCM16WAV(samples: samples, sampleRate: sampleRate)
    }

    /// Generates a subtle, soft earcon cue (<90ms) so locked-screen headphone triggers give audio confirmation.
    static func makeEarconWAVData(kind: HeadphoneEarconKind, sampleRate: Int = 16000) -> Data {
        var samples: [Int16] = []
        func appendTone(freq: Double, durationMs: Int, gain: Double) {
            let count = max(1, sampleRate * durationMs / 1000)
            for i in 0..<count {
                let t = Double(i) / Double(sampleRate)
                let env = sin(.pi * Double(i) / Double(count))
                let val = sin(2.0 * .pi * freq * t) * env * gain
                samples.append(Int16(max(-32767, min(32767, val * 32767.0))))
            }
        }
        func appendSilence(durationMs: Int) {
            samples.append(contentsOf: repeatElement(0, count: max(1, sampleRate * durationMs / 1000)))
        }

        switch kind {
        case .next:
            appendTone(freq: 880, durationMs: 42, gain: 0.16)
        case .prev:
            appendTone(freq: 660, durationMs: 32, gain: 0.14)
            appendSilence(durationMs: 28)
            appendTone(freq: 520, durationMs: 36, gain: 0.14)
        case .fail:
            appendTone(freq: 240, durationMs: 75, gain: 0.18)
        }
        return encodeMonoPCM16WAV(samples: samples, sampleRate: sampleRate)
    }

    private static func encodeMonoPCM16WAV(samples: [Int16], sampleRate: Int) -> Data {
        let bitsPerSample: UInt16 = 16
        let numChannels: UInt16 = 1
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample / 8))
        let blockAlign = UInt16(numChannels * (bitsPerSample / 8))
        let dataSize = UInt32(samples.count * Int(blockAlign))
        let chunkSize = UInt32(36) + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: "RIFF".utf8)
        appendLE(chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(numChannels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(dataSize)
        for s in samples {
            appendLE(s)
        }
        return data
    }
}

extension Notification.Name {
    static let headphonePageTurnDidFire = Notification.Name("pagepilot.headphonePageTurnDidFire")
}

/// Unified AirPods Head Motion (`CMHeadphoneMotionManager`) + optional Headphone Button Remote.
/// Strictly focused on reading: local Reader (iPhone / iPad) and nearby iPad / Mac reader relay.
final class HeadphoneRemoteService: NSObject, ObservableObject, CMHeadphoneMotionManagerDelegate {
    static let shared = HeadphoneRemoteService()

    static let headMotionEnabledKey = "pagepilot.headphone_motion.enabled"
    static let headMotionAxisKey = "pagepilot.headphone_motion.axis"
    static let headMotionSensitivityKey = "pagepilot.headphone_motion.sensitivity"
    static let headMotionThresholdDegreesKey = "pagepilot.headphone_motion.threshold_degrees"
    static let defaultHeadMotionThresholdDegrees: Double = 3.0
    static let headMotionThresholdRange: ClosedRange<Double> = 3.0...25.0
    static let nodDownActionKey = "pagepilot.headphone_motion.nod_down_action"
    static let tiltUpActionKey = "pagepilot.headphone_motion.tilt_up_action"
    static let enabledKey = "pagepilot.headphone_remote.enabled"
    static let mappingKey = "pagepilot.headphone_remote.mapping"
    static let targetPreferenceKey = "pagepilot.headphone_remote.target_preference"

    /// Primary zero-hands reading control: AirPods Pro / Max / 3 / 4 head turns & optional vertical reading gestures.
    @Published var isHeadMotionEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isHeadMotionEnabled, forKey: Self.headMotionEnabledKey)
            reconcileAllSessions()
        }
    }

    @Published var headMotionAxis: HeadMotionAxis {
        didSet {
            UserDefaults.standard.set(headMotionAxis.rawValue, forKey: Self.headMotionAxisKey)
            syncMotionConfigToQueue()
            recenterHeadMotion()
        }
    }

    @Published var headMotionSensitivity: HeadMotionSensitivity {
        didSet {
            UserDefaults.standard.set(headMotionSensitivity.rawValue, forKey: Self.headMotionSensitivityKey)
            if abs(headMotionThresholdDegrees - headMotionSensitivity.thresholdDegrees) > 0.1 {
                headMotionThresholdDegrees = headMotionSensitivity.thresholdDegrees
            } else {
                syncMotionConfigToQueue()
            }
        }
    }

    /// Fine-grained user-adjustable trigger angle in degrees (default: 3° for effortless micro-turns).
    @Published var headMotionThresholdDegrees: Double {
        didSet {
            let clamped = min(
                Self.headMotionThresholdRange.upperBound,
                max(Self.headMotionThresholdRange.lowerBound, headMotionThresholdDegrees.rounded())
            )
            if clamped != headMotionThresholdDegrees {
                headMotionThresholdDegrees = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.headMotionThresholdDegreesKey)
            syncMotionConfigToQueue()
        }
    }

    /// Optional vertical reading action when nodding chin down (default: `.off`).
    @Published var nodDownAction: HeadMotionVerticalAction {
        didSet {
            UserDefaults.standard.set(nodDownAction.rawValue, forKey: Self.nodDownActionKey)
            syncMotionConfigToQueue()
        }
    }

    /// Optional vertical reading action when tilting chin up (default: `.off`).
    @Published var tiltUpAction: HeadMotionVerticalAction {
        didSet {
            UserDefaults.standard.set(tiltUpAction.rawValue, forKey: Self.tiltUpActionKey)
            syncMotionConfigToQueue()
        }
    }

    /// Optional secondary control: AirPods / Bluetooth headphone stem buttons via MPRemoteCommandCenter.
    @Published var isButtonRemoteEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isButtonRemoteEnabled, forKey: Self.enabledKey)
            reconcileAllSessions()
        }
    }

    /// Alias kept for quick top-bar toggle semantics (toggles primary Head Motion if off, or turns off active modes).
    var isAnyHeadphoneModeEnabled: Bool {
        isHeadMotionEnabled || isButtonRemoteEnabled
    }

    @Published var mapping: HeadphoneGestureMapping {
        didSet {
            UserDefaults.standard.set(mapping.rawValue, forKey: Self.mappingKey)
        }
    }

    @Published var targetPreference: HeadphoneTargetPreference {
        didSet {
            UserDefaults.standard.set(targetPreference.rawValue, forKey: Self.targetPreferenceKey)
            reconcileAllSessions()
            updateNowPlayingMetadataIfActive()
        }
    }

    @Published private(set) var isHeadMotionAvailable: Bool = false
    @Published private(set) var isHeadMotionConnected: Bool = false
    @Published private(set) var isHeadMotionActive: Bool = false
    @Published private(set) var hasReceivedLiveMotionSample: Bool = false
    @Published private(set) var isMotionAuthorizationDenied: Bool = false
    @Published private(set) var liveHeadYawDegrees: Double = 0
    @Published private(set) var liveHeadPitchDegrees: Double = 0

    @Published private(set) var isButtonSessionActive: Bool = false
    @Published private(set) var connectedHeadphoneName: String?
    @Published private(set) var lastTriggeredSummary: String?
    @Published private(set) var isYieldedToAudio: Bool = false

    /// Context flags updated by PhoneControlView and VisualReaderViewController.
    var isPhoneControlVisible: Bool = false {
        didSet { reconcileAllSessions() }
    }

    var phoneControlDestination: PhoneControlDestination = .nearbyDevice {
        didSet {
            reconcileAllSessions()
            updateNowPlayingMetadataIfActive()
        }
    }

    var isLocalReaderVisible: Bool {
        activeLocalReaderOwnerID != nil
    }

    var displayState: HeadphoneRemoteDisplayState {
        if !isAnyHeadphoneModeEnabled {
            return .disabled
        }
        if isButtonRemoteEnabled && !isHeadMotionEnabled && isYieldedToAudio {
            return .yieldedToAudio
        }
        if let name = connectedHeadphoneName, !name.isEmpty {
            return .ready(deviceName: name)
        }
        if isHeadMotionConnected {
            return .ready(deviceName: "AirPods")
        }
        return .waitingForHeadphones
    }

    var activeDestination: HeadphoneRemoteDestination {
        HeadphoneRemotePolicy.resolveDestination(
            isPhoneControlVisible: isPhoneControlVisible,
            phoneControlDestination: phoneControlDestination,
            isLocalReaderReady: isLocalReaderVisible || WatchPageTurnService.shared.isReaderReady,
            hasNearbyDevice: PagePilotNearbySelectionStore.selectedTarget() != nil,
            targetPreference: targetPreference
        )
    }

    // Local reader owner-scoped registration (safe for multi-window iPad).
    private var activeLocalReaderOwnerID: UUID?
    private var localReaderHandlers: [UUID: LocalReaderHeadphoneHandlers] = [:]

    // CoreMotion head tracking
    private let motionManager = CMHeadphoneMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.pagepilot.headphone-motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()
    private struct MotionConfigSnapshot {
        var axis: HeadMotionAxis
        var sensitivity: HeadMotionSensitivity
        var thresholdRadians: Double
        var cooldownSeconds: TimeInterval
        var enableNodDown: Bool
        var enableTiltUp: Bool
    }

    private var gestureDetector = HeadMotionGestureDetector()
    private var motionConfigSnapshot = MotionConfigSnapshot(
        axis: .yawTurn,
        sensitivity: .gentle,
        thresholdRadians: HeadphoneRemoteService.defaultHeadMotionThresholdDegrees * .pi / 180.0,
        cooldownSeconds: HeadMotionSensitivity.cooldownSeconds(forThresholdDegrees: HeadphoneRemoteService.defaultHeadMotionThresholdDegrees),
        enableNodDown: false,
        enableTiltUp: false
    )
    private var activeMotionSessionToken: UUID = UUID()
    private var isMonitoringConnectionStatus: Bool = false
    private var headMotionPreviewCount: Int = 0

    // Optional button remote (AVAudioSession + Now Playing)
    private var activeAudioPlaybackHoldCount: Int = 0
    private var silentPlayer: AVAudioPlayer?
    private var earconPlayer: AVAudioPlayer?
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var idleDeactivationTimer: Timer?
    private let idleTimeoutSeconds: TimeInterval = 600 // 10 minutes auto-release

    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var lastCommandTimestamp: Date = .distantPast
    private let commandDebounceInterval: TimeInterval = 0.22
    private var cachedArtworkImage: UIImage?

    private override init() {
        let savedMotion = UserDefaults.standard.bool(forKey: Self.headMotionEnabledKey)
        let savedAxis = UserDefaults.standard.string(forKey: Self.headMotionAxisKey)
            .flatMap(HeadMotionAxis.init(rawValue:)) ?? .yawTurn
        let savedThresholdDegrees: Double
        let savedSens: HeadMotionSensitivity
        if UserDefaults.standard.object(forKey: Self.headMotionThresholdDegreesKey) != nil {
            let raw = UserDefaults.standard.double(forKey: Self.headMotionThresholdDegreesKey)
            savedThresholdDegrees = min(
                Self.headMotionThresholdRange.upperBound,
                max(Self.headMotionThresholdRange.lowerBound, raw.rounded())
            )
            savedSens = UserDefaults.standard.string(forKey: Self.headMotionSensitivityKey)
                .flatMap(HeadMotionSensitivity.init(rawValue:)) ?? .gentle
        } else {
            savedThresholdDegrees = Self.defaultHeadMotionThresholdDegrees
            savedSens = .gentle
        }
        let savedNodDown = UserDefaults.standard.string(forKey: Self.nodDownActionKey)
            .flatMap(HeadMotionVerticalAction.init(rawValue:)) ?? .off
        let savedTiltUp = UserDefaults.standard.string(forKey: Self.tiltUpActionKey)
            .flatMap(HeadMotionVerticalAction.init(rawValue:)) ?? .off
        let savedButton = UserDefaults.standard.bool(forKey: Self.enabledKey)
        let savedMapping = UserDefaults.standard.string(forKey: Self.mappingKey)
            .flatMap(HeadphoneGestureMapping.init(rawValue:)) ?? .systemConsistent
        let savedTargetPref = UserDefaults.standard.string(forKey: Self.targetPreferenceKey)
            .flatMap(HeadphoneTargetPreference.init(rawValue:)) ?? .auto

        self.isHeadMotionEnabled = savedMotion
        self.headMotionAxis = savedAxis
        self.headMotionSensitivity = savedSens
        self.headMotionThresholdDegrees = savedThresholdDegrees
        self.nodDownAction = savedNodDown
        self.tiltUpAction = savedTiltUp
        self.isButtonRemoteEnabled = savedButton
        self.mapping = savedMapping
        self.targetPreference = savedTargetPref
        self.isHeadMotionAvailable = motionManager.isDeviceMotionAvailable
        super.init()

        self.motionManager.delegate = self
        self.cachedArtworkImage = Self.loadAppArtworkImage()
        self.syncMotionConfigToQueue()
        refreshConnectedHeadphoneName()
        observeSystemAndRemoteState()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        idleDeactivationTimer?.invalidate()
        stopHeadMotionTracking()
        if #available(iOS 18.0, *), isMonitoringConnectionStatus {
            motionManager.stopConnectionStatusUpdates()
            isMonitoringConnectionStatus = false
        }
        deactivateButtonSession(notifyOthers: false)
    }

    private func syncMotionConfigToQueue() {
        let degrees = headMotionThresholdDegrees
        let snapshot = MotionConfigSnapshot(
            axis: headMotionAxis,
            sensitivity: headMotionSensitivity,
            thresholdRadians: degrees * .pi / 180.0,
            cooldownSeconds: HeadMotionSensitivity.cooldownSeconds(forThresholdDegrees: degrees),
            enableNodDown: headMotionAxis == .yawTurn && nodDownAction != .off,
            enableTiltUp: headMotionAxis == .yawTurn && tiltUpAction != .off
        )
        motionQueue.addOperation { [weak self] in
            self?.motionConfigSnapshot = snapshot
        }
    }

    // MARK: - Local Reader Registration (Multi-Window Safe)

    func registerLocalReader(ownerID: UUID, handlers: LocalReaderHeadphoneHandlers) {
        let apply = {
            self.localReaderHandlers[ownerID] = handlers
            self.activeLocalReaderOwnerID = ownerID
            self.reconcileAllSessions()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func unregisterLocalReader(ownerID: UUID) {
        let apply = {
            self.localReaderHandlers.removeValue(forKey: ownerID)
            if self.activeLocalReaderOwnerID == ownerID {
                self.activeLocalReaderOwnerID = self.localReaderHandlers.keys.first
            }
            self.reconcileAllSessions()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    // MARK: - Synchronous Audio Playback Yield (TTS / Audiobook)

    /// Must be called BEFORE TTS or Audiobook configures AVAudioSession / Now Playing.
    /// Executes synchronously on the main thread to prevent async clearing of the new player's metadata.
    func beginAudioPlaybackYield() {
        let apply = {
            self.activeAudioPlaybackHoldCount += 1
            self.isYieldedToAudio = true
            if self.isButtonSessionActive {
                self.deactivateButtonSession(notifyOthers: false)
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.sync(execute: apply) }
    }

    func endAudioPlaybackYield() {
        let apply = {
            self.activeAudioPlaybackHoldCount = max(0, self.activeAudioPlaybackHoldCount - 1)
            self.isYieldedToAudio = self.activeAudioPlaybackHoldCount > 0
            self.reconcileAllSessions()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func beginHeadMotionPreview() {
        let apply = {
            self.headMotionPreviewCount += 1
            self.reconcileAllSessions()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func endHeadMotionPreview() {
        let apply = {
            self.headMotionPreviewCount = max(0, self.headMotionPreviewCount - 1)
            self.reconcileAllSessions()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    func recenterHeadMotion() {
        motionQueue.addOperation { [weak self] in
            self?.gestureDetector.recenter()
        }
        DispatchQueue.main.async {
            self.liveHeadYawDegrees = 0
            self.liveHeadPitchDegrees = 0
        }
    }

    /// Re-evaluates both AirPods Head Motion (no audio hijack) and optional Button Remote sessions.
    func reconcileAllSessions() {
        let apply = {
            self.refreshConnectedHeadphoneName()
            self.isHeadMotionAvailable = self.motionManager.isDeviceMotionAvailable
            let authStatus = CMHeadphoneMotionManager.authorizationStatus()
            self.isMotionAuthorizationDenied = (authStatus == .denied || authStatus == .restricted)

            let hasActiveContext = self.hasActiveControllableContext()

            // 1. AirPods Head Motion (CMHeadphoneMotionManager — zero audio session impact!)
            // Monitor connection status on iOS 18+ whenever enabled or in calibration preview so
            // putting AirPods in AFTER opening the screen immediately wakes live tracking.
            let wantsConnectionUpdates = self.isHeadMotionEnabled || self.headMotionPreviewCount > 0
            if #available(iOS 18.0, *) {
                if wantsConnectionUpdates && !self.motionManager.isConnectionStatusActive {
                    self.motionManager.startConnectionStatusUpdates()
                    self.isMonitoringConnectionStatus = true
                } else if !wantsConnectionUpdates && self.motionManager.isConnectionStatusActive {
                    self.motionManager.stopConnectionStatusUpdates()
                    self.isMonitoringConnectionStatus = false
                }
            }

            // Also stays active while user is calibrating/testing inside Settings or Page-Turn Guide.
            let shouldTrackMotion = self.isHeadMotionEnabled && (hasActiveContext || self.headMotionPreviewCount > 0)
            if shouldTrackMotion {
                if !self.isHeadMotionActive {
                    self.startHeadMotionTracking()
                }
            } else if self.isHeadMotionActive {
                self.stopHeadMotionTracking()
            }

            // 2. Optional Button Remote (MPRemoteCommandCenter + silent audio)
            let shouldRunButtonSession = self.isButtonRemoteEnabled
                && self.activeAudioPlaybackHoldCount == 0
                && hasActiveContext
            if shouldRunButtonSession {
                if !self.isButtonSessionActive {
                    self.activateButtonSession()
                } else {
                    self.updateNowPlayingMetadataIfActive()
                }
            } else if self.isButtonSessionActive {
                self.deactivateButtonSession(notifyOthers: self.activeAudioPlaybackHoldCount == 0)
            }
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    // MARK: - Trigger Entry Points (Hardware + Interactive Test)

    /// Fires a head-motion turn directly (used by live AirPods IMU detector and simulator gesture test).
    @discardableResult
    func triggerHeadMotionCommand(_ command: PageCommand, source: String = "head_motion") -> String {
        triggerHeadMotionGesture(.pageTurn(command), source: source)
    }

    /// Fires any dual-axis reading gesture (page turn, nod-down, or tilt-up reading action).
    @discardableResult
    func triggerHeadMotionGesture(_ gesture: HeadMotionGesture, source: String = "head_motion") -> String {
        assertMainOrDispatchSync {
            let destination = self.activeDestination
            guard destination != .none else {
                let msg = NSLocalizedString("headphone_remote_test_no_target", comment: "")
                self.lastTriggeredSummary = msg
                return msg
            }
            switch gesture {
            case .pageTurn(let command):
                return self.executeTurn(command, destination: destination, source: source, playEarcon: false)
            case .nodDown:
                guard let action = self.nodDownAction.resolvedAction else { return "" }
                return self.executeReadingAction(action, destination: destination, source: source, playEarcon: false)
            case .tiltUp:
                guard let action = self.tiltUpAction.resolvedAction else { return "" }
                return self.executeReadingAction(action, destination: destination, source: source, playEarcon: false)
            }
        }
    }

    /// Fires a specific reading action directly (used by interactive Settings test buttons).
    @discardableResult
    func triggerReadingAction(_ action: HeadMotionVerticalAction, source: String = "head_motion_test") -> String {
        assertMainOrDispatchSync {
            guard let resolved = action.resolvedAction else { return "" }
            let destination = self.activeDestination
            guard destination != .none else {
                let msg = NSLocalizedString("headphone_remote_test_no_target", comment: "")
                self.lastTriggeredSummary = msg
                return msg
            }
            return self.executeReadingAction(resolved, destination: destination, source: source, playEarcon: false)
        }
    }

    /// Dispatches a headphone stem button press (used by MPRemoteCommandCenter and interactive test).
    @discardableResult
    func handleButtonEvent(_ event: HeadphoneButtonEvent, source: String = "headphone_button") -> String {
        assertMainOrDispatchSync {
            let now = Date()
            if source == "headphone_button", now.timeIntervalSince(self.lastCommandTimestamp) < self.commandDebounceInterval {
                return self.lastTriggeredSummary ?? ""
            }
            self.lastCommandTimestamp = now
            self.resetIdleDeactivationTimer()

            let destination = self.activeDestination
            guard destination != .none else {
                self.playEarcon(.fail)
                let msg = NSLocalizedString("headphone_remote_test_no_target", comment: "")
                self.lastTriggeredSummary = msg
                return msg
            }

            let resolvedAction = HeadphoneRemotePolicy.resolveAction(
                for: event,
                mapping: self.mapping,
                destination: destination
            )

            return self.executeReadingAction(resolvedAction, destination: destination, source: source, playEarcon: self.isButtonSessionActive)
        }
    }

    // MARK: - CMHeadphoneMotionManager

    private func startHeadMotionTracking() {
        guard motionManager.isDeviceMotionAvailable else {
            isHeadMotionActive = false
            hasReceivedLiveMotionSample = false
            return
        }
        let sessionToken = UUID()
        activeMotionSessionToken = sessionToken
        hasReceivedLiveMotionSample = false
        syncMotionConfigToQueue()
        recenterHeadMotion()

        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                let authStatus = CMHeadphoneMotionManager.authorizationStatus()
                DispatchQueue.main.async {
                    guard self.activeMotionSessionToken == sessionToken else { return }
                    self.isMotionAuthorizationDenied = (authStatus == .denied || authStatus == .restricted)
                    self.stopHeadMotionTracking()
                    print("HeadphoneRemoteService: CMHeadphoneMotionManager error: \(error.localizedDescription)")
                }
                return
            }
            guard let motion else { return }
            let yaw = motion.attitude.yaw
            let pitch = motion.attitude.pitch
            let r = motion.rotationRate
            let angularSpeed = sqrt(r.x * r.x + r.y * r.y + r.z * r.z)
            let config = self.motionConfigSnapshot
            let output = self.gestureDetector.process(
                yaw: yaw,
                pitch: pitch,
                angularSpeed: angularSpeed,
                timestamp: motion.timestamp,
                axis: config.axis,
                sensitivity: config.sensitivity,
                enableNodDown: config.enableNodDown,
                enableTiltUp: config.enableTiltUp,
                thresholdRadiansOverride: config.thresholdRadians,
                cooldownOverride: config.cooldownSeconds
            )

            DispatchQueue.main.async {
                guard self.activeMotionSessionToken == sessionToken, self.isHeadMotionActive else { return }
                self.isHeadMotionConnected = true
                self.hasReceivedLiveMotionSample = true
                self.isMotionAuthorizationDenied = false
                self.liveHeadYawDegrees = output.relativeYawDegrees
                self.liveHeadPitchDegrees = output.relativePitchDegrees
                if let gesture = output.triggeredGesture {
                    let isCalibrationOnly = self.headMotionPreviewCount > 0 && !self.isLocalReaderVisible && !self.isPhoneControlVisible
                    if isCalibrationOnly {
                        // Tactile confirmation during calibration preview — never routes to saved remote devices.
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } else {
                        _ = self.triggerHeadMotionGesture(gesture, source: "airpods_head_motion")
                    }
                }
            }
        }
        isHeadMotionActive = true
    }

    private func stopHeadMotionTracking() {
        activeMotionSessionToken = UUID()
        motionManager.stopDeviceMotionUpdates()
        isHeadMotionActive = false
        hasReceivedLiveMotionSample = false
        liveHeadYawDegrees = 0
        liveHeadPitchDegrees = 0
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async {
            self.isHeadMotionConnected = true
            self.refreshConnectedHeadphoneName()
            self.reconcileAllSessions()
        }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async {
            self.isHeadMotionConnected = false
            self.hasReceivedLiveMotionSample = false
            self.liveHeadYawDegrees = 0
            self.liveHeadPitchDegrees = 0
            self.refreshConnectedHeadphoneName()
        }
    }

    // MARK: - Destination Execution (Reading-Only)

    private func executeReadingAction(
        _ action: HeadphoneResolvedAction,
        destination: HeadphoneRemoteDestination,
        source: String,
        playEarcon shouldPlayEarcon: Bool
    ) -> String {
        switch action {
        case .turn(let command):
            return executeTurn(command, destination: destination, source: source, playEarcon: shouldPlayEarcon)

        case .toggleBookmark, .toggleTTS, .cyclePaperTheme, .nextChapter:
            guard destination == .localReader,
                  let ownerID = activeLocalReaderOwnerID,
                  let handlers = localReaderHandlers[ownerID] else {
                if shouldPlayEarcon { playEarcon(.fail) }
                let msg = NSLocalizedString("headphone_reading_action_local_only", comment: "")
                self.lastTriggeredSummary = msg
                return msg
            }

            let summary: String
            let actionName: String
            switch action {
            case .toggleBookmark:
                actionName = "toggle_bookmark"
                if let added = handlers.onToggleBookmark() {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    if shouldPlayEarcon { playEarcon(added ? .next : .prev) }
                    summary = added
                        ? NSLocalizedString("headphone_action_bookmark_added", comment: "")
                        : NSLocalizedString("headphone_action_bookmark_removed", comment: "")
                } else {
                    if shouldPlayEarcon { playEarcon(.fail) }
                    summary = NSLocalizedString("headphone_reading_action_unavailable", comment: "")
                }

            case .toggleTTS:
                actionName = "toggle_tts"
                if let started = handlers.onToggleTTS() {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    summary = started
                        ? NSLocalizedString("headphone_action_tts_started", comment: "")
                        : NSLocalizedString("headphone_action_tts_paused", comment: "")
                } else {
                    if shouldPlayEarcon { playEarcon(.fail) }
                    summary = NSLocalizedString("headphone_reading_action_unavailable", comment: "")
                }

            case .cyclePaperTheme:
                actionName = "cycle_paper_theme"
                if let themeTitle = handlers.onCyclePaperTheme() {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    if shouldPlayEarcon { playEarcon(.next) }
                    summary = String(format: NSLocalizedString("headphone_action_theme_switched_format", comment: ""), themeTitle)
                } else {
                    if shouldPlayEarcon { playEarcon(.fail) }
                    summary = NSLocalizedString("headphone_reading_action_unavailable", comment: "")
                }

            case .nextChapter:
                actionName = "next_chapter"
                if handlers.onNextChapter() {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    if shouldPlayEarcon { playEarcon(.next) }
                    summary = NSLocalizedString("headphone_action_next_chapter", comment: "")
                } else {
                    if shouldPlayEarcon { playEarcon(.fail) }
                    summary = NSLocalizedString("headphone_reading_action_unavailable", comment: "")
                }

            case .turn:
                return ""
            }

            self.lastTriggeredSummary = summary
            PostHogAnalytics.shared.capture("headphone_remote_action", properties: [
                "destination": "local_reader",
                "action": actionName,
                "source": source,
            ])
            return summary
        }
    }

    private func executeTurn(
        _ command: PageCommand,
        destination: HeadphoneRemoteDestination,
        source: String,
        playEarcon shouldPlayEarcon: Bool
    ) -> String {
        if destination == .nearbyDevice {
            let hasPro = ProPurchaseManager.shared.hasProAccess
            guard RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: hasPro) else {
                if shouldPlayEarcon { playEarcon(.fail) }
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                let msg = NSLocalizedString("page_turn_outcome_pro_required", comment: "")
                self.lastTriggeredSummary = msg
                return msg
            }
        }

        // Distinct tactile feedback: single crisp pulse for Next, double-tick for Prev.
        if command == .next {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if shouldPlayEarcon { playEarcon(.next) }
        } else {
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.impactOccurred()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                gen.impactOccurred()
            }
            if shouldPlayEarcon { playEarcon(.prev) }
        }

        let summary = command == .next
            ? NSLocalizedString("headphone_remote_toast_next", comment: "")
            : NSLocalizedString("headphone_remote_toast_prev", comment: "")
        self.lastTriggeredSummary = summary

        switch destination {
        case .localReader:
            if let ownerID = activeLocalReaderOwnerID, let handlers = localReaderHandlers[ownerID] {
                handlers.onPageTurn(command)
            } else if let navigator = WatchPageTurnService.shared.activeNavigator {
                Task { @MainActor in
                    _ = await PageTurnAnimator.turn(
                        navigator: navigator,
                        direction: command == .next ? .forward : .backward
                    )
                }
            }
            NotificationCenter.default.post(
                name: .headphonePageTurnDidFire,
                object: nil,
                userInfo: ["direction": command.rawValue, "destination": "local"]
            )
            PostHogAnalytics.shared.capture("headphone_remote_action", properties: [
                "destination": "local_reader",
                "direction": command.rawValue,
                "source": source,
            ])

        case .nearbyDevice:
            WatchPageTurnService.shared.sendPhoneControlCommand(command) { [weak self] snapshot in
                if snapshot.ok {
                    self?.updateNowPlayingMetadataIfActive()
                } else if shouldPlayEarcon {
                    self?.playEarcon(.fail)
                }
                PostHogAnalytics.shared.capture("headphone_remote_action", properties: [
                    "destination": "nearby_device",
                    "direction": command.rawValue,
                    "ok": snapshot.ok,
                    "source": source,
                ])
            }

        case .none:
            break
        }

        return summary
    }

    // MARK: - Optional Button Session (AVAudioSession + Now Playing)

    /// Only activate when an active reading session (local book or nearby iPad/Mac reader) is in use.
    private func hasActiveControllableContext() -> Bool {
        (isPhoneControlVisible && phoneControlDestination == .nearbyDevice)
            || isLocalReaderVisible
            || WatchPageTurnService.shared.isReaderReady
    }

    private func activateButtonSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("HeadphoneRemoteService: failed to activate AVAudioSession: \(error)")
            return
        }

        if silentPlayer == nil {
            let wavData = HeadphoneRemotePolicy.makeSilentWAVData(durationSeconds: 1)
            if let player = try? AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue) {
                player.numberOfLoops = -1
                player.volume = 1.0
                player.prepareToPlay()
                silentPlayer = player
            }
        }
        guard silentPlayer?.play() == true else {
            silentPlayer?.stop()
            silentPlayer = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }

        registerRemoteCommands()
        isButtonSessionActive = true
        resetIdleDeactivationTimer()
        updateNowPlayingMetadataIfActive()
    }

    private func deactivateButtonSession(notifyOthers: Bool) {
        idleDeactivationTimer?.invalidate()
        idleDeactivationTimer = nil
        unregisterRemoteCommands()
        silentPlayer?.stop()
        silentPlayer = nil
        earconPlayer?.stop()
        earconPlayer = nil
        if isButtonSessionActive {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            isButtonSessionActive = false
        }
        if notifyOthers {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func resetIdleDeactivationTimer() {
        idleDeactivationTimer?.invalidate()
        guard isButtonSessionActive else { return }
        idleDeactivationTimer = Timer.scheduledTimer(withTimeInterval: idleTimeoutSeconds, repeats: false) { [weak self] _ in
            guard let self, !self.isPhoneControlVisible, !self.isLocalReaderVisible else { return }
            self.deactivateButtonSession(notifyOthers: true)
        }
    }

    private func playEarcon(_ kind: HeadphoneEarconKind) {
        let data = HeadphoneRemotePolicy.makeEarconWAVData(kind: kind)
        if let player = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) {
            player.volume = 0.8
            player.play()
            earconPlayer = player
        }
    }

    private func registerRemoteCommands() {
        unregisterRemoteCommands()
        let rcc = MPRemoteCommandCenter.shared()

        let register: (MPRemoteCommand, @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) -> Void = { [weak self] cmd, block in
            cmd.isEnabled = true
            let token = cmd.addTarget(handler: block)
            self?.commandTargets.append((cmd, token))
        }

        register(rcc.togglePlayPauseCommand) { [weak self] _ in
            guard let self else { return .commandFailed }
            _ = self.handleButtonEvent(.singlePress, source: "headphone_button")
            return .success
        }
        register(rcc.playCommand) { [weak self] _ in
            guard let self else { return .commandFailed }
            _ = self.handleButtonEvent(.singlePress, source: "headphone_button")
            return .success
        }
        register(rcc.pauseCommand) { [weak self] _ in
            guard let self else { return .commandFailed }
            _ = self.handleButtonEvent(.singlePress, source: "headphone_button")
            return .success
        }
        register(rcc.nextTrackCommand) { [weak self] _ in
            guard let self else { return .commandFailed }
            _ = self.handleButtonEvent(.doublePress, source: "headphone_button")
            return .success
        }
        register(rcc.previousTrackCommand) { [weak self] _ in
            guard let self else { return .commandFailed }
            _ = self.handleButtonEvent(.triplePress, source: "headphone_button")
            return .success
        }
    }

    private func unregisterRemoteCommands() {
        for (cmd, token) in commandTargets {
            cmd.removeTarget(token)
        }
        commandTargets.removeAll()
    }

    private func updateNowPlayingMetadataIfActive() {
        guard isButtonSessionActive else { return }

        let destination = activeDestination
        let title: String
        let subtitle: String

        switch destination {
        case .localReader:
            let watch = WatchPageTurnService.shared
            title = watch.currentBookTitle.isEmpty ? "PagePilot" : watch.currentBookTitle
            let pct = Int((watch.currentBookProgress * 100).rounded())
            subtitle = "PagePilot · \(NSLocalizedString("headphone_remote_target_local", comment: "")) · \(pct)%"
        case .nearbyDevice:
            let name = PagePilotNearbySelectionStore.selectedTarget()?.name
                ?? NSLocalizedString("phone_control_mode_device", comment: "")
            title = name
            subtitle = "PagePilot · \(NSLocalizedString("headphone_remote_target_nearby", comment: ""))"
        case .none:
            title = "PagePilot"
            subtitle = NSLocalizedString("headphone_remote_title", comment: "")
        }

        // Deliberately omit duration/elapsed so Lock Screen doesn't show a fake ticking progress bar.
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: subtitle,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]

        if let image = cachedArtworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { [image] _ in
                image
            }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Observers

    private func observeSystemAndRemoteState() {
        let nc = NotificationCenter.default

        observers.append(nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshConnectedHeadphoneName()
            self?.reconcileAllSessions()
        })

        observers.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            if type == .ended {
                let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                if options.contains(.shouldResume) {
                    self.reconcileAllSessions()
                }
            }
        })

        observers.append(nc.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.reconcileAllSessions()
            if self.isButtonSessionActive {
                try? AVAudioSession.sharedInstance().setActive(true)
                self.silentPlayer?.play()
                self.updateNowPlayingMetadataIfActive()
            }
        })

        WatchPageTurnService.shared.$currentBookTitle
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateNowPlayingMetadataIfActive() }
            .store(in: &cancellables)
    }

    func refreshConnectedHeadphoneName() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let headphonePorts: Set<AVAudioSession.Port> = [
            .bluetoothA2DP,
            .bluetoothHFP,
            .bluetoothLE,
            .headphones,
            .usbAudio,
        ]
        let matched = outputs.first(where: { headphonePorts.contains($0.portType) })
        let name = matched?.portName.trimmingCharacters(in: .whitespacesAndNewlines)
        let update = {
            self.connectedHeadphoneName = (name?.isEmpty == false) ? name : nil
        }
        if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
    }

    private func assertMainOrDispatchSync<T>(_ block: () -> T) -> T {
        if Thread.isMainThread {
            return block()
        }
        return DispatchQueue.main.sync(execute: block)
    }

    private static func loadAppArtworkImage() -> UIImage? {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String],
           let last = files.last,
           let img = UIImage(named: last) {
            return img
        }
        return UIImage(named: "AppIcon") ?? UIImage(systemName: "book.closed.fill")
    }
}
