import Foundation
import WatchConnectivity

/// Coalesces repeated activation attempts while WCSession activation is in flight.
struct WatchSessionActivation {
    private(set) var isPending = false

    mutating func beginIfNeeded(_ state: WCSessionActivationState) -> Bool {
        guard state == .notActivated, !isPending else { return false }
        isPending = true
        return true
    }

    mutating func finish() { isPending = false }
}

enum WatchResponseKind: Equatable, Hashable, Sendable {
    case status, command
    var carriesAuthoritativeReaderState: Bool { self == .status }
}

struct WatchResponseToken: Equatable, Sendable {
    let transportEpoch: UInt64
    let requestSequence: UInt64
    let destination: WatchReaderDestination
    let kind: WatchResponseKind
}

/// Tracks the Watch -> iPhone transport lifetime and newest request per destination/kind.
struct WatchResponseEpoch: Equatable, Sendable {
    private struct Key: Hashable, Sendable {
        let destination: WatchReaderDestination
        let kind: WatchResponseKind
    }

    private(set) var value: UInt64 = 0
    private var sequences: [Key: UInt64] = [:]

    mutating func beginRequest(to destination: WatchReaderDestination, kind: WatchResponseKind) -> WatchResponseToken {
        let key = Key(destination: destination, kind: kind)
        let sequence = (sequences[key] ?? 0) &+ 1
        sequences[key] = sequence
        return WatchResponseToken(transportEpoch: value, requestSequence: sequence, destination: destination, kind: kind)
    }

    mutating func invalidateTransport() {
        value &+= 1
        sequences.removeAll()
    }

    func belongsToCurrentTransport(_ token: WatchResponseToken) -> Bool {
        token.transportEpoch == value
    }

    func accepts(_ token: WatchResponseToken, transportReachable: Bool) -> Bool {
        guard transportReachable, belongsToCurrentTransport(token) else { return false }
        return token.requestSequence == (sequences[Key(destination: token.destination, kind: token.kind)] ?? 0)
    }
}
