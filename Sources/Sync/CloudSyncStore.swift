//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CloudKit
import Foundation
import GRDB
import ReadiumShared

struct PendingCloudChange: Sendable {
    enum Kind: Sendable { case save, delete }

    let recordType: CloudSyncRecordType
    let syncID: String
    let kind: Kind
}

final class CloudSyncStore {
    private let db: Database
    private let drive: PublicationDrive
    private let readingStatsStore: ReadingStatsStore?

    init(db: Database, drive: PublicationDrive = .shared, readingStatsStore: ReadingStatsStore? = nil) {
        self.db = db
        self.drive = drive
        self.readingStatsStore = readingStatsStore
    }

    // MARK: - Bootstrap / durable outbox

    func prepareStableIDs() async throws {
        try await db.write { db in
            var usedBookIDs = Set(try String.fetchAll(db, sql: "SELECT syncID FROM book WHERE syncID <> ''"))
            for var book in try Book.filter(Book.Columns.syncID == "").fetchAll(db) {
                guard let id = book.id else { continue }
                var candidate = CloudSyncIdentifier.stableBook(identifier: book.identifier, fallbackID: id.rawValue)
                if usedBookIDs.contains(candidate) { candidate += "-\(id.rawValue)" }
                usedBookIDs.insert(candidate)
                book.syncID = candidate
                book.needsSync = true
                book.contentNeedsSync = true
                try book.save(db)
            }
            for var bookmark in try Bookmark.filter(Bookmark.Columns.syncID == "").fetchAll(db) {
                bookmark.syncID = CloudSyncIdentifier.bookmark()
                bookmark.needsSync = true
                try bookmark.save(db)
            }
            for var highlight in try Highlight.filter(Highlight.Columns.syncID == "").fetchAll(db) {
                highlight.syncID = CloudSyncIdentifier.highlight()
                highlight.needsSync = true
                try highlight.save(db)
            }
        }
    }

    func markEverythingDirtyAndClearServerMetadata() async throws {
        try await db.write { db in
            for sql in [
                "UPDATE book SET needsSync = 1, contentNeedsSync = 1",
                "UPDATE bookmark SET needsSync = 1",
                "UPDATE highlight SET needsSync = 1",
                "UPDATE readingSession SET needsSync = 1",
            ] { try db.execute(sql: sql) }
            try CloudRecordMetadata.deleteAll(db)
        }
    }

    func pendingChanges(limit: Int = 400) async throws -> [PendingCloudChange] {
        try await db.read { db in
            var result: [PendingCloudChange] = []
            let maxCount = max(0, limit)
            func append(_ make: (Int) throws -> [PendingCloudChange]) throws {
                let remaining = maxCount - result.count
                guard remaining > 0 else { return }
                result.append(contentsOf: try make(remaining))
            }

            try append { n in
                try SyncTombstone.order(Column("deletedAt")).limit(n).fetchAll(db).compactMap { t in
                    CloudSyncRecordType(rawValue: t.recordType).map { PendingCloudChange(recordType: $0, syncID: t.syncID, kind: .delete) }
                }
            }
            try append { n in
                try Book.filter(Book.Columns.contentNeedsSync == true && Book.Columns.syncID != "")
                    .order(Book.Columns.created).limit(n).fetchAll(db)
                    .map { PendingCloudChange(recordType: .book, syncID: $0.syncID, kind: .save) }
            }
            try append { n in
                try Book.filter(Book.Columns.needsSync == true && Book.Columns.syncID != "")
                    .order(Book.Columns.updatedAt).limit(n).fetchAll(db)
                    .map { PendingCloudChange(recordType: .progress, syncID: CloudSyncIdentifier.progress(forBookSyncID: $0.syncID), kind: .save) }
            }
            try append { n in
                try Bookmark.filter(Bookmark.Columns.needsSync == true && Bookmark.Columns.syncID != "")
                    .order(Bookmark.Columns.updatedAt).limit(n).fetchAll(db)
                    .map { PendingCloudChange(recordType: .bookmark, syncID: $0.syncID, kind: .save) }
            }
            try append { n in
                try Highlight.filter(Highlight.Columns.needsSync == true && Highlight.Columns.syncID != "")
                    .order(Highlight.Columns.updatedAt).limit(n).fetchAll(db)
                    .map { PendingCloudChange(recordType: .highlight, syncID: $0.syncID, kind: .save) }
            }
            try append { n in
                try ReadingSession.filter(ReadingSession.Columns.needsSync == true)
                    .order(ReadingSession.Columns.startedAt).limit(n).fetchAll(db)
                    .map { PendingCloudChange(recordType: .readingSession, syncID: CloudSyncIdentifier.readingSession(sessionID: $0.sessionID), kind: .save) }
            }
            return result
        }
    }

    // MARK: - Local -> CloudKit projection

