//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CloudKit
import CryptoKit
import Foundation
import GRDB

enum CloudSyncRecordType: String, CaseIterable, Sendable {
    case book = "Book"
    case progress = "ReadingProgress"
    case bookmark = "Bookmark"
    case highlight = "Highlight"
    case readingSession = "ReadingSession"

    var recordNamePrefix: String {
        switch self {
        case .book: return "book"
        case .progress: return "progress"
        case .bookmark: return "bookmark"
        case .highlight: return "highlight"
        case .readingSession: return "session"
        }
    }
}

enum CloudSyncIdentifier {
    static func book(identifier: String?) -> String {
        guard let identifier, !identifier.isEmpty else {
            return "book-\(UUID().uuidString.lowercased())"
        }
        return "book-\(sha256(identifier))"
    }

    static func progress(forBookSyncID bookSyncID: String) -> String {
        "progress-\(bookSyncID)"
    }

    static func bookmark() -> String {
        "bookmark-\(UUID().uuidString.lowercased())"
    }

    static func highlight() -> String {
        "highlight-\(UUID().uuidString.lowercased())"
    }

    static func readingSession(sessionID: String) -> String {
        "session-\(sessionID)"
    }

    static func readingSessionID(from syncID: String) -> String? {
        let prefix = "session-"
        guard syncID.hasPrefix(prefix) else { return nil }
        let sessionID = String(syncID.dropFirst(prefix.count))
        return sessionID.isEmpty ? nil : sessionID
    }

    static func stableBook(identifier: String?, fallbackID: Int64) -> String {
        guard let identifier, !identifier.isEmpty else {
            return "book-legacy-\(fallbackID)"
        }
        return "book-\(sha256(identifier))"
    }

    private static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

struct SyncTombstone: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "syncTombstone"

    let recordType: String
    let syncID: String
    let deletedAt: Date
}

struct CloudRecordMetadata: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "cloudRecordMetadata"

    let recordType: String
    let syncID: String
    let systemFields: Data
}

/// Full remote records whose parent Book has not reached the local database
/// yet. Keeping the archive on disk prevents a child record from being lost if
/// CKSyncEngine splits related zone changes across fetch events or the app is
/// terminated between those events.
struct DeferredCloudRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "deferredCloudRecord"

    let recordType: String
    let syncID: String
    let payload: Data
    let receivedAt: Date
}

enum CloudSyncPreferences {
    static let enabledKey = "cloud_sync_enabled"
    static let lastSuccessfulSyncKey = "cloud_sync_last_success"
    static let stateSerializationKey = "cloud_sync_engine_state"

    static var isEnabled: Bool {
        get { isEnabled(in: .standard) }
        set { setEnabled(newValue, in: .standard) }
    }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        if defaults.object(forKey: enabledKey) == nil {
            return true
        }
        return defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(
        _ isEnabled: Bool,
        in defaults: UserDefaults,
        postNotification: Bool = true
    ) {
        defaults.set(isEnabled, forKey: enabledKey)
        if postNotification {
            NotificationCenter.default.post(name: .cloudSyncPreferenceDidChange, object: nil)
        }
    }
}

enum CloudSyncAccessPolicy {
    static var isActive: Bool {
        canSync(isEnabled: CloudSyncPreferences.isEnabled, hasProAccess: ProPurchaseManager.shared.hasProAccess)
    }

    static func canSync(isEnabled: Bool, hasProAccess: Bool) -> Bool {
        isEnabled && hasProAccess
    }
}

extension Notification.Name {
    static let cloudSyncLocalDataDidChange = Notification.Name("PagePilot.CloudSyncLocalDataDidChange")
    static let cloudSyncPreferenceDidChange = Notification.Name("PagePilot.CloudSyncPreferenceDidChange")
    static let cloudSyncStatusDidChange = Notification.Name("PagePilot.CloudSyncStatusDidChange")
    static let proAccessDidChange = Notification.Name("PagePilot.ProAccessDidChange")
}

enum CloudSyncStatus: Equatable, Sendable {
    case disabled
    case starting
    case syncing
    case queued
    case synced(Date)
    case unavailable(String)
    case failed(String, recordName: String? = nil)

    var isBusy: Bool {
        switch self {
        case .starting, .syncing:
            return true
        case .disabled, .queued, .synced, .unavailable, .failed:
            return false
        }
    }
}

struct CloudSyncMergePolicy {
    static func remoteWins(localUpdatedAt: Date, remoteUpdatedAt: Date) -> Bool {
        remoteUpdatedAt >= localUpdatedAt
    }
}

extension CKRecord {
    func encodedSystemFields() throws -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    static func fromSystemFields(_ data: Data) throws -> CKRecord? {
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }

    func archivedForDeferredMerge() throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: self, requiringSecureCoding: true)
    }

    static func fromDeferredArchive(_ data: Data) throws -> CKRecord? {
        try NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: data)
    }
}

