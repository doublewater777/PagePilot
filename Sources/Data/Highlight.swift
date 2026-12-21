//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import GRDB
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

enum HighlightColor: UInt8, Codable, SQLExpressible {
    case red = 1, green = 2, blue = 3, yellow = 4
}

extension HighlightColor {
    var uiColor: UIColor {
        switch self {
        case .red: return UIColor(red: 239 / 255, green: 108 / 255, blue: 124 / 255, alpha: 1)
        case .green: return UIColor(red: 78 / 255, green: 194 / 255, blue: 139 / 255, alpha: 1)
        case .blue: return UIColor(red: 90 / 255, green: 156 / 255, blue: 245 / 255, alpha: 1)
        case .yellow: return UIColor(red: 245 / 255, green: 200 / 255, blue: 66 / 255, alpha: 1)
        }
    }

    var swiftUIColor: SwiftUI.Color { SwiftUI.Color(uiColor: uiColor) }

    var accessibilityName: String {
        switch self {
        case .red: return NSLocalizedString("reader_highlight_color_red", comment: "")
        case .green: return NSLocalizedString("reader_highlight_color_green", comment: "")
        case .blue: return NSLocalizedString("reader_highlight_color_blue", comment: "")
        case .yellow: return NSLocalizedString("reader_highlight_color_yellow", comment: "")
        }
    }
}

struct Highlight: Codable {
    struct Id: EntityId { let rawValue: Int64 }

    let id: Id?
    var bookId: Book.Id
    var locator: Locator
    var color: HighlightColor
    var created: Date = .init()
    var progression: Double?
    var note: String?
    var syncID: String
    var updatedAt: Date
    var needsSync: Bool

    init(
        id: Id? = nil,
        bookId: Book.Id,
        locator: Locator,
        color: HighlightColor,
        created: Date = Date(),
        note: String? = nil,
        syncID: String? = nil,
        updatedAt: Date? = nil,
        needsSync: Bool = true
    ) {
        self.id = id
        self.bookId = bookId
        self.locator = locator
        progression = locator.locations.totalProgression
        self.color = color
        self.created = created
        self.note = note
        self.syncID = syncID ?? CloudSyncIdentifier.highlight()
        self.updatedAt = updatedAt ?? created
        self.needsSync = needsSync
    }
}

extension Highlight: TableRecord, FetchableRecord, PersistableRecord {
    enum Columns: String, ColumnExpression {
        case id, bookId, locator, color, created, progression, note, syncID, updatedAt, needsSync
    }
}

struct HighlightNotFoundError: Error {}

final class HighlightRepository {
    private let db: Database

    init(db: Database) { self.db = db }

    func all(for bookId: Book.Id) -> AnyPublisher<[Highlight], Error> {
        db.observe { try Highlight.filter(Highlight.Columns.bookId == bookId).order(Highlight.Columns.progression).fetchAll($0) }
    }

    func highlight(for highlightId: Highlight.Id) -> AnyPublisher<Highlight, Error> {
        db.observe { try Highlight.filter(Highlight.Columns.id == highlightId).fetchOne($0).orThrow(HighlightNotFoundError()) }
    }

    @discardableResult
    func add(_ highlight: Highlight) async throws -> Highlight.Id {
        try await db.writeAndNotify { db in
            try highlight.insert(db)
            return Highlight.Id(rawValue: db.lastInsertedRowID)
        }
    }

    func update(_ id: Highlight.Id, color: HighlightColor) async throws {
        try await update(id, Highlight.Columns.color.set(to: color))
    }

    func update(_ id: Highlight.Id, note: String?) async throws {
        try await update(id, Highlight.Columns.note.set(to: note))
    }

    private func update(_ id: Highlight.Id, _ assignment: ColumnAssignment) async throws {
        try await db.writeAndNotify { db in
            try Highlight.filter(Highlight.Columns.id == id).updateAll(
                db, onConflict: nil, assignment,
                Highlight.Columns.updatedAt.set(to: Date()),
                Highlight.Columns.needsSync.set(to: true)
            )
        }
    }

    func remove(_ id: Highlight.Id) async throws {
        try await db.writeAndNotify { db in
            guard let highlight = try Highlight.fetchOne(db, key: id) else { return }
            try db.recordSyncTombstone(.highlight, syncID: highlight.syncID)
            try Highlight.deleteOne(db, key: id)
        }
    }

    func distinctBookIds() async throws -> [Book.Id] {
        try await db.read { try Highlight.select(Highlight.Columns.bookId, as: Book.Id.self).distinct().fetchAll($0) }
    }

    func count(for bookId: Book.Id) async throws -> Int {
        try await db.read { try Highlight.filter(Highlight.Columns.bookId == bookId).fetchCount($0) }
    }

    func allOnce(for bookId: Book.Id? = nil) async throws -> [Highlight] {
        try await db.read { db in
            if let bookId {
                return try Highlight.filter(Highlight.Columns.bookId == bookId).order(Highlight.Columns.progression).fetchAll(db)
            }
            return try Highlight.order(Highlight.Columns.created.desc).fetchAll(db)
        }
    }

    func totalCount() async throws -> Int {
        try await db.read { try Highlight.fetchCount($0) }
    }
}

extension Highlight: Hashable {}
