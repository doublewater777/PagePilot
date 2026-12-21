import Foundation

/// Watch 和 iPhone 共用的翻页命令
enum PageCommand: String, Codable, Equatable, Sendable {
    case next, prev

    var message: [String: Any] {
        ["action": "turnPage", "direction": rawValue]
    }
}
