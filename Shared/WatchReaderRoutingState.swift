import Foundation

enum WatchReaderDestination: String, Sendable {
    case iPhone = "iphone"
    case iPad = "ipad"
}

/// Classifies a Watch -> iPhone reply to a `"target": "auto"` request.
enum WatchUnifiedReplyResolution: Equatable, Sendable {
    case unified
    case legacyIPhoneHandledOnlyFanOutIPad
    case legacyIgnoredFanOutBoth

    static func resolve(_ reply: [String: Any]) -> Self {
        if reply["unified"] as? Bool == true { return .unified }
        let status = reply["status"] as? String
        if status == "ignored" { return .legacyIgnoredFanOutBoth }
        let hasDirectPayload = status == "ok" || status == "error"
            || (reply["target"] as? String) == WatchReaderDestination.iPhone.rawValue
            || reply["ok"] != nil || reply["didTurnPage"] != nil
            || reply["errorCode"] != nil || reply["error"] != nil
        return hasDirectPayload ? .legacyIPhoneHandledOnlyFanOutIPad : .legacyIgnoredFanOutBoth
    }
}

/// Pure routing state shared by the Watch target and iOS unit tests.
struct WatchReaderRoutingState: Equatable, Sendable {
    var iPhoneReady: Bool
    var iPadReady: Bool
    var iPhoneAppActive: Bool
    var iPhoneError: String
    var iPadError: String

    init(
        iPhoneReady: Bool = false,
        iPadReady: Bool = false,
        iPhoneAppActive: Bool = false,
        iPhoneError: String = "",
        iPadError: String = ""
    ) {
        self.iPhoneReady = iPhoneReady
        self.iPadReady = iPadReady
        self.iPhoneAppActive = iPhoneAppActive
        self.iPhoneError = iPhoneError
        self.iPadError = iPadError
    }

    static func relayHintKey(for code: String?) -> String? {
        switch code {
        case "IPAD_NOT_SELECTED": "watch.hint.openBookIPhone"
        case "IPAD_NOT_FOUND": "watch.error.ipadNotFound"
        case "RELAY_TIMEOUT": "watch.error.ipadTimeout"
        default: nil
        }
    }

    /// Only surface iPad relay disconnect/timeout warnings when an active iPad session actually drops
    /// while iPhone is NOT actively open in the foreground — never nag iPhone readers about a sleeping iPad.
    static func shouldSurfaceIPadRelayError(
        iPhoneAppActive: Bool,
        hasConnectedIPadThisSession: Bool
    ) -> Bool {
        !iPhoneAppActive && hasConnectedIPadThisSession
    }

    var activeReaderCount: Int { (iPhoneReady ? 1 : 0) + (iPadReady ? 1 : 0) }
    var readerReady: Bool { activeReaderCount > 0 }

    var visibleError: String {
        guard !readerReady else { return "" }
        if !iPhoneError.isEmpty { return iPhoneError }
        return iPhoneAppActive ? "" : iPadError
    }

    mutating func invalidateForTransportFailure(error: String) {
        iPhoneReady = false
        iPadReady = false
        iPhoneAppActive = false
        iPhoneError = error
        iPadError = ""
    }
}

enum WatchRemoteTopSlot: Equatable, Sendable {
    case actionableError(String), passiveError(String)
    case connecting, disconnected, connectedIdle, multiReader, readingDashboard, crownHint, empty
}

/// Pure vertical geometry for the Watch remote screen.
struct WatchRemoteLayoutMetrics: Equatable, Sendable {
    let topSlotHeight: Double
    let sectionSpacing: Double
    let buttonSpacing: Double
    let previousButtonHeight: Double
    let nextButtonHeight: Double

    var buttonsTotalHeight: Double { previousButtonHeight + buttonSpacing + nextButtonHeight }
    var previousButtonMinY: Double { topSlotHeight + sectionSpacing }
    var nextButtonMinY: Double { previousButtonMinY + previousButtonHeight + buttonSpacing }

