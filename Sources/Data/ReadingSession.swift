//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import GRDB

struct ReadingSession: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "readingSession"

    struct Id: EntityId { let rawValue: Int64 }

    let id: Id?
    let sessionID: String
    let bookId: Book.Id
    let startedAt: Date
    let endedAt: Date
    let durationSeconds: Int
    let startProgression: Double
    let endProgression: Double
    let watchPageTurns: Int
    var needsSync: Bool

    var progressDelta: Double { max(0, endProgression - startProgression) }

    init(
        id: Id? = nil,
        sessionID: String = UUID().uuidString.lowercased(),
        bookId: Book.Id,
        startedAt: Date,
        endedAt: Date,
        measuredDurationSeconds: Int? = nil,
        startProgression: Double,
        endProgression: Double,
        watchPageTurns: Int,
        needsSync: Bool = true
    ) {
        self.id = id
        self.sessionID = sessionID
        self.bookId = bookId
        self.startedAt = startedAt
        self.endedAt = endedAt
        durationSeconds = max(0, measuredDurationSeconds ?? Int(endedAt.timeIntervalSince(startedAt).rounded()))
        self.startProgression = min(max(startProgression, 0), 1)
        self.endProgression = min(max(endProgression, 0), 1)
        self.watchPageTurns = max(0, watchPageTurns)
        self.needsSync = needsSync
    }

    enum Columns: String, ColumnExpression {
        case id, sessionID, bookId, startedAt, endedAt, durationSeconds, startProgression, endProgression, watchPageTurns, needsSync
    }
}

struct ReadingPaceEstimate {
    let progressPerActiveMinute: Double
    let remainingActiveMinutes: Double
    let approximateFinishDate: Date?
}

enum ReadingPaceEstimateResult {
    case insufficientData
    case estimate(ReadingPaceEstimate)
}

enum ReadingPaceCalculator {
    static let minimumSessionCount = 3
    static let minimumActiveSeconds = 20 * 60
    static let minimumForwardProgress = 0.05
    static let recentSessionLimit = 20
    static let recentPositiveSessionLimit = 10
    static let recentDailyWindowDays = 7
    static let minimumRecentActiveDaysForFinishDate = 3

    static func estimate(
        sessions: [ReadingSession],
        currentProgression: Double,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ReadingPaceEstimateResult {
        let ordered = sessions
            .filter { $0.durationSeconds > 0 }
            .sorted { $0.startedAt == $1.startedAt ? $0.sessionID > $1.sessionID : $0.startedAt > $1.startedAt }

        let recent = ordered.prefix(recentSessionLimit)
        let activeSeconds = recent.reduce(0) { $0 + $1.durationSeconds }
        let forwardProgress = recent.reduce(0.0) { $0 + $1.progressDelta }
        guard recent.count >= minimumSessionCount,
              activeSeconds >= minimumActiveSeconds,
              forwardProgress + 0.000_000_1 >= minimumForwardProgress else { return .insufficientData }

        let positive = ordered.filter { $0.progressDelta > 0.000_1 }.prefix(recentPositiveSessionLimit)
        let positiveSeconds = positive.reduce(0) { $0 + $1.durationSeconds }
        let positiveProgress = positive.reduce(0.0) { $0 + $1.progressDelta }
        guard positiveSeconds > 0, positiveProgress > 0 else { return .insufficientData }

        let progressPerActiveMinute = positiveProgress / (Double(positiveSeconds) / 60.0)
        guard progressPerActiveMinute.isFinite, progressPerActiveMinute > 0 else { return .insufficientData }

        let remainingActiveMinutes = (1 - min(max(currentProgression, 0), 1)) / progressPerActiveMinute
        return .estimate(ReadingPaceEstimate(
            progressPerActiveMinute: progressPerActiveMinute,
            remainingActiveMinutes: remainingActiveMinutes,
            approximateFinishDate: approximateFinishDate(
                sessions: ordered, remainingActiveMinutes: remainingActiveMinutes, now: now, calendar: calendar
            )
        ))
    }

    private static func approximateFinishDate(
        sessions: [ReadingSession],
        remainingActiveMinutes: Double,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        let today = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .day, value: -(recentDailyWindowDays - 1), to: today),
              let windowEnd = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }

        let recentDaily = sessions.filter { $0.startedAt >= windowStart && $0.startedAt < windowEnd }
        let activeDays = Set(recentDaily.map { calendar.startOfDay(for: $0.startedAt) })
        guard activeDays.count >= minimumRecentActiveDaysForFinishDate else { return nil }

        let averageMinutesPerDay = Double(recentDaily.reduce(0) { $0 + $1.durationSeconds }) / 60.0 / Double(recentDailyWindowDays)
        guard averageMinutesPerDay > 0 else { return nil }

        let calendarDaysRemaining = remainingActiveMinutes / averageMinutesPerDay
        guard calendarDaysRemaining.isFinite else { return nil }
        return now.addingTimeInterval(max(0, calendarDaysRemaining) * 86_400)
    }
}

final class ReadingSessionRepository {
    private let db: Database

    init(db: Database) { self.db = db }

    @discardableResult
    func add(_ session: ReadingSession) async throws -> ReadingSession.Id? {
        guard session.durationSeconds > 0 else { return nil }
        return try await db.writeAndNotify { db in
            try session.insert(db)
            return ReadingSession.Id(rawValue: db.lastInsertedRowID)
        }
    }

    func recent(limit: Int = 20) async throws -> [ReadingSession] {
        try await fetchRecent(for: nil, limit: limit)
    }

    func recent(for bookId: Book.Id, limit: Int = 20) async throws -> [ReadingSession] {
        try await fetchRecent(for: bookId, limit: limit)
    }

    private func fetchRecent(for bookId: Book.Id?, limit: Int) async throws -> [ReadingSession] {
        let limit = max(1, limit)
        return try await db.read { db in
            let request = bookId.map { ReadingSession.filter(ReadingSession.Columns.bookId == $0) } ?? ReadingSession.all()
            return try request.order(ReadingSession.Columns.startedAt.desc).limit(limit).fetchAll(db)
        }
    }

    func all() async throws -> [ReadingSession] {
        try await db.read { try ReadingSession.order(ReadingSession.Columns.startedAt.asc).fetchAll($0) }
    }

    func count() async throws -> Int {
        try await db.read { try ReadingSession.fetchCount($0) }
    }
}
