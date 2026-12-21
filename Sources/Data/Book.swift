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
    var syncID: String
    var updatedAt: Date
    var needsSync: Bool
    var contentNeedsSync: Bool

    var mediaType: MediaType { MediaType(type) ?? .binary }
    var cover: FileURL? { coverPath.map { Paths.covers.appendingPath($0, isDirectory: false) } }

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
            try db.execute(sql: "INSERT OR IGNORE INTO pendingDriveRemoval (name, syncID) VALUES (?, ?)", arguments: [driveFile, syncID])
        }
    }

    func absoluteURL() throws -> AbsoluteURL {
        guard let anyURL = AnyURL(string: url) else { throw LibraryError.bookNotFound }
        switch anyURL {
        case let .absolute(absURL):
            if let fileURL = absURL.fileURL {
                if FileManager.default.fileExists(atPath: fileURL.path) { return absURL }
                if let remapped = Self.remapToDocuments(fileURL: fileURL.url) { return remapped }
            }
            return absURL
        case let .relative(relativeURL):
            guard let resolved = Paths.documents.resolve(relativeURL) else { throw LibraryError.bookNotFound }
            return resolved
        }
    }

    func absoluteFileURL() throws -> URL? { try? absoluteURL().fileURL?.url }

    static func isManagedPublication(_ url: URL) -> Bool {
        let root = Paths.documents.url.resolvingSymlinksInPath().standardizedFileURL.path
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root + "/")
    }

    var fileIsAvailableLocally: Bool {
        (try? absoluteFileURL()).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    func requireAvailablePublicationFile(
        fileExistsAtPath: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) throws {
        guard let fileURL = try absoluteFileURL() else { return }
        guard fileExistsAtPath(fileURL.path) else { throw LibraryError.bookNotFound }
    }

    static func remapToDocuments(fileURL: URL) -> AbsoluteURL? {
        let path = fileURL.path
        if let range = path.range(of: "/Documents/", options: .backwards) {
            let subpath = String(path[range.upperBound...])
            if !subpath.isEmpty { return Paths.documents.appendingPath(subpath, isDirectory: false) }
        }
        let filename = fileURL.lastPathComponent
        return (!filename.isEmpty && filename != "/") ? Paths.documents.appendingPath(filename, isDirectory: false) : nil
    }

    func preferences<P: Decodable>() throws -> P? {
        guard let data = preferencesJSON?.data(using: .utf8) else { return nil }
        return try JSONDecoder().decode(P.self, from: data)
    }

    mutating func setPreferences<P: Encodable>(_ preferences: P) throws {
        preferencesJSON = String(data: try JSONEncoder().encode(preferences), encoding: .utf8)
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

    init(db: Database) { self.db = db }

    func get(_ id: Book.Id) async throws -> Book? {
        try await db.read { try Book.fetchOne($0, key: id) }
    }

    func get(syncID: String) async throws -> Book? {
        guard !syncID.isEmpty else { return nil }
        return try await db.read { try Book.filter(Book.Columns.syncID == syncID).fetchOne($0) }
    }

    func getByIdentifier(_ identifier: String) async throws -> Book? {
        guard !identifier.isEmpty else { return nil }
        return try await db.read { try Book.filter(Book.Columns.identifier == identifier).fetchOne($0) }
    }

    func observe(_ id: Book.Id) -> AnyPublisher<Book?, Error> {
        db.observe { try Book.fetchOne($0, key: id) }
    }

    func all() -> AnyPublisher<[Book], Error> {
        db.observe { try Book.order(Book.Columns.created).fetchAll($0) }
    }

    func allSync() throws -> [Book] {
        try db.readSync { try Book.order(Book.Columns.created).fetchAll($0) }
    }

    func allOnce() async throws -> [Book] {
        try await db.read { try Book.order(Book.Columns.created).fetchAll($0) }
    }

    func count() async throws -> Int {
        try await db.read { try Book.fetchCount($0) }
    }

    /// Counts user-owned books excluding the built-in onboarding sample publication.
    func userBookCount() async throws -> Int {
        try await db.read(Self.fetchUserBookCount)
    }

    private static func fetchUserBookCount(in db: GRDB.Database) throws -> Int {
        try Book
            .filter(Book.Columns.identifier == nil || Book.Columns.identifier != OnboardingSamplePublication.identifier)
            .fetchCount(db)
    }

    @discardableResult
    func add(_ book: Book) async throws -> Book.Id {
        try await insertBook(book)
    }

    @discardableResult
    func addIfWithinLimit(_ book: Book, limit: Int, hasProAccess: Bool) async throws -> Book.Id {
        try await insertBook(book) { db in
            if !hasProAccess, !OnboardingSamplePublication.isSampleBook(book),
               try Self.fetchUserBookCount(in: db) + 1 > limit {
                throw LibraryError.bookLimitReached
            }
        }
    }

    private func insertBook(_ book: Book, validate: @escaping (GRDB.Database) throws -> Void = { _ in }) async throws -> Book.Id {
        let id = try await db.writeAndNotify { db in
            try validate(db)
            try book.insert(db)
            return Book.Id(rawValue: db.lastInsertedRowID)
        }
        PagePilotShortcuts.updateAppShortcutParameters()
        return id
    }

    func updateMigratedSampleBook(id: Book.Id, title: String, url: String, coverPath: String?) async throws {
        try await db.write { db in
            guard var current = try Book.fetchOne(db, key: id) else { throw LibraryError.bookNotFound }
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
        if result.contentNeedsSync { Database.notifyCloudSync() }
        return result
    }

    func updateURL(id: Book.Id, url: String, restoredFile: Bool = false) async throws {
        try await db.write { db in
            try db.execute(
                sql: "UPDATE book SET url = ?, contentNeedsSync = contentNeedsSync OR ? WHERE id = ?",
                arguments: [url, restoredFile, id.rawValue]
            )
        }
        if restoredFile { Database.notifyCloudSync() }
    }

    func remove(_ id: Book.Id) async throws {
        try await db.writeAndNotify { db in
            guard let book = try Book.fetchOne(db, key: id) else { return }
            let now = Date()
            for bookmark in try Bookmark.filter(Bookmark.Columns.bookId == id).fetchAll(db) {
                try db.recordSyncTombstone(.bookmark, syncID: bookmark.syncID, at: now)
            }
            for highlight in try Highlight.filter(Highlight.Columns.bookId == id).fetchAll(db) {
                try db.recordSyncTombstone(.highlight, syncID: highlight.syncID, at: now)
            }
            for session in try ReadingSession.filter(ReadingSession.Columns.bookId == id).fetchAll(db) where !session.sessionID.isEmpty {
                try db.recordSyncTombstone(.readingSession, syncID: CloudSyncIdentifier.readingSession(sessionID: session.sessionID), at: now)
            }
            if !book.syncID.isEmpty {
                try db.recordSyncTombstone(.progress, syncID: CloudSyncIdentifier.progress(forBookSyncID: book.syncID), at: now)
                try db.recordSyncTombstone(.book, syncID: book.syncID, at: now)
            }
            try book.queueDriveRemoval(in: db)
            try Book.deleteOne(db, key: id)
        }
        PagePilotShortcuts.updateAppShortcutParameters()
    }

    func saveProgress(for id: Book.Id, locator: Locator) async throws {
        let json = try locator.jsonString()
        let now = Date()
        try await db.writeAndNotify { db in
            try db.execute(literal: """
                UPDATE book
                   SET locator = \(json),
                       progression = \(locator.locations.totalProgression ?? 0),
                       updatedAt = \(now),
                       needsSync = 1
                 WHERE id = \(id)
            """)
        }
    }

    func savePreferences<Preferences: Encodable>(_ preferences: Preferences, of id: Book.Id) async throws {
        try await db.writeAndNotify { db in
            guard var book = try Book.fetchOne(db, key: id) else { return }
            try book.setPreferences(preferences)
            book.updatedAt = Date()
            book.needsSync = true
            try book.save(db)
        }
    }
}
