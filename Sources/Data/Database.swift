//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import GRDB
import ReadiumShared

final class Database {
    convenience init(file: URL) throws {
        try self.init(writer: DatabaseQueue(path: file.path))
    }

    private let writer: DatabaseWriter

    private init(writer: DatabaseWriter) throws {
        self.writer = writer

        var migrator = DatabaseMigrator()
        migrator.registerMigration("initial") { db in
            try db.create(table: "book") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("identifier", .text)
                t.column("title", .text).notNull()
                t.column("authors", .text)
                t.column("type", .text).notNull()
                t.column("url", .text).notNull()
                t.column("coverPath", .text)
                t.column("locator", .text)
                t.column("progression", .integer).notNull().defaults(to: 0)
                t.column("created", .datetime).notNull()
                t.column("preferencesJSON", .text)
            }
            try db.create(table: "bookmark") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("bookId", .integer).references("book", onDelete: .cascade).notNull()
                t.column("locator", .text)
                t.column("progression", .double).notNull()
                t.column("created", .datetime).notNull()
            }
            try db.create(table: "highlight") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("bookId", .integer).references("book", onDelete: .cascade).notNull()
                t.column("locator", .text)
                t.column("progression", .double).notNull()
                t.column("color", .integer).notNull()
                t.column("created", .datetime).notNull()
            }
            try db.create(index: "index_highlight_progression", on: "highlight", columns: ["bookId", "progression"], ifNotExists: true)
            try db.create(index: "index_bookmark_progression", on: "bookmark", columns: ["bookId", "progression"], ifNotExists: true)
        }

        migrator.registerMigration("addHighlightNote") { db in
            try db.alter(table: "highlight") { $0.add(column: "note", .text) }
        }

        migrator.registerMigration("addOPDSFeed") { db in
            try db.create(table: "opdsFeed") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull()
                t.column("url", .text).notNull()
                t.column("created", .datetime).notNull()
            }
        }

        migrator.registerMigration("addCloudSync") { db in
            let epoch = Date(timeIntervalSince1970: 0)
            func addSyncColumns(to table: String, extra: ((TableAlteration) -> Void)? = nil) throws {
                try db.alter(table: table) { t in
                    t.add(column: "syncID", .text).notNull().defaults(to: "")
                    t.add(column: "updatedAt", .datetime).notNull().defaults(to: epoch)
                    t.add(column: "needsSync", .boolean).notNull().defaults(to: true)
                    extra?(t)
                }
            }
            try addSyncColumns(to: "book") { $0.add(column: "contentNeedsSync", .boolean).notNull().defaults(to: true) }
            try db.execute(sql: "UPDATE book SET updatedAt = created, needsSync = 1, contentNeedsSync = 1")
            try addSyncColumns(to: "bookmark")
            try db.execute(sql: "UPDATE bookmark SET updatedAt = created, needsSync = 1")
            try addSyncColumns(to: "highlight")
            try db.execute(sql: "UPDATE highlight SET updatedAt = created, needsSync = 1")

            try db.create(table: "syncTombstone") { t in
                t.column("recordType", .text).notNull()
                t.column("syncID", .text).notNull()
                t.column("deletedAt", .datetime).notNull()
                t.primaryKey(["recordType", "syncID"])
            }
            try db.create(table: "cloudRecordMetadata") { t in
                t.column("recordType", .text).notNull()
                t.column("syncID", .text).notNull()
                t.column("systemFields", .blob).notNull()
                t.primaryKey(["recordType", "syncID"])
            }
            for table in ["book", "bookmark", "highlight"] {
                try db.create(index: "index_\(table)_sync_id", on: table, columns: ["syncID"], ifNotExists: true)
            }
        }

        migrator.registerMigration("addDeferredCloudRecords") { db in
            try db.create(table: "deferredCloudRecord") { t in
                t.column("recordType", .text).notNull()
                t.column("syncID", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("receivedAt", .datetime).notNull()
                t.primaryKey(["recordType", "syncID"])
            }
        }

        migrator.registerMigration("relativizeBookURLs") { db in
            for row in try Row.fetchAll(db, sql: "SELECT id, url FROM book WHERE url LIKE '%/Documents/%' OR url LIKE 'file://%'") {
                guard let id: Int64 = row["id"], let urlString: String = row["url"],
                      case let .absolute(absURL)? = AnyURL(string: urlString), absURL.scheme == .file,
                      let range = absURL.string.range(of: "/Documents/", options: .backwards) else { continue }
                let relativePath = String(absURL.string[range.upperBound...])
                if !relativePath.isEmpty {
                    try db.execute(sql: "UPDATE book SET url = ? WHERE id = ?", arguments: [relativePath, id])
                }
            }
        }

        migrator.registerMigration("addReadingSessions") { db in
            try db.create(table: "readingSession") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("sessionID", .text).notNull().unique()
                t.column("bookId", .integer).references("book", onDelete: .cascade).notNull()
                t.column("startedAt", .datetime).notNull()
                t.column("endedAt", .datetime).notNull()
                t.column("durationSeconds", .integer).notNull()
                t.column("startProgression", .double).notNull().defaults(to: 0)
                t.column("endProgression", .double).notNull().defaults(to: 0)
                t.column("watchPageTurns", .integer).notNull().defaults(to: 0)
            }
            try db.create(index: "index_reading_session_started_at", on: "readingSession", columns: ["startedAt"], ifNotExists: true)
            try db.create(index: "index_reading_session_book_started_at", on: "readingSession", columns: ["bookId", "startedAt"], ifNotExists: true)
        }

        migrator.registerMigration("addReadingSessionCloudSync") { db in
            try db.alter(table: "readingSession") { $0.add(column: "needsSync", .boolean).notNull().defaults(to: true) }
            try db.execute(sql: "UPDATE readingSession SET needsSync = 1")
        }

        migrator.registerMigration("addDrivePublications") { db in
            try db.alter(table: "book") { $0.add(column: "driveFile", .text) }
            try db.create(table: "pendingDriveRemoval") { t in
                t.column("name", .text).primaryKey()
                t.column("syncID", .text).notNull()
            }
            try db.execute(sql: "UPDATE book SET contentNeedsSync = 1")
        }

        try migrator.migrate(writer)
    }

    func readSync<T>(_ query: (GRDB.Database) throws -> T) throws -> T { try writer.read(query) }

    func read<T>(_ query: @escaping (GRDB.Database) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            writer.asyncRead { db in
                do { cont.resume(returning: try query(db.get())) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    @discardableResult
    func write<T>(_ updates: @escaping (GRDB.Database) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            writer.asyncWrite({ try updates($0) }, completion: { _, result in cont.resume(with: result) })
        }
    }

    @discardableResult
    func writeAndNotify<T>(_ updates: @escaping (GRDB.Database) throws -> T) async throws -> T {
        let result = try await write(updates)
        Self.notifyCloudSync()
        return result
    }

    static func notifyCloudSync() {
        NotificationCenter.default.post(name: .cloudSyncLocalDataDidChange, object: nil)
    }

    func observe<T>(_ query: @escaping (GRDB.Database) throws -> T) -> AnyPublisher<T, Error> {
        ValueObservation.tracking(query).publisher(in: writer).eraseToAnyPublisher()
    }
}

extension GRDB.Database {
    func recordSyncTombstone(_ type: CloudSyncRecordType, syncID: String, at date: Date = Date()) throws {
        guard !syncID.isEmpty else { return }
        try SyncTombstone(recordType: type.rawValue, syncID: syncID, deletedAt: date).save(self)
    }
}

protocol EntityId: Codable, Hashable, RawRepresentable, ExpressibleByIntegerLiteral, CustomStringConvertible, DatabaseValueConvertible where RawValue == Int64 {}

extension EntityId {
    var string: String { String(rawValue) }
    var description: String { "\(Self.self)(\(rawValue))" }
    var databaseValue: DatabaseValue { rawValue.databaseValue }

    init?(string: String) {
        guard let rawValue = Int64(string) else { return nil }
        self.init(rawValue: rawValue)
    }

    init(integerLiteral value: Int64) { self.init(rawValue: value)! }
    init(from decoder: Decoder) throws { try self.init(rawValue: decoder.singleValueContainer().decode(Int64.self))! }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static func fromDatabaseValue(_ dbValue: DatabaseValue) -> Self? {
        Int64.fromDatabaseValue(dbValue).map(Self.init)
    }
}
