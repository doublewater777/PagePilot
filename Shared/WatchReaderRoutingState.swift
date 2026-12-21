import Foundation

enum WatchReaderDestination: String, Sendable {
    case iPhone = "iphone"
    case iPad = "ipad"
}

/// Classifies a Watch -> iPhone reply to a `"target": "auto"` request.
///
/// Pre-3.0 iPhone builds resolved unknown targets (`"auto"`) via `?? .iPhone`,
/// meaning the companion already executed the `.iPhone` turn/status and
/// returned a direct payload without `"unified": true`. Re-sending `.iPhone` in
/// that case turns two pages for a single Watch tap.
enum WatchUnifiedReplyResolution: Equatable, Sendable {
    case unified
    case legacyIPhoneHandledOnlyFanOutIPad
    case legacyIgnoredFanOutBoth

    static func resolve(_ reply: [String: Any]) -> Self {
        if reply["unified"] as? Bool == true {
            return .unified
        }
        if (reply["status"] as? String) == "ignored" {
            return .legacyIgnoredFanOutBoth
        }
        let status = reply["status"] as? String
        let target = reply["target"] as? String
        let hasDirectPayload = status == "ok"
            || status == "error"
            || target == WatchReaderDestination.iPhone.rawValue
            || reply["ok"] != nil
            || reply["didTurnPage"] != nil
            || reply["errorCode"] != nil
            || reply["error"] != nil
        return hasDirectPayload ? .legacyIPhoneHandledOnlyFanOutIPad : .legacyIgnoredFanOutBoth
    }
}

/// Pure routing state shared by the Watch target and iOS unit tests.
///
/// Reader readiness is owned by live status responses. A lost Watch -> iPhone
/// transport invalidates both cached Reader-ready states because the iPad relay
/// also depends on that transport. Per-command delivery failures are tracked
/// separately in `WatchCommandOutcomeState` and must not mutate this state.
struct WatchReaderRoutingState: Equatable, Sendable {
    var iPhoneReady: Bool
    var iPadReady: Bool
    var iPhoneError: String
    var iPadError: String

    init(
        iPhoneReady: Bool = false,
        iPadReady: Bool = false,
        iPhoneError: String = "",
        iPadError: String = ""
    ) {
        self.iPhoneReady = iPhoneReady
        self.iPadReady = iPadReady
        self.iPhoneError = iPhoneError
        self.iPadError = iPadError
    }

    /// The Watch polls both routes even if the reader has never selected a second device.
    static func relayHintKey(for code: String?) -> String? {
        switch code {
        case "IPAD_NOT_SELECTED": return "watch.hint.openBookIPhone"
        case "IPAD_NOT_FOUND": return "watch.error.ipadNotFound"
        case "RELAY_TIMEOUT": return "watch.error.ipadTimeout"
        default: return nil
        }
    }

    var activeReaderCount: Int {
        (iPhoneReady ? 1 : 0) + (iPadReady ? 1 : 0)
    }

    var readerReady: Bool {
        activeReaderCount > 0
    }

    /// Optional status-path errors stay hidden while another Reader remains
    /// reachable. Command-level delivery errors are handled separately so a
    /// ready status cannot swallow a page-turn failure.
    var visibleError: String {
        guard !readerReady else { return "" }
        if !iPhoneError.isEmpty { return iPhoneError }
        return iPadError
    }

    mutating func invalidateForTransportFailure(error: String) {
        iPhoneReady = false
        iPadReady = false
        iPhoneError = error
        iPadError = ""
    }
}

/// Mutually exclusive content displayed in the fixed top region of the Watch
/// remote screen. Keeping all status, error, and reading-progress states inside
/// one fixed-height slot guarantees that Previous/Next buttons never shift.
enum WatchRemoteTopSlot: Equatable, Sendable {
    case actionableError(String)
    case passiveError(String)
    case connecting
    case disconnected
    case connectedIdle
    case multiReader
    case readingDashboard
    case crownHint
    case empty
}

/// Pure vertical geometry for the Watch remote screen. Depends strictly on
/// container height (never on connection, error, or book state) so the
/// Previous and Next buttons stay locked at identical coordinates.
struct WatchRemoteLayoutMetrics: Equatable, Sendable {
    let topSlotHeight: Double
    let sectionSpacing: Double
    let buttonSpacing: Double
    let previousButtonHeight: Double
    let nextButtonHeight: Double

    var buttonsTotalHeight: Double {
        previousButtonHeight + buttonSpacing + nextButtonHeight
    }

    var previousButtonMinY: Double {
        topSlotHeight + sectionSpacing
    }

    var nextButtonMinY: Double {
        previousButtonMinY + previousButtonHeight + buttonSpacing
    }

    static func resolve(containerHeight: Double) -> WatchRemoteLayoutMetrics {
        let isCompact = containerHeight < 180
        let sectionSpacing: Double = 6
        let buttonSpacing: Double = 6
        let previousButtonHeight: Double = isCompact ? 42 : 46
        let nextButtonHeight: Double = isCompact ? 50 : 56
        let buttonsTotal = previousButtonHeight + buttonSpacing + nextButtonHeight
        let topSlotHeight = max(0, containerHeight - buttonsTotal - sectionSpacing)
        return WatchRemoteLayoutMetrics(
            topSlotHeight: topSlotHeight,
            sectionSpacing: sectionSpacing,
            buttonSpacing: buttonSpacing,
            previousButtonHeight: previousButtonHeight,
            nextButtonHeight: nextButtonHeight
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
        if isConnected && !lastError.isEmpty {
            return .actionableError(lastError)
        }
        if !isConnected && !lastError.isEmpty {
            return .passiveError(lastError)
        }
        if isConnecting && !readerReady {
            return .connecting
        }
        if !isConnected {
            return .disconnected
        }
        if hasReceivedStatus && !readerReady {
            return .connectedIdle
        }
        if activeReaderCount > 1 {
            return .multiReader
        }
        if readerReady && !bookTitle.isEmpty {
            return .readingDashboard
        }
        return showCrownHint ? .crownHint : .empty
    }
}

/// Calibrated Digital Crown page-turn filter shared by the Watch target and
/// unit tests.
///
/// Raises the deliberate-turn threshold (`defaultBaseThreshold = 6.0`),
/// absorbs post-turn rotational momentum during a brief refractory cooldown,
/// resets accumulated micro-drift when the crown goes idle, and snaps cleanly
/// on direction reversals so accidental touches never trigger phantom turns.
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

        if let previousEvent = lastEventTime,
           now.timeIntervalSince(previousEvent) > idleResetInterval {
            anchorValue = lastObservedValue
        }

        let step = value - lastObservedValue
        let previousDelta = lastObservedValue - anchorValue
        if (step > 0 && previousDelta < 0) || (step < 0 && previousDelta > 0) {
            anchorValue = lastObservedValue
        }

        lastObservedValue = value
        lastEventTime = now

        if let previousTurn = lastTurnTime,
           now.timeIntervalSince(previousTurn) < cooldown {
            anchorValue = value
            return nil
        }

        let speedFactor: Double
        if let previousTurn = lastTurnTime {
            speedFactor = min(max(now.timeIntervalSince(previousTurn) / speedWindow, 0.0), 1.0)
        } else {
            speedFactor = 1.0
        }

        let currentThreshold = effectiveBase + (effectiveMax - effectiveBase) * (1.0 - speedFactor)
        let delta = value - anchorValue

        if abs(delta) >= currentThreshold {
            let direction: PageCommand = delta > 0 ? .next : .prev
            anchorValue = value
            lastTurnTime = now
            return direction
        }

        return nil
    }
}
