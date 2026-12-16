import Foundation

/// A snapshot of the conditions that gate Volume Key Page Turn interception.
///
/// Captured by `VolumeKeyService` from UserDefaults, the audio session, and the
/// registered provider's window, then handed to `VolumeKeyDecisionPolicy` so the
/// policy stays a pure function of state.
struct VolumeKeyState {
    let isEnabled: Bool
    let isKeyWindow: Bool
    let isOtherAudioPlaying: Bool
    let providerBehavior: VolumeKeyBehavior
    var headphonePlaybackAllowed = false
    var hasHeadphoneOutput = false
    var hasCarOutput = false
}

/// The page action a volume-button press maps to.
enum VolumeKeyAction {
    case forward
    case backward
}

enum VolumeKeyDecisionPolicy {
    static func shouldIntercept(_ state: VolumeKeyState) -> Bool {
        guard state.isEnabled, state.isKeyWindow, !state.hasCarOutput,
              state.providerBehavior == .turnPage else { return false }
        return !state.isOtherAudioPlaying || (state.hasHeadphoneOutput && state.headphonePlaybackAllowed)
    }

    /// Maps a volume delta to a page action according to the user's mapping.
    static func direction(for volumeDelta: Float, mapping: VolumeKeyMapping) -> VolumeKeyAction {
        switch mapping {
        case .downForwardUpBackward:
            return volumeDelta < 0 ? .forward : .backward
        case .upForwardDownBackward:
            return volumeDelta > 0 ? .forward : .backward
        }
    }
}

/// Tracks real hardware volume transitions without causing restore bounce-back.
///
/// - During silent reading (`isOtherAudioPlaying == false`), hardware presses roam freely
///   across the middle band `(lowerRail, upperRail)` with ZERO slider writes — making both
///   restore bounce-back and swallowed opposite-direction presses mathematically impossible.
///   Only when volume reaches a rail (`<= 0.125` or `>= 0.875`) do we re-center once to `0.50`,
///   suppressing the large jump back to `~0.50` with generous timing and quantization margins.
/// - During headphone media playback (`isOtherAudioPlaying == true`), restores return to the
///   user's music anchor after a short coalescing pause with a generous suppression window so
///   slow page animations or Bluetooth latency never leak a restore as a reverse page turn.
struct VolumeKeySignal {
    struct PendingRestore: Equatable {
        let fromLevel: Float
        let targetLevel: Float
        let arrivalTolerance: Float
        let expiresAt: TimeInterval
    }

    static let lowerRail: Float = 0.125         // 2 iPhone hardware steps above 0.0
    static let upperRail: Float = 0.875         // 2 iPhone hardware steps below 1.0
    static let centerLevel: Float = 0.50        // 8/16 midpoint
    static let alternateCenterLevel: Float = 0.4375 // 7/16 midpoint fallback if slider is uninitialized at 0.50
    static let railMargin: Float = 0.005
    static let epsilon: Float = 0.001
    static let recenterArrivalTolerance: Float = 0.08
    static let recenterTimeout: TimeInterval = 1.50
    static let musicRestoreTimeout: TimeInterval = 1.20
    static let settleGuardDuration: TimeInterval = 0.12
    static let settleJitterTolerance: Float = 0.008

    private(set) var level: Float
    private(set) var anchorLevel: Float
    private(set) var pendingRestore: PendingRestore?
    private var settleGuard: (level: Float, until: TimeInterval)?

    var restoreLevel: Float? {
        pendingRestore?.targetLevel
    }

    init(level: Float) {
        self.level = level
        self.anchorLevel = level
    }

    /// True when silent-reading volume is at or past the lower/upper rail (`<= 0.125` or `>= 0.875`),
    /// including `0.0` (mute) and `1.0` (max).
    static func needsRailRecenter(for level: Float) -> Bool {
        level <= lowerRail + railMargin || level >= upperRail - railMargin
    }

    /// Returns the slider target to write after a hardware press, or `nil` when no slider write
    /// should occur. During silent reading, returns `nil` across the entire middle band so
    /// normal page turns emit ZERO synthetic volume restores.
    func recommendedRestoreTarget(isOtherAudioPlaying: Bool) -> Float? {
        if isOtherAudioPlaying {
            return abs(level - anchorLevel) >= Self.epsilon ? anchorLevel : nil
        }
        return Self.needsRailRecenter(for: level) ? Self.centerLevel : nil
    }

