//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import GRDB
import ReadiumShared

struct Book: Codable {
    struct Id: EntityId { let rawValue: Int64 }

    let id: Id?
    var identifier: String?
    var title: String
    var authors: String?
    var type: String
    var url: String
    var driveFile: String?
    var coverPath: String?
    var locator: Locator? {
        didSet { progression = locator?.locations.totalProgression ?? 0 }
    }
    var progression: Double
    var created: Date
    var preferencesJSON: String?

    /// Stable identity shared by the Book record and all child records.
    var syncID: String
    /// Timestamp for the lightweight ReadingProgress record.
    var updatedAt: Date
    /// Dirty bit for ReadingProgress only.
    var needsSync: Bool
    /// Dirty bit for the publication metadata/file/cover record. Reading
    /// progress updates never flip this bit, avoiding repeated CKAsset uploads.
    var contentNeedsSync: Bool

    var mediaType: MediaType {
        MediaType(type) ?? .binary
    }

    init(
        id: Id? = nil,
        identifier: String? = nil,
        title: String,
        authors: String? = nil,
        type: String,
        url: AnyURL,
        coverPath: String? = nil,
        driveFile: String? = nil,
        locator: Locator? = nil,
        created: Date = Date(),
        preferencesJSON: String? = nil,
        syncID: String? = nil,
        updatedAt: Date? = nil,
        needsSync: Bool = true,
        contentNeedsSync: Bool = true
    ) {
        self.id = id
        self.identifier = identifier
        self.title = title
        self.authors = authors
        self.type = type
        self.url = url.string
        self.driveFile = driveFile
        self.coverPath = coverPath
        self.locator = locator
        progression = locator?.locations.totalProgression ?? 0
        self.created = created
        self.preferencesJSON = preferencesJSON
        self.syncID = syncID ?? CloudSyncIdentifier.book(identifier: identifier)
        self.updatedAt = updatedAt ?? created
        self.needsSync = needsSync
        self.contentNeedsSync = contentNeedsSync
    }

    func queueDriveRemoval(in db: GRDB.Database) throws {
        if let driveFile {
            try db.execute(sql: "INSERT OR IGNORE INTO pendingDriveRemoval (name, syncID) VALUES (?, ?)",
                           arguments: [driveFile, syncID])
        }
    }

    var cover: FileURL? {
        coverPath.map { Paths.covers.appendingPath($0, isDirectory: false) }
    }

    func absoluteURL() throws -> AbsoluteURL {
        guard let anyURL = AnyURL(string: url) else {
            throw LibraryError.bookNotFound
        }

        switch anyURL {
        case let .absolute(absURL):
            // If the absolute file URL exists on disk, use it directly.
            if let fileURL = absURL.fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                return absURL
            }

            // If it is a file URL pointing to a former container Documents/ folder,
            // remap it to the current app container Documents/ directory.
            if let fileURL = absURL.fileURL,
               let remapped = Self.remapToDocuments(fileURL: fileURL.url)
            {
                return remapped
            }

            return absURL

        case let .relative(relativeURL):
            guard let url = Paths.documents.resolve(relativeURL) else {
                throw LibraryError.bookNotFound
            }
            return url
        }
    }

    func absoluteFileURL() throws -> URL? {
        try? absoluteURL().fileURL?.url
    }

    static func isManagedPublication(_ url: URL) -> Bool {
        let root = Paths.documents.url.resolvingSymlinksInPath().standardizedFileURL.path
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root + "/")
    }

    var fileIsAvailableLocally: Bool {
        guard let file = try? absoluteFileURL() else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    func requireAvailablePublicationFile(
        fileExistsAtPath: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) throws {
        guard let fileURL = try absoluteFileURL() else { return }
        guard fileExistsAtPath(fileURL.path) else {
            throw LibraryError.bookNotFound
        }
    }

    static func remapToDocuments(fileURL: URL) -> AbsoluteURL? {
        let path = fileURL.path
        if let range = path.range(of: "/Documents/", options: .backwards) {
            let subpath = String(path[range.upperBound...])
            if !subpath.isEmpty {
                return Paths.documents.appendingPath(subpath, isDirectory: false)
            }
        }

        let filename = fileURL.lastPathComponent
        if !filename.isEmpty && filename != "/" {
            return Paths.documents.appendingPath(filename, isDirectory: false)
        }

        return nil
    }

    func preferences<P: Decodable>() throws -> P? {
        guard let data = preferencesJSON.flatMap({ $0.data(using: .utf8) }) else {
            return nil
        }
        return try JSONDecoder().decode(P.self, from: data)
    }

    mutating func setPreferences<P: Encodable>(_ preferences: P) throws {
        let data = try JSONEncoder().encode(preferences)
        preferencesJSON = String(data: data, encoding: .utf8)
    }
}

