import Foundation

enum WatchReaderDestination: String, Sendable {
    case iPhone = "iphone"
    case iPad = "ipad"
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
        if activeReaderCount > 1 {
            return .multiReader
        }
        if readerReady && !bookTitle.isEmpty {
            return .readingDashboard
        }
        return showCrownHint ? .crownHint : .empty
    }
}