    /// Arms suppression immediately before invoking `MPVolumeSlider.setValue(target, animated: false)`.
    mutating func beginRestore(
        to target: Float,
        isRecenter: Bool,
        at now: TimeInterval
    ) {
        let distance = abs(target - level)
        guard distance >= Self.epsilon else {
            pendingRestore = nil
            return
        }
        let tolerance: Float = isRecenter
            ? Self.recenterArrivalTolerance
            : min(0.025, max(0.008, distance * 0.45))
        let timeout: TimeInterval = isRecenter
            ? Self.recenterTimeout
            : Self.musicRestoreTimeout
        pendingRestore = PendingRestore(
            fromLevel: level,
            targetLevel: target,
            arrivalTolerance: tolerance,
            expiresAt: now + timeout
        )
        settleGuard = nil
    }

    mutating func cancelRestore() {
        pendingRestore = nil
        settleGuard = nil
    }

    mutating func sync(level: Float) {
        self.level = level
        self.anchorLevel = level
        self.pendingRestore = nil
        self.settleGuard = nil
    }

    mutating func receive(_ value: Float, intercept: Bool, now: TimeInterval = 0) -> Float? {
        let previousLevel = level
        let delta = value - previousLevel
        defer { level = value }

        guard intercept else {
            pendingRestore = nil
            settleGuard = nil
            anchorLevel = value
            return nil
        }

        if let restore = pendingRestore, now > restore.expiresAt {
            pendingRestore = nil
        }
        if let guardState = settleGuard, now > guardState.until {
            settleGuard = nil
        }

        if abs(delta) < Self.epsilon {
            if let restore = pendingRestore,
               abs(value - restore.targetLevel) <= restore.arrivalTolerance {
                pendingRestore = nil
                settleGuard = (value, now + Self.settleGuardDuration)
            }
            return nil
        }

        // Ignore tiny trailing float/slider settle jitters right after a restore lands.
        if let guardState = settleGuard,
           abs(value - guardState.level) <= Self.settleJitterTolerance {
            return nil
        }
        settleGuard = nil

        if let restore = pendingRestore {
            let restoreGoingUp = restore.targetLevel > restore.fromLevel
            let movingInRestoreDirection = (restoreGoingUp && delta > 0) || (!restoreGoingUp && delta < 0)

            // 1. Arrived at (or within quantization tolerance of) the restore target in the restore direction.
            if movingInRestoreDirection && abs(value - restore.targetLevel) <= restore.arrivalTolerance {
                pendingRestore = nil
                settleGuard = (value, now + Self.settleGuardDuration)
                return nil
            }

            // 2. Intermediate ramp step strictly moving toward the restore target.
            let intermediateTowardTarget =
                (restoreGoingUp && delta > 0 && value < restore.targetLevel)
                || (!restoreGoingUp && delta < 0 && value > restore.targetLevel)
            if intermediateTowardTarget {
                return nil
            }

            // 3. Genuine user press while a restore is in flight.
            // If moving away from target, keep tracking the in-flight target until it arrives
            // or expires so its delayed landing cannot trigger a false opposite-direction turn.
            if !movingInRestoreDirection {
                pendingRestore = PendingRestore(
                    fromLevel: value,
                    targetLevel: restore.targetLevel,
                    arrivalTolerance: restore.arrivalTolerance,
                    expiresAt: restore.expiresAt
                )
            } else {
                pendingRestore = nil
            }
        }

        return delta
    }
}

@MainActor
final class VolumeKeyTurns {
    private var pending: [VolumeKeyAction] = []
    private var worker: Task<Void, Never>?

    func enqueue(_ action: VolumeKeyAction, turn: @escaping (VolumeKeyAction) async -> Void) {
        // Limit delayed turns when a button is held down.
        guard pending.count < 4 else { return }
        pending.append(action)
        guard worker == nil else { return }
        worker = Task {
            while !Task.isCancelled, !pending.isEmpty {
                await turn(pending.removeFirst())
            }
            if !Task.isCancelled { worker = nil }
        }
    }

    func cancel() {
        worker?.cancel()
        worker = nil
        pending.removeAll()
    }
}