extension Book: TableRecord, FetchableRecord, PersistableRecord {
    enum Columns: String, ColumnExpression {
        case id, identifier, title, authors, type, url, coverPath, locator, progression, created, preferencesJSON
        case syncID, updatedAt, needsSync, contentNeedsSync
    }
}

final class BookRepository {
    private let db: Database

    init(db: Database) {
        self.db = db
    }

    func get(_ id: Book.Id) async throws -> Book? {
        try await db.read { db in
            try Book.fetchOne(db, key: id)
        }
    }

    func get(syncID: String) async throws -> Book? {
        guard !syncID.isEmpty else { return nil }
        return try await db.read { db in
            try Book
                .filter(Book.Columns.syncID == syncID)
                .fetchOne(db)
        }
    }

    func getByIdentifier(_ identifier: String) async throws -> Book? {
        guard !identifier.isEmpty else { return nil }
        return try await db.read { db in
            try Book
                .filter(Book.Columns.identifier == identifier)
                .fetchOne(db)
        }
    }

    func observe(_ id: Book.Id) -> AnyPublisher<Book?, Error> {
        db.observe { db in
            try Book.fetchOne(db, key: id)
        }
    }

    func all() -> AnyPublisher<[Book], Error> {
        db.observe { db in
            try Book.order(Book.Columns.created).fetchAll(db)
        }
    }

    func allSync() throws -> [Book] {
        try db.readSync { db in
            try Book.order(Book.Columns.created).fetchAll(db)
        }
    }

    func allOnce() async throws -> [Book] {
        try await db.read { db in
            try Book.order(Book.Columns.created).fetchAll(db)
        }
    }

    func count() async throws -> Int {
        try await db.read { db in
            try Book.fetchCount(db)
        }
    }

    /// Counts user-owned books excluding the built-in onboarding sample publication.
    func userBookCount() async throws -> Int {
        try await db.read { db in
            try Self.fetchUserBookCount(in: db)
        }
    }

    private static func fetchUserBookCount(in db: GRDB.Database) throws -> Int {
        try Book
            .filter(Book.Columns.identifier == nil || Book.Columns.identifier != OnboardingSamplePublication.identifier)
            .fetchCount(db)
    }

    @discardableResult
    func add(_ book: Book) async throws -> Book.Id {
        let id = try await db.write { db in
            try book.insert(db)
            return Book.Id(rawValue: db.lastInsertedRowID)
        }
        notifyCloudSync()
        PagePilotShortcuts.updateAppShortcutParameters()
        return id
    }

    @discardableResult
    func addIfWithinLimit(_ book: Book, limit: Int, hasProAccess: Bool) async throws -> Book.Id {
        let id = try await db.write { db in
            if !hasProAccess, !OnboardingSamplePublication.isSampleBook(book) {
                let count = try Self.fetchUserBookCount(in: db)
                guard count + 1 <= limit else {
                    throw LibraryError.bookLimitReached
                }
            }
            try book.insert(db)
            return Book.Id(rawValue: db.lastInsertedRowID)
        }
        notifyCloudSync()
        PagePilotShortcuts.updateAppShortcutParameters()
        return id
    }

    /// Updates a migrated sample publication's managed file URL, localized title, and cover
    /// without altering `id`, `syncID`, `locator`, `progression`, `created`, `updatedAt`,
    /// bookmarks, or highlights.
    func updateMigratedSampleBook(
        id: Book.Id,
        title: String,
        url: String,
        coverPath: String?
    ) async throws {
        try await db.write { db in
            guard var current = try Book.fetchOne(db, key: id) else {
                throw LibraryError.bookNotFound
            }
            current.title = title
            current.url = url
            current.coverPath = coverPath
            try current.save(db)
        }
    }