/// The CloudKit manifest points at an immutable publication in the app's Drive
/// container. Names bind the book ID and the exact bytes, independent of title.
actor PublicationDrive {
    static let shared = PublicationDrive()
    static let cachePrefix = "PagePilotDrive/"
    private let containerURL: () -> URL?
    private let uploadConfirmed: (URL) throws -> Bool
    private let fm = FileManager.default

    init(uploadConfirmed: @escaping (URL) throws -> Bool = {
        try $0.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]).ubiquitousItemIsUploaded == true
    }, containerURL: @escaping () -> URL? = {
        FileManager.default.url(forUbiquityContainerIdentifier: CloudSyncService.containerIdentifier)
    }) {
        self.uploadConfirmed = uploadConfirmed
        self.containerURL = containerURL
    }

    private static func prefix(_ syncID: String) -> String {
        SHA256.hash(data: Data(syncID.utf8)).map { String(format: "%02x", $0) }.joined() + "-"
    }

    static func valid(_ name: String, for syncID: String) -> Bool {
        let bookPrefix = prefix(syncID)
        guard name.hasPrefix(bookPrefix) else { return false }
        return name.dropFirst(bookPrefix.count).range(
            of: #"\A[0-9a-f]{64}\.[a-z0-9]{1,12}\z"#, options: .regularExpression
        ) != nil
    }

    private func location(_ name: String, syncID: String) throws -> URL {
        guard Self.valid(name, for: syncID), let root = containerURL() else {
            throw DriveError.unavailable
        }
        return root.appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Publications", isDirectory: true).appendingPathComponent(name)
    }

    private func digest(_ source: URL, copyingTo destination: FileHandle? = nil) throws -> String {
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
            try destination?.write(contentsOf: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func publish(_ source: URL, syncID: String, fileName: String? = nil) throws -> String {
        let ext = ((fileName ?? source.lastPathComponent) as NSString).pathExtension.lowercased()
        let suffix = ext.range(of: #"^[a-z0-9]{1,12}$"#, options: .regularExpression) == nil ? "bin" : ext
        let name = try Self.prefix(syncID) + digest(source) + "." + suffix
        let url = try location(name, syncID: syncID)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try coordinated(url, writing: []) { target in
            if fm.fileExists(atPath: target.path) || fm.isUbiquitousItem(at: target) { return }
            try copyAtomically(source, to: target)
        }
        return name
    }

    func download(name: String, syncID: String, to local: URL) async throws {
        let remote = try location(name, syncID: syncID)
        // The CloudKit manifest can arrive before Drive indexes the file.
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(120))
        if !fm.fileExists(atPath: remote.path) && !fm.isUbiquitousItem(at: remote) {
            // Ask Drive immediately; it may already know the item before it appears locally.
            try? fm.startDownloadingUbiquitousItem(at: remote)
        }
        while !fm.fileExists(atPath: remote.path) && !fm.isUbiquitousItem(at: remote) {
            guard clock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(500))
        }
        if fm.isUbiquitousItem(at: remote) {
            var requested = false
            while true {
                try Task.checkCancellation()
                // Read a fresh URL so Foundation does not reuse cached resource values.
                let values = try URL(fileURLWithPath: remote.path).resourceValues(
                    forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey])
                if let error = values.ubiquitousItemDownloadingError { throw error }
                if values.ubiquitousItemDownloadingStatus == .current || values.ubiquitousItemDownloadingStatus == .downloaded { break }
                if !requested {
                    try fm.startDownloadingUbiquitousItem(at: remote)
                    requested = true
                }
                guard clock.now < deadline else { throw URLError(.timedOut) }
                try await Task.sleep(for: .milliseconds(300))
            }
        }
        try coordinated(remote, writing: nil) { source in
            guard !fm.fileExists(atPath: local.path) else { return }
            try fm.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            let staged = local.deletingLastPathComponent().appendingPathComponent(".stage-" + UUID().uuidString)
            defer { try? fm.removeItem(at: staged) }
            guard fm.createFile(atPath: staged.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let output = try FileHandle(forWritingTo: staged)
            let hash: String
            do {
                hash = try digest(source, copyingTo: output)
                try output.close()
            } catch {
                try? output.close()
                throw error
            }
            guard name.hasPrefix(Self.prefix(syncID) + hash + ".") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try fm.moveItem(at: staged, to: local)
        }
    }

    private func copyAtomically(_ source: URL, to target: URL) throws {
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".stage-" + UUID().uuidString)
        defer { try? fm.removeItem(at: temporary) }
        try fm.copyItem(at: source, to: temporary)
        try fm.moveItem(at: temporary, to: target)
    }

    func removeDownload(name: String, syncID: String, local: URL) throws {
        let remote = try location(name, syncID: syncID)
        try coordinated(remote, writing: nil) { url in
            guard try uploadConfirmed(url),
                  name.hasPrefix(Self.prefix(syncID) + (try digest(local)) + ".")
            else { throw DriveError.uploadPending }
            try fm.removeItem(at: local)
        }
        try? fm.evictUbiquitousItem(at: remote)
    }

    func delete(name: String, syncID: String) throws {
        let url = try location(name, syncID: syncID)
        do {
            try coordinated(url, writing: .forDeleting) { try fm.removeItem(at: $0) }
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {}
    }

    private func coordinated(_ url: URL, writing options: NSFileCoordinator.WritingOptions?,
                             action: (URL) throws -> Void) throws {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<Void, Error>?
        if let options {
            coordinator.coordinate(writingItemAt: url, options: options, error: &error) { item in
                result = Result { try action(item) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error) { item in
                result = Result { try action(item) }
            }
        }
        if let error { throw error }
        guard let result else { throw DriveError.unavailable }
        try result.get()
    }

    enum DriveError: LocalizedError, UserErrorConvertible {
        case unavailable, uploadPending, originalUnavailable

        var errorDescription: String? {
            userError().message
        }

        func userError() -> UserError {
            let key: String = switch self {
            case .unavailable: "drive_unavailable"
            case .uploadPending: "drive_upload_pending"
            case .originalUnavailable: "drive_no_original"
            }
            return UserError(CloudSyncL10n.text(key), cause: self)
        }
    }
}
