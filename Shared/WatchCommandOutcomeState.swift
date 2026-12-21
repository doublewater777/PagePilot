import Foundation

enum WatchCommandRouteOutcome: Equatable, Sendable {
    case pending, succeeded, noReader
    case failed(String)

    var isFinished: Bool { self != .pending }
    var succeeded: Bool { self == .succeeded }
    var failureMessage: String {
        if case let .failed(message) = self { return message }
        return ""
    }
}

/// Tracks the two fan-out results for one logical Watch page-turn command.
struct WatchCommandOutcomeState: Equatable, Sendable {
    private(set) var commandID: String?
    private(set) var iPhoneOutcome: WatchCommandRouteOutcome = .pending
    private(set) var iPadOutcome: WatchCommandRouteOutcome = .pending

    mutating func begin(commandID: String) {
        self.commandID = commandID
        iPhoneOutcome = .pending
        iPadOutcome = .pending
    }

    mutating func reset() {
        commandID = nil
        iPhoneOutcome = .pending
        iPadOutcome = .pending
    }

    mutating func recordSuccess(commandID: String, destination: WatchReaderDestination) {
        guard self.commandID == commandID else { return }
        set(.succeeded, for: destination)
    }

    mutating func recordFailure(
        commandID: String,
        destination: WatchReaderDestination,
        error: String,
        code: String? = nil
    ) {
        guard self.commandID == commandID else { return }
        let noReader = code == "NAVIGATOR_NOT_READY"
            || (destination == .iPad && (code == "IPAD_NOT_SELECTED" || code == "PRO_REQUIRED"))
        set(noReader ? .noReader : .failed(error), for: destination)
    }

    var hasSucceeded: Bool { iPhoneOutcome.succeeded || iPadOutcome.succeeded }
    var allRoutesFinished: Bool { iPhoneOutcome.isFinished && iPadOutcome.isFinished }
    var allRoutesFailed: Bool { commandID != nil && allRoutesFinished && !hasSucceeded }

    var commandError: String {
        guard allRoutesFailed else { return "" }
        return !iPhoneOutcome.failureMessage.isEmpty ? iPhoneOutcome.failureMessage : iPadOutcome.failureMessage
    }

    func visibleError(fallback routingError: String, defaultCommandError: String = "") -> String {
        guard allRoutesFailed else { return routingError }
        if iPhoneOutcome == .noReader && iPadOutcome == .noReader { return routingError }
        if !commandError.isEmpty { return commandError }
        return defaultCommandError.isEmpty ? routingError : defaultCommandError
    }

    private mutating func set(_ outcome: WatchCommandRouteOutcome, for destination: WatchReaderDestination) {
        switch destination {
        case .iPhone: iPhoneOutcome = outcome
        case .iPad: iPadOutcome = outcome
        }
    }
}
