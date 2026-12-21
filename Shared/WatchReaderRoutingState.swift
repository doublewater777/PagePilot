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
    var iPhoneError: String
    var iPadError: String

    init(iPhoneReady: Bool = false, iPadReady: Bool = false, iPhoneError: String = "", iPadError: String = "") {
        self.iPhoneReady = iPhoneReady
        self.iPadReady = iPadReady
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

    var activeReaderCount: Int { (iPhoneReady ? 1 : 0) + (iPadReady ? 1 : 0) }
    var readerReady: Bool { activeReaderCount > 0 }

    var visibleError: String {
        guard !readerReady else { return "" }
        return !iPhoneError.isEmpty ? iPhoneError : iPadError
    }

    mutating func invalidateForTransportFailure(error: String) {
        iPhoneReady = false
        iPadReady = false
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

    let maxThreshold: Double
    let cooldown: TimeInterval
    let speedWindow: TimeInterval
    let idleResetInterval: TimeInterval

    init(
        initialValue: Double = 0.0,
        maxThreshold: Double = WatchCrownTurnAccumulator.defaultMaxThreshold,
        cooldown: TimeInterval = WatchCrownTurnAccumulator.defaultCooldown,
        speedWindow: TimeInterval = WatchCrownTurnAccumulator.defaultSpeedWindow,
        idleResetInterval: TimeInterval = WatchCrownTurnAccumulator.defaultIdleResetInterval
    ) {
        self.anchorValue = initialValue
        self.lastObservedValue = initialValue
        self.maxThreshold = maxThreshold
        self.cooldown = cooldown
        self.speedWindow = speedWindow
        self.idleResetInterval = idleResetInterval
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
        let currentThreshold = effectiveBase + (effectiveMax - effectiveBase) * (1.0 - speedFactor)
        let delta = value - anchorValue
        guard abs(delta) >= currentThreshold else { return nil }
        anchorValue = value
        lastTurnTime = now
        return delta > 0 ? .next : .prev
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