    static func resolve(containerHeight: Double) -> WatchRemoteLayoutMetrics {
        let isCompact = containerHeight < 180
        let sectionSpacing = 6.0, buttonSpacing = 6.0
        let previous = isCompact ? 42.0 : 46.0
        let next = isCompact ? 50.0 : 56.0
        let top = max(0, containerHeight - (previous + buttonSpacing + next) - sectionSpacing)
        return WatchRemoteLayoutMetrics(
            topSlotHeight: top,
            sectionSpacing: sectionSpacing,
            buttonSpacing: buttonSpacing,
            previousButtonHeight: previous,
            nextButtonHeight: next
        )
    }

    static func resolveTopSlot(
        isConnected: Bool,
        isConnecting: Bool,
        readerReady: Bool,
        activeReaderCount: Int,
        bookTitle: String,
        lastError: String,
        hasReceivedStatus: Bool = false,
        showCrownHint: Bool = true
    ) -> WatchRemoteTopSlot {
        if !lastError.isEmpty { return isConnected ? .actionableError(lastError) : .passiveError(lastError) }
        if isConnecting && !readerReady { return .connecting }
        if !isConnected { return .disconnected }
        if hasReceivedStatus && !readerReady { return .connectedIdle }
        if activeReaderCount > 1 { return .multiReader }
        if readerReady && !bookTitle.isEmpty { return .readingDashboard }
        return showCrownHint ? .crownHint : .empty
    }
}

/// Calibrated Digital Crown page-turn filter shared by the Watch target and unit tests.
struct WatchCrownTurnAccumulator: Equatable, Sendable {
    static let defaultBaseThreshold: Double = 6.0
    static let defaultMaxThreshold: Double = 16.0
    static let defaultCooldown: TimeInterval = 0.32
    static let defaultSpeedWindow: TimeInterval = 0.55
    static let defaultIdleResetInterval: TimeInterval = 0.65

    private(set) var anchorValue: Double
    private var lastObservedValue: Double
    private var lastEventTime: Date?
    private var lastTurnTime: Date?
    private var lastTurnDirection: PageCommand?

    let maxThreshold: Double
    let cooldown: TimeInterval
    let speedWindow: TimeInterval
    let idleResetInterval: TimeInterval
    let reverseReboundWindow: TimeInterval
    let reverseReboundMultiplier: Double

    init(
        initialValue: Double = 0.0,
        maxThreshold: Double = WatchCrownTurnAccumulator.defaultMaxThreshold,
        cooldown: TimeInterval = WatchCrownTurnAccumulator.defaultCooldown,
        speedWindow: TimeInterval = WatchCrownTurnAccumulator.defaultSpeedWindow,
        idleResetInterval: TimeInterval = WatchCrownTurnAccumulator.defaultIdleResetInterval,
        reverseReboundWindow: TimeInterval = 0.42,
        reverseReboundMultiplier: Double = 1.5
    ) {
        self.anchorValue = initialValue
        self.lastObservedValue = initialValue
        self.maxThreshold = maxThreshold
        self.cooldown = cooldown
        self.speedWindow = speedWindow
        self.idleResetInterval = idleResetInterval
        self.reverseReboundWindow = reverseReboundWindow
        self.reverseReboundMultiplier = reverseReboundMultiplier
    }

    mutating func reset(to value: Double) {
        anchorValue = value
        lastObservedValue = value
        lastEventTime = nil
    }

    mutating func consume(
        value: Double,
        at now: Date,
        baseThreshold: Double = WatchCrownTurnAccumulator.defaultBaseThreshold
    ) -> PageCommand? {
        let effectiveBase = max(baseThreshold, Self.defaultBaseThreshold)
        let effectiveMax = max(maxThreshold, effectiveBase)

        if let previousEvent = lastEventTime, now.timeIntervalSince(previousEvent) > idleResetInterval {
            anchorValue = lastObservedValue
        }
        let step = value - lastObservedValue
        let previousDelta = lastObservedValue - anchorValue
        if (step > 0 && previousDelta < 0) || (step < 0 && previousDelta > 0) {
            anchorValue = lastObservedValue
        }

        lastObservedValue = value
        lastEventTime = now

        if let previousTurn = lastTurnTime, now.timeIntervalSince(previousTurn) < cooldown {
            anchorValue = value
            return nil
        }

        let speedFactor = lastTurnTime.map { min(max(now.timeIntervalSince($0) / speedWindow, 0.0), 1.0) } ?? 1.0
        var currentThreshold = effectiveBase + (effectiveMax - effectiveBase) * (1.0 - speedFactor)
        let delta = value - anchorValue
        let candidate: PageCommand = delta > 0 ? .next : .prev

        // Asymmetric anti-rebound shield: absorb accidental finger-lift spring-back immediately after a forward turn.
        if let previousTurn = lastTurnTime,
           lastTurnDirection == .next,
           candidate == .prev,
           now.timeIntervalSince(previousTurn) < reverseReboundWindow
        {
            currentThreshold *= reverseReboundMultiplier
        }

        guard abs(delta) >= currentThreshold else { return nil }
        anchorValue = value
        lastTurnTime = now
        lastTurnDirection = candidate
        return candidate
    }
}