    /// Repair the original's location without overwriting edits made while iCloud was fetching it.
    func restoreFileReference(for snapshot: Book, path: String, driveName: String?) async throws -> Book {
        let result = try await db.write { db in
            guard let id = snapshot.id, var current = try Book.fetchOne(db, key: id),
                  current.syncID == snapshot.syncID else { throw LibraryError.bookNotFound }
            guard current.url == snapshot.url, current.driveFile == nil, !current.fileIsAvailableLocally else { return current }
            current.url = path
            current.driveFile = driveName
            if driveName == nil { current.contentNeedsSync = true }
            try current.save(db)
            return current
        }
        if result.contentNeedsSync { notifyCloudSync() }
        return result
    }

    func updateURL(id: Book.Id, url: String, restoredFile: Bool = false) async throws {
        try await db.write { db in
            try db.execute(
                sql: "UPDATE book SET url = ?, contentNeedsSync = contentNeedsSync OR ? WHERE id = ?",
                arguments: [url, restoredFile, id.rawValue]
            )
        }
        if restoredFile { notifyCloudSync() }
    }

    func remove(_ id: Book.Id) async throws {
        try await db.write { db in
            guard let book = try Book.fetchOne(db, key: id) else { return }
            let bookmarks = try Bookmark.filter(Bookmark.Columns.bookId == id).fetchAll(db)
            let highlights = try Highlight.filter(Highlight.Columns.bookId == id).fetchAll(db)
            let readingSessions = try ReadingSession
                .filter(ReadingSession.Columns.bookId == id)
                .fetchAll(db)
            let now = Date()

            for bookmark in bookmarks where !bookmark.syncID.isEmpty {
                try SyncTombstone(
                    recordType: CloudSyncRecordType.bookmark.rawValue,
                    syncID: bookmark.syncID,
                    deletedAt: now
                ).save(db)
            }
            for highlight in highlights where !highlight.syncID.isEmpty {
                try SyncTombstone(
                    recordType: CloudSyncRecordType.highlight.rawValue,
                    syncID: highlight.syncID,
                    deletedAt: now
                ).save(db)
            }
            for session in readingSessions where !session.sessionID.isEmpty {
                try SyncTombstone(
                    recordType: CloudSyncRecordType.readingSession.rawValue,
                    syncID: CloudSyncIdentifier.readingSession(sessionID: session.sessionID),
                    deletedAt: now
                ).save(db)
            }
            if !book.syncID.isEmpty {
                try SyncTombstone(
                    recordType: CloudSyncRecordType.progress.rawValue,
                    syncID: CloudSyncIdentifier.progress(forBookSyncID: book.syncID),
                    deletedAt: now
                ).save(db)
                try SyncTombstone(
                    recordType: CloudSyncRecordType.book.rawValue,
                    syncID: book.syncID,
                    deletedAt: now
                ).save(db)
            }
            try book.queueDriveRemoval(in: db)
            try Book.deleteOne(db, key: id)
        }
        notifyCloudSync()
        PagePilotShortcuts.updateAppShortcutParameters()
    }

    func saveProgress(for id: Book.Id, locator: Locator) async throws {
        let json = try locator.jsonString()
        let now = Date()

        try await db.write { db in
            try db.execute(literal: """
                UPDATE book
                   SET locator = \(json),
                       progression = \(locator.locations.totalProgression ?? 0),
                       updatedAt = \(now),
                       needsSync = 1
                 WHERE id = \(id)
            """)
        }
        notifyCloudSync()
    }

    func savePreferences<Preferences: Encodable>(_ preferences: Preferences, of id: Book.Id) async throws {
        try await db.write { db in
            guard var book = try Book.fetchOne(db, key: id) else { return }
            try book.setPreferences(preferences)
            book.updatedAt = Date()
            book.needsSync = true
            try book.save(db)
        }
        notifyCloudSync()
    }

    private func notifyCloudSync() {
        NotificationCenter.default.post(name: .cloudSyncLocalDataDidChange, object: nil)
    }
}