    func record(for recordID: CKRecord.ID) async throws -> CKRecord? {
        let syncID = recordID.recordName
        switch CloudSyncRecordType.from(syncID: syncID) {
        case .book: return try await bookRecord(syncID: syncID, recordID: recordID)
        case .progress: return try await progressRecord(syncID: syncID, recordID: recordID)
        case .bookmark: return try await bookmarkRecord(syncID: syncID, recordID: recordID)
        case .highlight: return try await highlightRecord(syncID: syncID, recordID: recordID)
        case .readingSession: return try await readingSessionRecord(syncID: syncID, recordID: recordID)
        case nil: return nil
        }
    }

    private func baseRecord(type: CloudSyncRecordType, syncID: String, recordID: CKRecord.ID) async throws -> CKRecord {
        if let metadata = try await db.read({ try self.matching(CloudRecordMetadata.self, type: type, syncID: syncID).fetchOne($0) }),
           let record = try CKRecord.fromSystemFields(metadata.systemFields),
           record.recordID == recordID, record.recordType == type.rawValue
        {
            return record
        }
        return CKRecord(recordType: type.rawValue, recordID: recordID)
    }

    private func childRecord(
        type: CloudSyncRecordType,
        syncID: String,
        recordID: CKRecord.ID,
        bookSyncID: String
    ) async throws -> CKRecord {
        let record = try await baseRecord(type: type, syncID: syncID, recordID: recordID)
        record["schemaVersion"] = Int64(1)
        record["bookSyncID"] = bookSyncID
        record["book"] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: bookSyncID, zoneID: recordID.zoneID),
            action: .deleteSelf
        )
        return record
    }

    private func bookRecord(syncID: String, recordID: CKRecord.ID) async throws -> CKRecord? {
        guard let book = try await db.read({ try Book.filter(Book.Columns.syncID == syncID).fetchOne($0) }) else {
            return nil
        }

        let record = try await baseRecord(type: .book, syncID: syncID, recordID: recordID)
        record["schemaVersion"] = Int64(1)
        record["identifier"] = book.identifier
        record["title"] = book.title
        record["authors"] = book.authors
        record["mediaType"] = book.type
        record["sourceURL"] = Self.portableSourceURL(from: book.url)
        record["created"] = book.created

        var driveName = book.driveFile
        if let local = try book.absoluteFileURL() {
            if Book.isManagedPublication(local), FileManager.default.fileExists(atPath: local.path) {
                driveName = try await drive.publish(local, syncID: syncID)
            } else if driveName == nil {
                let legacy = try await CKContainer(identifier: CloudSyncService.containerIdentifier)
                    .privateCloudDatabase.record(for: recordID)
                if let name = Self.driveName(in: legacy) {
                    driveName = name
                } else if let asset = (legacy["publication"] as? CKAsset)?.fileURL {
                    driveName = try await drive.publish(asset, syncID: syncID, fileName: legacy["fileName"] as? String)
                } else {
                    throw LibraryError.bookNotFound
                }
            }
        }
        if let driveName {
            let stillPresent = try await db.write { db in
                guard var local = try Book.filter(Book.Columns.syncID == syncID).fetchOne(db) else {
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO pendingDriveRemoval (name, syncID) VALUES (?, ?)",
                        arguments: [driveName, syncID]
                    )
                    return false
                }
                if local.driveFile != driveName {
                    try local.queueDriveRemoval(in: db)
                    local.driveFile = driveName
                    if !local.fileIsAvailableLocally { local.url = PublicationDrive.cachePrefix + driveName }
                    try local.save(db)
                }
                return true
            }
            guard stillPresent else { return nil }
            record["schemaVersion"] = Int64(2)
            record["sourceURL"] = PublicationDrive.cachePrefix + driveName
            record["fileName"] = driveName
        }

        if let coverURL = book.cover?.url, FileManager.default.fileExists(atPath: coverURL.path) {
            record["cover"] = CKAsset(fileURL: coverURL)
            record["coverName"] = coverURL.lastPathComponent
        } else {
            record["cover"] = nil
            record["coverName"] = nil
        }
        return record
    }

    private func progressRecord(syncID: String, recordID: CKRecord.ID) async throws -> CKRecord? {
        let bookSyncID = String(syncID.dropFirst("progress-".count))
        guard !bookSyncID.isEmpty,
              let book = try await db.read({ try Book.filter(Book.Columns.syncID == bookSyncID).fetchOne($0) })
        else { return nil }

        let record = try await childRecord(type: .progress, syncID: syncID, recordID: recordID, bookSyncID: bookSyncID)
        record["locatorJSON"] = try book.locator?.jsonString()
        record["progression"] = book.progression
        record["preferencesJSON"] = book.preferencesJSON
        record["updatedAt"] = book.updatedAt
        return record
    }

    private func bookmarkRecord(syncID: String, recordID: CKRecord.ID) async throws -> CKRecord? {
        guard let (bookmark, bookSyncID) = try await db.read({ db -> (Bookmark, String)? in
            guard let item = try Bookmark.filter(Bookmark.Columns.syncID == syncID).fetchOne(db),
                  let book = try Book.fetchOne(db, key: item.bookId)
            else { return nil }
            return (item, book.syncID)
        }) else { return nil }

        let record = try await childRecord(type: .bookmark, syncID: syncID, recordID: recordID, bookSyncID: bookSyncID)
        record["locatorJSON"] = try bookmark.locator.jsonString()
        record["progression"] = bookmark.progression
        record["created"] = bookmark.created
        record["updatedAt"] = bookmark.updatedAt
        return record
    }

    private func highlightRecord(syncID: String, recordID: CKRecord.ID) async throws -> CKRecord? {
        guard let (highlight, bookSyncID) = try await db.read({ db -> (Highlight, String)? in
            guard let item = try Highlight.filter(Highlight.Columns.syncID == syncID).fetchOne(db),
                  let book = try Book.fetchOne(db, key: item.bookId)
            else { return nil }
            return (item, book.syncID)
        }) else { return nil }

        let record = try await childRecord(type: .highlight, syncID: syncID, recordID: recordID, bookSyncID: bookSyncID)
        record["locatorJSON"] = try highlight.locator.jsonString()
        record["progression"] = highlight.progression
        record["color"] = Int64(highlight.color.rawValue)
        record["note"] = highlight.note
        record["created"] = highlight.created
        record["updatedAt"] = highlight.updatedAt
        return record
    }

    private func readingSessionRecord(syncID: String, recordID: CKRecord.ID) async throws -> CKRecord? {
        guard let sessionID = CloudSyncIdentifier.readingSessionID(from: syncID),
              let (session, bookSyncID) = try await db.read({ db -> (ReadingSession, String)? in
                  guard let item = try ReadingSession.filter(ReadingSession.Columns.sessionID == sessionID).fetchOne(db),
                        let book = try Book.fetchOne(db, key: item.bookId)
                  else { return nil }
                  return (item, book.syncID)
              })
        else { return nil }

        let record = try await childRecord(type: .readingSession, syncID: syncID, recordID: recordID, bookSyncID: bookSyncID)
        record["sessionID"] = session.sessionID
        record["startedAt"] = session.startedAt
        record["endedAt"] = session.endedAt
        record["durationSeconds"] = Int64(session.durationSeconds)
        record["startProgression"] = session.startProgression
        record["endProgression"] = session.endProgression
        record["watchPageTurns"] = Int64(session.watchPageTurns)
        record["updatedAt"] = session.endedAt
        return record
    }

    // MARK: - CloudKit -> local merge

    func applyFetchedRecords(_ records: [CKRecord]) async throws -> [CKRecord.ID] {
        let ordered = records.sorted { CloudSyncRecordType.rank(for: $0.recordType) < CloudSyncRecordType.rank(for: $1.recordType) }
        var localWins: [CKRecord.ID] = []
        for record in ordered where try await applyRemoteRecord(record) {
            localWins.append(record.recordID)
        }
        localWins.append(contentsOf: try await replayDeferredRecords())
        return localWins
    }

    /// Returns true when a newer local value wins and should be sent back.
    func applyRemoteRecord(_ record: CKRecord) async throws -> Bool {
        guard let type = CloudSyncRecordType(rawValue: record.recordType) else { return false }
        let syncID = record.recordID.recordName
        if try await deletionWins(over: record, type: type) { return false }

        let localWins: Bool = switch type {
        case .book: try await applyBook(record)
        case .progress: try await applyProgress(record)
        case .bookmark: try await applyBookmark(record)
        case .highlight: try await applyHighlight(record)
        case .readingSession: try await applyReadingSession(record)
        }

        if try await db.read({ try self.matching(DeferredCloudRecord.self, type: type, syncID: syncID).fetchCount($0) > 0 }) {
            return false
        }
        let fields = try record.encodedSystemFields()
        try await db.write { db in
            try CloudRecordMetadata(recordType: type.rawValue, syncID: syncID, systemFields: fields).save(db)
            try self.matching(DeferredCloudRecord.self, type: type, syncID: syncID).deleteAll(db)
        }
        return localWins
    }

    private func deletionWins(over record: CKRecord, type: CloudSyncRecordType) async throws -> Bool {
        let syncID = record.recordID.recordName
        guard let tombstone = try await tombstone(type: type, syncID: syncID) else { return false }
        let remoteUpdatedAt = record["updatedAt"] as? Date ?? record.modificationDate ?? .distantPast
        if tombstone.deletedAt >= remoteUpdatedAt { return true }
        try await db.write { try self.matching(SyncTombstone.self, type: type, syncID: syncID).deleteAll($0) }
        return false
    }

    static func driveName(in record: CKRecord) -> String? {
        guard let path = record["sourceURL"] as? String, path.hasPrefix(PublicationDrive.cachePrefix) else { return nil }
        let name = String(path.dropFirst(PublicationDrive.cachePrefix.count))
        return PublicationDrive.valid(name, for: record.recordID.recordName) ? name : nil
    }

    private func applyBook(_ record: CKRecord) async throws -> Bool {
        let syncID = record.recordID.recordName
        guard let title = record["title"] as? String,
              let mediaType = record["mediaType"] as? String,
              let created = record["created"] as? Date
        else { return false }

        let identifier = record["identifier"] as? String
        let existing = try await db.read { try self.findLocalBook(db: $0, syncID: syncID, identifier: identifier) }

        let remoteName = Self.driveName(in: record)
        if let path = record["sourceURL"] as? String, path.hasPrefix(PublicationDrive.cachePrefix), remoteName == nil {
            throw CocoaError(.fileReadInvalidFileName)
        }

        var resolvedURL: String?
        var newPublicationURL: URL?
        if let remoteName, existing?.driveFile != nil, existing?.driveFile != remoteName {
            resolvedURL = PublicationDrive.cachePrefix + remoteName
        } else if hasReachableFile(existing) {
            if let existingURL = existing?.url {
                resolvedURL = Self.portableSourceURL(from: existingURL) ?? existingURL
            }
        } else if let name = remoteName ?? existing?.driveFile {
            resolvedURL = PublicationDrive.cachePrefix + name
        } else if let destination = try copyAsset(record["publication"] as? CKAsset, preferredName: record["fileName"] as? String, into: Paths.documents) {
            resolvedURL = (Paths.documents.relativize(destination)?.anyURL ?? destination.anyURL).string
            newPublicationURL = destination.url
        } else if let source = record["sourceURL"] as? String, let portable = Self.portableSourceURL(from: source) {
            resolvedURL = portable
        } else if let existingURL = existing?.url {
            resolvedURL = Self.portableSourceURL(from: existingURL) ?? existingURL
        }
        guard let resolvedURL, let anyURL = AnyURL(string: resolvedURL) else {
            if let newPublicationURL { try? FileManager.default.removeItem(at: newPublicationURL) }
            return false
        }

        let driveName = remoteName ?? existing?.driveFile
        let needsMigration = remoteName == nil && (driveName != nil || newPublicationURL != nil || hasReachableFile(existing))

        var coverPath = existing?.coverPath
        var newCoverURL: URL?
        if !hasReachableCover(existing),
           let destination = try copyAsset(record["cover"] as? CKAsset, preferredName: record["coverName"] as? String, into: Paths.covers)
        {
            coverPath = destination.lastPathSegment
            newCoverURL = destination.url
        }

        do {
            try await db.write { db in
                if var local = try self.findLocalBook(db: db, syncID: syncID, identifier: identifier) {
                    let oldSyncID = local.syncID
                    local.identifier = identifier
                    local.title = title
                    local.authors = record["authors"] as? String
                    local.type = mediaType
                    local.url = anyURL.string
                    local.coverPath = coverPath
                    local.syncID = syncID
                    if local.driveFile != driveName { try local.queueDriveRemoval(in: db) }
                    local.driveFile = driveName
                    local.contentNeedsSync = needsMigration
                    try local.save(db)

                    if oldSyncID != syncID, !oldSyncID.isEmpty {
                        let now = Date()
                        try SyncTombstone(recordType: CloudSyncRecordType.book.rawValue, syncID: oldSyncID, deletedAt: now).save(db)
                        try SyncTombstone(
                            recordType: CloudSyncRecordType.progress.rawValue,
                            syncID: CloudSyncIdentifier.progress(forBookSyncID: oldSyncID),
                            deletedAt: now
                        ).save(db)
                        if let localID = local.id {
                            try Bookmark.filter(Bookmark.Columns.bookId == localID).updateAll(db, Bookmark.Columns.needsSync.set(to: true))
                            try Highlight.filter(Highlight.Columns.bookId == localID).updateAll(db, Highlight.Columns.needsSync.set(to: true))
                            try ReadingSession.filter(ReadingSession.Columns.bookId == localID).updateAll(db, ReadingSession.Columns.needsSync.set(to: true))
                        }
                        local.needsSync = true
                        try local.save(db)
                    }
                } else {
                    try Book(
                        identifier: identifier,
                        title: title,
                        authors: record["authors"] as? String,
                        type: mediaType,
                        url: anyURL,
                        coverPath: coverPath,
                        driveFile: driveName,
                        created: created,
                        syncID: syncID,
                        updatedAt: created,
                        needsSync: false,
                        contentNeedsSync: needsMigration
                    ).insert(db)
                }
            }
        } catch {
            if let newPublicationURL { try? FileManager.default.removeItem(at: newPublicationURL) }
            if let newCoverURL { try? FileManager.default.removeItem(at: newCoverURL) }
            throw error
        }
        PagePilotShortcuts.updateAppShortcutParameters()
        return needsMigration
    }

    private func applyProgress(_ record: CKRecord) async throws -> Bool {
        guard let bookSyncID = record["bookSyncID"] as? String else { return false }
        guard try await ensureBookOrDefer(bookSyncID: bookSyncID, record: record) else { return false }

        let remoteUpdatedAt = record["updatedAt"] as? Date ?? record.modificationDate ?? .distantPast
        let locator = try Self.decodeLocator(record["locatorJSON"] as? String)
        let progression = (record["progression"] as? NSNumber)?.doubleValue ?? locator?.locations.totalProgression ?? 0

        return try await db.write { db in
            guard var local = try Book.filter(Book.Columns.syncID == bookSyncID).fetchOne(db) else { return false }
            if !CloudSyncMergePolicy.remoteWins(localUpdatedAt: local.updatedAt, remoteUpdatedAt: remoteUpdatedAt) {
                local.needsSync = true
                try local.save(db)
                return true
            }
            local.locator = locator
            local.progression = progression
            local.preferencesJSON = record["preferencesJSON"] as? String
            local.updatedAt = remoteUpdatedAt
            local.needsSync = false
            try local.save(db)
            return false
        }
    }

    private func applyBookmark(_ record: CKRecord) async throws -> Bool {
        let syncID = record.recordID.recordName
        guard let bookSyncID = record["bookSyncID"] as? String,
              let locator = try Self.decodeLocator(record["locatorJSON"] as? String),
              let created = record["created"] as? Date
        else { return false }
        guard try await ensureBookOrDefer(bookSyncID: bookSyncID, record: record) else { return false }

        let remoteUpdatedAt = record["updatedAt"] as? Date ?? record.modificationDate ?? created
        let progression = (record["progression"] as? NSNumber)?.doubleValue ?? locator.locations.totalProgression
        return try await db.write { db in
            guard let bookID = try Book.filter(Book.Columns.syncID == bookSyncID).fetchOne(db)?.id else { return false }
            if var local = try Bookmark.filter(Bookmark.Columns.syncID == syncID).fetchOne(db) {
                if !CloudSyncMergePolicy.remoteWins(localUpdatedAt: local.updatedAt, remoteUpdatedAt: remoteUpdatedAt) {
                    local.needsSync = true
                    try local.save(db)
                    return true
                }
                local.bookId = bookID
                local.locator = locator
                local.progression = progression
                local.created = created
                local.updatedAt = remoteUpdatedAt
                local.needsSync = false
                try local.save(db)
            } else {
                var bookmark = Bookmark(bookId: bookID, locator: locator, created: created, syncID: syncID, updatedAt: remoteUpdatedAt, needsSync: false)
                bookmark.progression = progression
                try bookmark.insert(db)
            }
            return false
        }
    }

    private func applyHighlight(_ record: CKRecord) async throws -> Bool {
        let syncID = record.recordID.recordName
        guard let bookSyncID = record["bookSyncID"] as? String,
              let locator = try Self.decodeLocator(record["locatorJSON"] as? String),
              let colorRaw = (record["color"] as? NSNumber)?.uint8Value,
              let color = HighlightColor(rawValue: colorRaw),
              let created = record["created"] as? Date
        else { return false }
        guard try await ensureBookOrDefer(bookSyncID: bookSyncID, record: record) else { return false }

        let remoteUpdatedAt = record["updatedAt"] as? Date ?? record.modificationDate ?? created
        let progression = (record["progression"] as? NSNumber)?.doubleValue ?? locator.locations.totalProgression
        let note = record["note"] as? String
        return try await db.write { db in
            guard let bookID = try Book.filter(Book.Columns.syncID == bookSyncID).fetchOne(db)?.id else { return false }
            if var local = try Highlight.filter(Highlight.Columns.syncID == syncID).fetchOne(db) {
                if !CloudSyncMergePolicy.remoteWins(localUpdatedAt: local.updatedAt, remoteUpdatedAt: remoteUpdatedAt) {
                    local.needsSync = true
                    try local.save(db)
                    return true
                }
                local.bookId = bookID
                local.locator = locator
                local.progression = progression
                local.color = color
                local.note = note
                local.created = created
                local.updatedAt = remoteUpdatedAt
                local.needsSync = false
                try local.save(db)
            } else {
                var highlight = Highlight(bookId: bookID, locator: locator, color: color, created: created, note: note, syncID: syncID, updatedAt: remoteUpdatedAt, needsSync: false)
                highlight.progression = progression
                try highlight.insert(db)
            }
            return false
        }
    }

    private func applyReadingSession(_ record: CKRecord) async throws -> Bool {
        let syncID = record.recordID.recordName
        guard let sessionID = record["sessionID"] as? String,
              CloudSyncIdentifier.readingSession(sessionID: sessionID) == syncID,
              let bookSyncID = record["bookSyncID"] as? String,
              let startedAt = record["startedAt"] as? Date,
              let endedAt = record["endedAt"] as? Date,
              let duration = (record["durationSeconds"] as? NSNumber)?.intValue,
              let startProgression = (record["startProgression"] as? NSNumber)?.doubleValue,
              let endProgression = (record["endProgression"] as? NSNumber)?.doubleValue,
              let watchPageTurns = (record["watchPageTurns"] as? NSNumber)?.intValue,
              duration > 0
        else { return false }

        if let deletedAt = try await tombstone(type: .book, syncID: bookSyncID)?.deletedAt {
            try await db.write { db in
                try SyncTombstone(recordType: CloudSyncRecordType.readingSession.rawValue, syncID: syncID, deletedAt: deletedAt).save(db)
                try self.matching(DeferredCloudRecord.self, type: .readingSession, syncID: syncID).deleteAll(db)
            }
            return false
        }

        guard try await ensureBookOrDefer(bookSyncID: bookSyncID, record: record) else { return false }

        let outcome: (localWins: Bool, mergedSession: ReadingSession?) = try await db.write { db in
            guard let bookID = try Book.filter(Book.Columns.syncID == bookSyncID).fetchOne(db)?.id else { return (false, nil) }
            if var local = try ReadingSession.filter(ReadingSession.Columns.sessionID == sessionID).fetchOne(db) {
                let matches = local.bookId == bookID
                    && local.startedAt == startedAt
                    && local.endedAt == endedAt
                    && local.durationSeconds == duration
                    && abs(local.startProgression - startProgression) < 0.000_000_1
                    && abs(local.endProgression - endProgression) < 0.000_000_1
                    && local.watchPageTurns == watchPageTurns
                local.needsSync = !matches
                try local.save(db)
                return (!matches, local)
            }
            let session = ReadingSession(
                sessionID: sessionID,
                bookId: bookID,
                startedAt: startedAt,
                endedAt: endedAt,
                measuredDurationSeconds: duration,
                startProgression: startProgression,
                endProgression: endProgression,
                watchPageTurns: watchPageTurns,
                needsSync: false
            )
            try session.insert(db)
            return (false, session)
        }

        if let mergedSession = outcome.mergedSession {
            readingStatsStore?.enqueueMergeReadingSessions([mergedSession])
        }
        return outcome.localWins
    }

    // MARK: - Deferred child records

    func replayDeferredRecords() async throws -> [CKRecord.ID] {
        let archived = try await db.read { try DeferredCloudRecord.order(Column("receivedAt")).fetchAll($0) }
        let records = try archived.compactMap { try CKRecord.fromDeferredArchive($0.payload) }
            .sorted { CloudSyncRecordType.rank(for: $0.recordType) < CloudSyncRecordType.rank(for: $1.recordType) }

        var localWins: [CKRecord.ID] = []
        for record in records {
            guard let bookSyncID = record["bookSyncID"] as? String,
                  try await hasBook(syncID: bookSyncID)
            else { continue }
            if try await applyRemoteRecord(record) { localWins.append(record.recordID) }
        }
        return localWins
    }

    private func ensureBookOrDefer(bookSyncID: String, record: CKRecord) async throws -> Bool {
        if try await hasBook(syncID: bookSyncID) { return true }
        let payload = try record.archivedForDeferredMerge()
        try await db.write { db in
            try DeferredCloudRecord(
                recordType: record.recordType,
                syncID: record.recordID.recordName,
                payload: payload,
                receivedAt: Date()
            ).save(db)
        }
        return false
    }

    // MARK: - Deletions / acknowledgements

    func applyRemoteDeletion(_ recordID: CKRecord.ID) async throws {
        let syncID = recordID.recordName
        guard let type = CloudSyncRecordType.from(syncID: syncID) else { return }

        var filesToDelete: [URL] = []
        try await db.write { db in
            switch type {
            case .book:
                if let book = try Book.filter(Book.Columns.syncID == syncID).fetchOne(db) {
                    if let file = try book.absoluteFileURL() { filesToDelete.append(file) }
                    if let cover = book.cover?.url { filesToDelete.append(cover) }
                    if let id = book.id {
                        let bookmarkIDs = try Bookmark.filter(Bookmark.Columns.bookId == id).select(Bookmark.Columns.syncID, as: String.self).fetchAll(db)
                        let highlightIDs = try Highlight.filter(Highlight.Columns.bookId == id).select(Highlight.Columns.syncID, as: String.self).fetchAll(db)
                        let sessionIDs = try ReadingSession.filter(ReadingSession.Columns.bookId == id).select(ReadingSession.Columns.sessionID, as: String.self).fetchAll(db)
                        try book.queueDriveRemoval(in: db)
                        try Book.deleteOne(db, key: id)
                        for childID in bookmarkIDs { try self.matching(CloudRecordMetadata.self, type: .bookmark, syncID: childID).deleteAll(db) }
                        for childID in highlightIDs { try self.matching(CloudRecordMetadata.self, type: .highlight, syncID: childID).deleteAll(db) }
                        for sessionID in sessionIDs {
                            try self.matching(CloudRecordMetadata.self, type: .readingSession, syncID: CloudSyncIdentifier.readingSession(sessionID: sessionID)).deleteAll(db)
                        }
                    }
                }
                try self.removeDeferredReadingSessions(db: db, bookSyncID: syncID)
                try self.matching(CloudRecordMetadata.self, type: .progress, syncID: CloudSyncIdentifier.progress(forBookSyncID: syncID)).deleteAll(db)

            case .progress:
                let bookSyncID = String(syncID.dropFirst("progress-".count))
                try Book.filter(Book.Columns.syncID == bookSyncID).updateAll(db, Book.Columns.needsSync.set(to: true))

            case .bookmark:
                try Bookmark.filter(Bookmark.Columns.syncID == syncID).deleteAll(db)

            case .highlight:
                try Highlight.filter(Highlight.Columns.syncID == syncID).deleteAll(db)

            case .readingSession:
                if let sessionID = CloudSyncIdentifier.readingSessionID(from: syncID) {
                    try ReadingSession.filter(ReadingSession.Columns.sessionID == sessionID).deleteAll(db)
                }
            }

            try self.matching(SyncTombstone.self, type: type, syncID: syncID).deleteAll(db)
            try self.matching(CloudRecordMetadata.self, type: type, syncID: syncID).deleteAll(db)
            try self.matching(DeferredCloudRecord.self, type: type, syncID: syncID).deleteAll(db)
        }

        for file in filesToDelete where isInsideAppSandbox(file) {
            try? FileManager.default.removeItem(at: file)
        }
        if type == .book { PagePilotShortcuts.updateAppShortcutParameters() }
    }

    func acknowledgeSavedRecord(_ record: CKRecord) async throws {
        guard let type = CloudSyncRecordType(rawValue: record.recordType) else { return }
        let syncID = record.recordID.recordName
        let sentUpdatedAt = record["updatedAt"] as? Date ?? .distantPast
        let fields = try record.encodedSystemFields()

        try await db.write { db in
            try CloudRecordMetadata(recordType: type.rawValue, syncID: syncID, systemFields: fields).save(db)

            switch type {
            case .book:
                if var local = try Book.filter(Book.Columns.syncID == syncID).fetchOne(db) {
                    if let name = record["fileName"] as? String, PublicationDrive.valid(name, for: syncID) {
                        if local.driveFile != name { try local.queueDriveRemoval(in: db) }
                        local.driveFile = name
                    }
                    local.contentNeedsSync = false
                    try local.save(db)
                }

            case .progress:
                let bookSyncID = String(syncID.dropFirst("progress-".count))
                if var local = try Book.filter(Book.Columns.syncID == bookSyncID).fetchOne(db), local.updatedAt <= sentUpdatedAt {
                    local.needsSync = false
                    try local.save(db)
                }

            case .bookmark:
                if var local = try Bookmark.filter(Bookmark.Columns.syncID == syncID).fetchOne(db), local.updatedAt <= sentUpdatedAt {
                    local.needsSync = false
                    try local.save(db)
                }

            case .highlight:
                if var local = try Highlight.filter(Highlight.Columns.syncID == syncID).fetchOne(db), local.updatedAt <= sentUpdatedAt {
                    local.needsSync = false
                    try local.save(db)
                }

            case .readingSession:
                if let sessionID = CloudSyncIdentifier.readingSessionID(from: syncID),
                   var local = try ReadingSession.filter(ReadingSession.Columns.sessionID == sessionID).fetchOne(db),
                   let book = try Book.fetchOne(db, key: local.bookId),
                   record["bookSyncID"] as? String == book.syncID
                {
                    local.needsSync = false
                    try local.save(db)
                }
            }
        }
    }

    func acknowledgeDeletedRecord(_ recordID: CKRecord.ID) async throws {
        let syncID = recordID.recordName
        guard let type = CloudSyncRecordType.from(syncID: syncID) else { return }
        try await db.write { db in
            try self.matching(SyncTombstone.self, type: type, syncID: syncID).deleteAll(db)
            try self.matching(CloudRecordMetadata.self, type: type, syncID: syncID).deleteAll(db)
        }
    }

    func cleanDeletedDriveFiles() async throws {
        let rows = try await db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT name, syncID FROM pendingDriveRemoval AS r
                WHERE NOT EXISTS (SELECT 1 FROM syncTombstone WHERE syncID = r.syncID)
                AND NOT EXISTS (SELECT 1 FROM book WHERE syncID = r.syncID AND (driveFile IS NULL OR driveFile = r.name OR contentNeedsSync))
                """).map { ($0["name"] as String, $0["syncID"] as String) }
        }
        for (name, id) in rows {
            try await drive.delete(name: name, syncID: id)
            try await db.write { try $0.execute(sql: "DELETE FROM pendingDriveRemoval WHERE name = ?", arguments: [name]) }
        }
    }

    func clearMetadata(for recordID: CKRecord.ID) async throws {
        let syncID = recordID.recordName
        guard let type = CloudSyncRecordType.from(syncID: syncID) else { return }
        try await db.write { try self.matching(CloudRecordMetadata.self, type: type, syncID: syncID).deleteAll($0) }
    }

    func isDeletePending(_ recordID: CKRecord.ID) async throws -> Bool {
        let syncID = recordID.recordName
        guard let type = CloudSyncRecordType.from(syncID: syncID) else { return false }
        return try await db.read { try self.matching(SyncTombstone.self, type: type, syncID: syncID).fetchCount($0) > 0 }
    }

    // MARK: - Helpers

    private func matching<R: TableRecord>(_ record: R.Type, type: CloudSyncRecordType, syncID: String) -> QueryInterfaceRequest<R> {
        record.filter(Column("recordType") == type.rawValue && Column("syncID") == syncID)
    }

    private func tombstone(type: CloudSyncRecordType, syncID: String) async throws -> SyncTombstone? {
        try await db.read { try self.matching(SyncTombstone.self, type: type, syncID: syncID).fetchOne($0) }
    }

    private func findLocalBook(db: GRDB.Database, syncID: String, identifier: String?) throws -> Book? {
        if let exact = try Book.filter(Book.Columns.syncID == syncID).fetchOne(db) { return exact }
        guard let identifier, !identifier.isEmpty else { return nil }
        return try Book.filter(Book.Columns.identifier == identifier).fetchOne(db)
    }

    private func removeDeferredReadingSessions(db: GRDB.Database, bookSyncID: String) throws {
        let deferred = try DeferredCloudRecord.filter(Column("recordType") == CloudSyncRecordType.readingSession.rawValue).fetchAll(db)
        for item in deferred {
            guard let record = try? CKRecord.fromDeferredArchive(item.payload),
                  record["bookSyncID"] as? String == bookSyncID
            else { continue }
            try DeferredCloudRecord.filter(Column("recordType") == item.recordType && Column("syncID") == item.syncID).deleteAll(db)
        }
    }

    private func hasBook(syncID: String) async throws -> Bool {
        try await db.read { try Book.filter(Book.Columns.syncID == syncID).fetchCount($0) > 0 }
    }

    private func copyAsset(_ asset: CKAsset?, preferredName: String?, into folder: FileURL) throws -> FileURL? {
        guard let assetURL = asset?.fileURL else { return nil }
        let name = safeFilename(preferredName ?? UUID().uuidString)
        let destination = folder.appendingUniquePathComponent(name)
        try FileManager.default.copyItem(at: assetURL, to: destination.url)
        return destination
    }

    static func decodeLocator(_ json: String?) throws -> Locator? {
        try json.map { try Locator(jsonString: $0) }
    }

    static func portableSourceURL(from urlString: String) -> String? {
        guard let anyURL = AnyURL(string: urlString) else { return nil }
        switch anyURL {
        case .relative:
            return urlString
        case let .absolute(absURL):
            if absURL.scheme != .file { return urlString }
            if let rel = Paths.documents.relativize(absURL) { return rel.string }
            let raw = absURL.string
            if let range = raw.range(of: "/Documents/", options: .backwards) {
                let subpath = String(raw[range.upperBound...])
                return subpath.isEmpty ? nil : subpath
            }
            return nil
        }
    }

    private func hasReachableFile(_ book: Book?) -> Bool {
        guard let book, let fileURL = try? book.absoluteFileURL() else { return false }
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    private func hasReachableCover(_ book: Book?) -> Bool {
        guard let url = book?.cover?.url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func safeFilename(_ filename: String) -> String {
        let value = URL(fileURLWithPath: filename).lastPathComponent
        return value.isEmpty ? UUID().uuidString : value
    }

    private func isInsideAppSandbox(_ url: URL) -> Bool {
        let home = Paths.home.url.standardizedFileURL.path
        let candidate = url.standardizedFileURL.path
        return candidate == home || candidate.hasPrefix(home + "/")
    }
}