// MARK: - Zero-Delay Blind Surface Gesture State Machine (Codex × Carbon Synthesis)

/// Spatial-agnostic, zero-delay blind-touch recognizer shared by iPhone Remote and Apple Watch.
/// - Single short tap anywhere -> `.next` immediately on touch-up (0ms disambiguation delay)
/// - Swipe down (`↓`) or swipe right (`→`) -> `.prev` (with live cocking detent & pull-back cancel)
/// - Swipe left (`←`) -> `.next`
/// - Resting finger held motionless (`> maxTapDuration`) -> silently disarmed (zero phantom turn on lift)
/// - Palm / oversized touch (`majorRadius > maxPalmMajorRadius`) or multi-touch grab -> cancelled cleanly
struct BlindSurfaceGestureStateMachine: Equatable, Sendable {
    struct Configuration: Equatable, Sendable {
        let maxTapDuration: TimeInterval
        let maxTapTravel: Double
        let swipeThreshold: Double
        let swipeDisarmThreshold: Double
        let maxPalmMajorRadius: Double

        static let iPhone = Configuration(
            maxTapDuration: 0.32,
            maxTapTravel: 16.0,
            swipeThreshold: 44.0,
            swipeDisarmThreshold: 26.0,
            maxPalmMajorRadius: 52.0
        )

        static let watch = Configuration(
            maxTapDuration: 0.34,
            maxTapTravel: 12.0,
            swipeThreshold: 26.0,
            swipeDisarmThreshold: 16.0,
            maxPalmMajorRadius: 60.0
        )
    }

    enum MoveFeedback: Equatable, Sendable {
        case none
        case armedPrevious
        case disarmedPrevious
    }

    enum EndOutcome: Equatable, Sendable {
        case none
        case next
        case previous
    }

    let config: Configuration
    private(set) var isTracking = false
    private var beganAt: Date?
    private var startX: Double = 0
    private var startY: Double = 0
    private var maxTravel: Double = 0
    private var lastX: Double = 0
    private var lastY: Double = 0
    private(set) var isPreviousArmed = false
    private var isCancelled = false

    init(config: Configuration) {
        self.config = config
    }

    mutating func reset() {
        isTracking = false
        beganAt = nil
        startX = 0
        startY = 0
        maxTravel = 0
        lastX = 0
        lastY = 0
        isPreviousArmed = false
        isCancelled = false
    }

    mutating func begin(x: Double, y: Double, at now: Date, majorRadius: Double = 0) {
        reset()
        if majorRadius > config.maxPalmMajorRadius {
            isCancelled = true
            return
        }
        isTracking = true
        beganAt = now
        startX = x
        startY = y
        lastX = x
        lastY = y
    }

    mutating func cancel() {
        isTracking = false
        isPreviousArmed = false
        isCancelled = true
    }

    @discardableResult
    mutating func move(x: Double, y: Double, at now: Date, majorRadius: Double = 0) -> MoveFeedback {
        guard isTracking, !isCancelled else { return .none }
        if majorRadius > config.maxPalmMajorRadius {
            cancel()
            return .none
        }

        lastX = x
        lastY = y
        let dx = x - startX
        let dy = y - startY
        let travel = hypot(dx, dy)
        if travel > maxTravel { maxTravel = travel }

        let prevIntent = isSwipeBackIntent(dx: dx, dy: dy, threshold: config.swipeThreshold)
        if !isPreviousArmed, prevIntent {
            isPreviousArmed = true
            return .armedPrevious
        }
        if isPreviousArmed, !isSwipeBackIntent(dx: dx, dy: dy, threshold: config.swipeDisarmThreshold) {
            isPreviousArmed = false
            return .disarmedPrevious
        }
        return .none
    }

