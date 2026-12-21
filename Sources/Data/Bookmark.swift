//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import GRDB
import ReadiumShared

struct Bookmark: Codable {
    struct Id: EntityId { let rawValue: Int64 }

    let id: Id?
    var bookId: Book.Id
    var locator: Locator
    var progression: Double?
    var created: Date = .init()
    var syncID: String
    var updatedAt: Date
    var needsSync: Bool

    init(
        id: Id? = nil,
        bookId: Book.Id,
        locator: Locator,
        created: Date = Date(),
        syncID: String? = nil,
        updatedAt: Date? = nil,
        needsSync: Bool = true
    ) {
        self.id = id
        self.bookId = bookId
        self.locator = locator
        progression = locator.locations.totalProgression
        self.created = created
        self.syncID = syncID ?? CloudSyncIdentifier.bookmark()
        self.updatedAt = updatedAt ?? created
        self.needsSync = needsSync
    }
}

extension Bookmark: TableRecord, FetchableRecord, PersistableRecord {
    enum Columns: String, ColumnExpression {
        case id, bookId, locator, progression, created, syncID, updatedAt, needsSync
    }
}

final class BookmarkRepository {
    private let db: Database

    init(db: Database) { self.db = db }

    func all(for bookId: Book.Id) -> AnyPublisher<[Bookmark], Error> {
        db.observe { try Bookmark.filter(Bookmark.Columns.bookId == bookId).order(Bookmark.Columns.progression).fetchAll($0) }
    }

    @discardableResult
    func add(_ bookmark: Bookmark) async throws -> Bookmark.Id {
        try await db.writeAndNotify { db in
            try bookmark.insert(db)
            return Bookmark.Id(rawValue: db.lastInsertedRowID)
        }
    }

    func remove(_ id: Bookmark.Id) async throws {
        try await db.writeAndNotify { db in
            guard let bookmark = try Bookmark.fetchOne(db, key: id) else { return }
            try db.recordSyncTombstone(.bookmark, syncID: bookmark.syncID)
            try Bookmark.deleteOne(db, key: id)
        }
    }

    func distinctBookIds() async throws -> [Book.Id] {
        try await db.read { try Bookmark.select(Bookmark.Columns.bookId, as: Book.Id.self).distinct().fetchAll($0) }
    }

    func count(for bookId: Book.Id) async throws -> Int {
        try await db.read { try Bookmark.filter(Bookmark.Columns.bookId == bookId).fetchCount($0) }
    }
}

extension Bookmark: Hashable {}
