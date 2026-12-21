import Foundation

struct VolumeKeyState {
    let isEnabled: Bool
    let isKeyWindow: Bool
    let isOtherAudioPlaying: Bool
    let providerBehavior: VolumeKeyBehavior
    var headphonePlaybackAllowed = false
    var hasHeadphoneOutput = false
    var hasCarOutput = false
}

enum VolumeKeyAction { case forward, backward }

enum VolumeKeyDecisionPolicy {
    static func shouldIntercept(_ state: VolumeKeyState) -> Bool {
        guard state.isEnabled, state.isKeyWindow, !state.hasCarOutput,
              state.providerBehavior == .turnPage else { return false }
        return !state.isOtherAudioPlaying || (state.hasHeadphoneOutput && state.headphonePlaybackAllowed)
    }

    static func direction(for volumeDelta: Float, mapping: VolumeKeyMapping) -> VolumeKeyAction {
        switch mapping {
        case .downForwardUpBackward: return volumeDelta < 0 ? .forward : .backward
        case .upForwardDownBackward: return volumeDelta > 0 ? .forward : .backward
        }
    }
}

/// Tracks hardware volume transitions while suppressing synthetic rail-recenter and music-anchor restores.
struct VolumeKeySignal {
    struct PendingRestore: Equatable {
        let fromLevel: Float
        let targetLevel: Float
        let arrivalTolerance: Float
        let expiresAt: TimeInterval
    }

    static let lowerRail: Float = 0.125
    static let upperRail: Float = 0.875
    static let centerLevel: Float = 0.50
    static let alternateCenterLevel: Float = 0.4375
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

    var restoreLevel: Float? { pendingRestore?.targetLevel }

    init(level: Float) {
        self.level = level
        self.anchorLevel = level
    }

    static func needsRailRecenter(for level: Float) -> Bool {
        level <= lowerRail + railMargin || level >= upperRail - railMargin
    }

    func recommendedRestoreTarget(isOtherAudioPlaying: Bool) -> Float? {
        if isOtherAudioPlaying { return abs(level - anchorLevel) >= Self.epsilon ? anchorLevel : nil }
        return Self.needsRailRecenter(for: level) ? Self.centerLevel : nil
    }

    mutating func beginRestore(to target: Float, isRecenter: Bool, at now: TimeInterval) {
        let distance = abs(target - level)
        guard distance >= Self.epsilon else { pendingRestore = nil; return }
        pendingRestore = PendingRestore(
            fromLevel: level,
            targetLevel: target,
            arrivalTolerance: isRecenter ? Self.recenterArrivalTolerance : min(0.025, max(0.008, distance * 0.45)),
            expiresAt: now + (isRecenter ? Self.recenterTimeout : Self.musicRestoreTimeout)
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
        cancelRestore()
    }

    mutating func receive(_ value: Float, intercept: Bool, now: TimeInterval = 0) -> Float? {
        let delta = value - level
        defer { level = value }

        guard intercept else {
            cancelRestore()
            anchorLevel = value
            return nil
        }

        if let restore = pendingRestore, now > restore.expiresAt { pendingRestore = nil }
        if let guardState = settleGuard, now > guardState.until { settleGuard = nil }

        if abs(delta) < Self.epsilon {
            if let restore = pendingRestore, abs(value - restore.targetLevel) <= restore.arrivalTolerance {
                pendingRestore = nil
                settleGuard = (value, now + Self.settleGuardDuration)
            }
            return nil
        }

        if let guardState = settleGuard, abs(value - guardState.level) <= Self.settleJitterTolerance { return nil }
        settleGuard = nil

        if let restore = pendingRestore {
            let goingUp = restore.targetLevel > restore.fromLevel
            let movingInRestoreDir = (goingUp && delta > 0) || (!goingUp && delta < 0)

            if movingInRestoreDir && abs(value - restore.targetLevel) <= restore.arrivalTolerance {
                pendingRestore = nil
                settleGuard = (value, now + Self.settleGuardDuration)
                return nil
            }
            if (goingUp && delta > 0 && value < restore.targetLevel) || (!goingUp && delta < 0 && value > restore.targetLevel) {
                return nil
            }
            pendingRestore = movingInRestoreDir ? nil : PendingRestore(
                fromLevel: value, targetLevel: restore.targetLevel,
                arrivalTolerance: restore.arrivalTolerance, expiresAt: restore.expiresAt
            )
        }
        return delta
    }
}

@MainActor
final class VolumeKeyTurns {
    private var pending: [VolumeKeyAction] = []
    private var worker: Task<Void, Never>?

    func enqueue(_ action: VolumeKeyAction, turn: @escaping (VolumeKeyAction) async -> Void) {
        guard pending.count < 4 else { return }
        pending.append(action)
        guard worker == nil else { return }
        worker = Task {
            while !Task.isCancelled, !pending.isEmpty { await turn(pending.removeFirst()) }
            if !Task.isCancelled { worker = nil }
        }
    }

    func cancel() {
        worker?.cancel()
        worker = nil
        pending.removeAll()
    }
}