    mutating func end(x: Double, y: Double, at now: Date) -> EndOutcome {
        defer { reset() }
        guard isTracking, !isCancelled, let beganAt else { return .none }

        let dx = x - startX
        let dy = y - startY
        let travel = max(maxTravel, hypot(dx, dy))
        let duration = max(0, now.timeIntervalSince(beganAt))

        // 1. Deliberate swipe down (`↓`) or swipe right (`→`) -> Previous Page
        if isSwipeBackIntent(dx: dx, dy: dy, threshold: config.swipeThreshold) {
            return .previous
        }
        // If user previously armed swipe-back and pulled back to cancel, do not accidentally emit a tap.
        if isPreviousArmed {
            return .none
        }
        // 2. Deliberate horizontal swipe left (`←`) -> Next Page
        if dx <= -config.swipeThreshold, abs(dx) > abs(dy) * 1.15 {
            return .next
        }
        // 3. Resting thumb (> maxTapDuration) or ambiguous drift (> maxTapTravel) -> silent disarm!
        guard travel <= config.maxTapTravel, duration <= config.maxTapDuration else {
            return .none
        }
        // 4. Crisp short tap anywhere -> Next Page with 0ms delay!
        return .next
    }

    private func isSwipeBackIntent(dx: Double, dy: Double, threshold: Double) -> Bool {
        let downSwipe = dy >= threshold && abs(dy) >= abs(dx) * 1.1
        let rightSwipe = dx >= threshold && abs(dx) >= abs(dy) * 1.15
        return downSwipe || rightSwipe
    }
}

// MARK: - Page-Versioned Idempotent Turn Coalescing (Codex Breakthrough)

/// Prevents accidental double-skip when a user instinctively re-taps during transient wireless lag.
struct IdempotentTurnTracker: Equatable, Sendable {
    static let defaultCoalesceWindow: TimeInterval = 0.75

    private var inFlightDirection: PageCommand?
    private var inFlightPositionKey: String?
    private var inFlightStartedAt: Date?
    let coalesceWindow: TimeInterval

    init(coalesceWindow: TimeInterval = defaultCoalesceWindow) {
        self.coalesceWindow = coalesceWindow
    }

    /// Returns `false` if this command is a duplicate retry for the exact same unacknowledged page position.
    mutating func shouldDispatch(
        _ command: PageCommand,
        positionKey: String,
        at now: Date
    ) -> Bool {
        if let activeDir = inFlightDirection,
           let activePos = inFlightPositionKey,
           let startedAt = inFlightStartedAt,
           activeDir == command,
           activePos == positionKey,
           now.timeIntervalSince(startedAt) < coalesceWindow
        {
            return false
        }
        inFlightDirection = command
        inFlightPositionKey = positionKey
        inFlightStartedAt = now
        return true
    }

    mutating func acknowledge(newPositionKey: String? = nil) {
        if let newPositionKey, newPositionKey == inFlightPositionKey {
            // Reader acknowledged same page (e.g. boundary) — still unlock for user retry.
            clear()
            return
        }
        clear()
    }

    mutating func clear() {
        inFlightDirection = nil
        inFlightPositionKey = nil
        inFlightStartedAt = nil
    }
}

// MARK: - Adaptive Slumber Guard (Carbon Breakthrough)

/// Protects bookmarks and battery if a reader falls asleep holding the iPhone remote.
enum SlumberGuardStage: Equatable, Sendable {
    case active
    case bookmarkArmor
    case systemSleepAllowed

    static let armorIdleSeconds: TimeInterval = 300   // 5 min idle -> guard against blanket rollovers
    static let sleepIdleSeconds: TimeInterval = 720   // 12 min idle -> restore iOS auto-lock

    static func resolve(idleSeconds: TimeInterval) -> SlumberGuardStage {
        if idleSeconds >= sleepIdleSeconds { return .systemSleepAllowed }
        if idleSeconds >= armorIdleSeconds { return .bookmarkArmor }
        return .active
    }
}

// MARK: - Server-Side Position-Versioned Idempotency (Codex Breakthrough)

enum RemotePositionKey {
    static func make(title: String, progress: Double) -> String? {
        guard !title.isEmpty else { return nil }
        let bucket = Int((min(max(progress, 0.0), 1.0) * 10_000).rounded())
        return "\(title)|\(bucket)"
    }
}

/// Host-side guard that drops late/retransmitted page-turn commands referencing an already-turned page position.
struct ServerPositionIdempotencyGate: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let originKey: String
        let direction: PageCommand
        let recordedAt: Date
    }

    static let defaultWindow: TimeInterval = 2.0

    let window: TimeInterval
    private var recent: [Entry] = []

    init(window: TimeInterval = defaultWindow) {
        self.window = window
    }

    /// Returns `true` when the command should be executed, or `false` if it is a stale duplicate
    /// targeting a page position we already moved away from.
    mutating func shouldExecute(
        direction: PageCommand,
        originPositionKey: String?,
        currentPositionKey: String?,
        at now: Date
    ) -> Bool {
        recent.removeAll { now.timeIntervalSince($0.recordedAt) >= window }
        guard let originPositionKey, !originPositionKey.isEmpty else { return true }

        // If we already executed the same direction from this exact origin position recently,
        // and the reader has already advanced to a different position, treat this late packet as a stale duplicate.
        let alreadyHandledOrigin = recent.contains { $0.originKey == originPositionKey && $0.direction == direction }
        if alreadyHandledOrigin, let currentPositionKey, currentPositionKey != originPositionKey {
            return false
        }
        recent.append(Entry(originKey: originPositionKey, direction: direction, recordedAt: now))
        return true
    }

    mutating func reset() {
        recent.removeAll()
    }
}

enum RemoteTurnControlStyle: String, CaseIterable, Identifiable, Sendable {
    case blindTap = "blind_tap"
    case classicButtons = "classic_buttons"

    static let userDefaultsKey = "remote_turn_control_style"
    static let watchContextKey = "watch_remote_turn_control_style"
    var id: String { rawValue }

    static func resolveWatchInitialStyle(
        savedRawStyle: String?,
        watchPageTurnCount: Int,
        hasSavedLegacyWatchSetting: Bool
    ) -> RemoteTurnControlStyle {
        if let savedRawStyle, let style = RemoteTurnControlStyle(rawValue: savedRawStyle) { return style }
        return (watchPageTurnCount > 0 || hasSavedLegacyWatchSetting) ? .classicButtons : .blindTap
    }
}

/// Spatial-agnostic single-tap vs double-tap classifier shared by Phone Control and Apple Watch.
@MainActor
final class WatchBlindTapClassifier {
    nonisolated static let defaultDoubleTapWindow: TimeInterval = 0.22
    typealias TimerScheduler = (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void

    private let doubleTapWindow: TimeInterval
    private let scheduler: TimerScheduler
    private var onCommand: (@MainActor (PageCommand) -> Void)?
    private var cancelPendingTimer: (() -> Void)?

    var hasPendingSingleTap: Bool { cancelPendingTimer != nil }

    init(
        doubleTapWindow: TimeInterval = defaultDoubleTapWindow,
        scheduler: @escaping TimerScheduler = WatchBlindTapClassifier.defaultScheduler,
        onCommand: (@MainActor (PageCommand) -> Void)? = nil
    ) {
        self.doubleTapWindow = doubleTapWindow
        self.scheduler = scheduler
        self.onCommand = onCommand
    }

    func setHandler(_ handler: @escaping @MainActor (PageCommand) -> Void) { onCommand = handler }

    func registerTap() {
        if let cancel = cancelPendingTimer {
            cancel()
            cancelPendingTimer = nil
            onCommand?(.prev)
            return
        }
        cancelPendingTimer = scheduler(doubleTapWindow) { [weak self] in
            guard let self, self.cancelPendingTimer != nil else { return }
            self.cancelPendingTimer = nil
            self.onCommand?(.next)
        }
    }

    func cancelPendingTap() {
        cancelPendingTimer?()
        cancelPendingTimer = nil
    }

    nonisolated static func defaultScheduler(delay: TimeInterval, action: @escaping @MainActor () -> Void) -> () -> Void {
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }
}
