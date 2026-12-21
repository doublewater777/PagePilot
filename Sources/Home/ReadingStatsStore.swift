//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import UIKit
import os

extension Notification.Name {
    static let readingStatsDidChange = Notification.Name("readingStatsDidChange")
}

enum ReadingHistoryAccess {
    static func canAccess(hasProAccess: Bool) -> Bool { hasProAccess }
}

enum ReadingStatsScope: String, CaseIterable, Identifiable {
    case summary, day, week, month, year

    var id: String { rawValue }
    var title: String { homeL10n("stats_tab_" + rawValue) }
    var requiresPro: Bool { self != .day }

    var unit: Calendar.Component {
        switch self {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        case .day, .summary: return .day
        }
    }
}

struct DailyReadingStat: Codable, Identifiable {
    let dateKey: String
    var seconds: Int
    var sessions: Int
    var bookIds: [String]
    var bookSeconds: [String: Int]?
    var hourlySeconds: [Int: Int]?
    var checkpointedSessionSeconds: [String: Int]?
    var checkpointedSessionIDs: [String]?
    var checkpointedSessionObservedAt: [String: Date]?

    var id: String { dateKey }
}

private extension DailyReadingStat {
    static func empty(dateKey: String) -> DailyReadingStat {
        DailyReadingStat(dateKey: dateKey, seconds: 0, sessions: 0, bookIds: [], bookSeconds: [:], hourlySeconds: [:])
    }

    mutating func accumulate(seconds: Int, bookId: Book.Id, hour: Int) {
        self.seconds += seconds
        let bookKey = bookId.string
        if !bookIds.contains(bookKey) { bookIds.append(bookKey) }
        var perBook = bookSeconds ?? [:]
        perBook[bookKey, default: 0] += seconds
        bookSeconds = perBook
        var perHour = hourlySeconds ?? [:]
        perHour[hour, default: 0] += seconds
        hourlySeconds = perHour
    }
}

struct ReadingStatsSnapshot {
    var totalSeconds: Int = 0
    var activeDays: Int = 0
    var sessions: Int = 0
    var distinctBooks: Int = 0
    var currentStreakDays: Int = 0
    var dailyStats: [DailyReadingStat] = []

    static let empty = ReadingStatsSnapshot()
}

struct ReadingActivityDay: Identifiable {
    let date: Date
    let seconds: Int
    var id: Date { date }
}

private struct PendingFinalReadingCheckpoint: Codable {
    let sessionID: String
    let startedAt: Date
    let elapsedSeconds: Int
    let recordedAt: Date
    let bookId: Book.Id
}

struct FinalReadingCheckpointResult {
    let aggregateSaved: Bool
    let recoveryJournalSaved: Bool
    var isRecoverable: Bool { aggregateSaved || recoveryJournalSaved }
}

final class ReadingStatsStore {
    static let shared = ReadingStatsStore()
    static let minimumStreakDaySeconds = 60

    private let defaults: UserDefaults
    private let calendar: Calendar
    private let storageURL: URL
    private let finalRecoveryURL: URL
    private let decoder = JSONDecoder()
    private var foregroundObserver: NSObjectProtocol?
    private let encodeStats: ([String: DailyReadingStat]) throws -> Data
    private let signposter = OSSignposter(subsystem: "PagePilot", category: "ReadingStatsStore")

    private static let ioQueue = DispatchQueue(label: "PagePilot.ReadingStatsStore.IO", qos: .utility)
    private static var committedCache: [URL: [String: DailyReadingStat]] = [:]
    private static var transientFinals: [URL: [String: PendingFinalReadingCheckpoint]] = [:]

    private enum Keys {
        static let dailyStats = "readingStats_dailyStats"
        static let didMigrateDailyStats = "readingStats_didMigrateDailyStatsToFile"
    }

    init(
        defaults: UserDefaults = .standard,
        calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .autoupdatingCurrent
            return calendar
        }(),
        storageURL: URL? = nil,
        finalRecoveryURL: URL? = nil,
        encodeStats: @escaping ([String: DailyReadingStat]) throws -> Data = { try JSONEncoder().encode($0) }
    ) {
        self.defaults = defaults
        self.calendar = calendar
        let resolvedStorageURL = storageURL ?? Paths.library.url
            .appendingPathComponent("ReadingStats", isDirectory: true)
            .appendingPathComponent("daily-stats-v1.json", isDirectory: false)
        self.storageURL = resolvedStorageURL
        self.finalRecoveryURL = finalRecoveryURL ?? (storageURL == nil
            ? Paths.library.url.appendingPathComponent("ReadingStatsRecovery", isDirectory: true)
            : resolvedStorageURL.deletingLastPathComponent()
        ).appendingPathComponent("pending-final-v1.json")
        self.encodeStats = encodeStats

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.enqueuePendingFinalCheckpointRetry() }
        Self.ioQueue.async { [self] in _ = replayPendingFinalCheckpoints() }
    }

    deinit {
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
    }

    // MARK: - Recording & Checkpoints

    func recordReadingSession(startDate: Date, endDate: Date = Date(), bookId: Book.Id) {
        guard endDate > startDate else { return }
        var segmentStart = startDate
        while segmentStart < endDate {
            let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: segmentStart)) ?? endDate
            let segmentEnd = min(nextDay, endDate)
            recordReadingSession(seconds: Int(segmentEnd.timeIntervalSince(segmentStart).rounded()), bookId: bookId, date: segmentStart)
            segmentStart = segmentEnd
        }
    }

    @discardableResult
    func recordReadingCheckpoint(
        sessionID: String,
        startedAt: Date,
        elapsedSeconds: Int,
        recordedAt: Date,
        bookId: Book.Id
    ) -> Bool {
        let checkpoint = PendingFinalReadingCheckpoint(
            sessionID: sessionID, startedAt: startedAt, elapsedSeconds: elapsedSeconds, recordedAt: recordedAt, bookId: bookId
        )
        return Self.ioQueue.sync { commitCheckpoint(checkpoint) }
    }

    func enqueueReadingCheckpoint(
        sessionID: String,
        startedAt: Date,
        elapsedSeconds: Int,
        recordedAt: Date,
        bookId: Book.Id,
        completion: ((Bool) -> Void)? = nil
    ) {
        let checkpoint = PendingFinalReadingCheckpoint(
            sessionID: sessionID, startedAt: startedAt, elapsedSeconds: elapsedSeconds, recordedAt: recordedAt, bookId: bookId
        )
        Self.ioQueue.async {
            let success = self.commitCheckpoint(checkpoint)
            if let completion { DispatchQueue.main.async { completion(success) } }
        }
    }

    func enqueueFinalReadingCheckpoint(
        sessionID: String,
        startedAt: Date,
        elapsedSeconds: Int,
        recordedAt: Date,
        bookId: Book.Id,
        completion: @escaping (FinalReadingCheckpointResult) -> Void
    ) {
        let entry = PendingFinalReadingCheckpoint(
            sessionID: sessionID, startedAt: startedAt, elapsedSeconds: elapsedSeconds, recordedAt: recordedAt, bookId: bookId
        )
        Self.ioQueue.async {
            let journalSaved = self.stagePendingFinalCheckpoint(entry)
            let aggregateSaved = self.commitCheckpoint(entry)
            if aggregateSaved { self.removePendingFinalCheckpoint(sessionID: sessionID) }
            let result = FinalReadingCheckpointResult(aggregateSaved: aggregateSaved, recoveryJournalSaved: journalSaved)
            DispatchQueue.main.async { completion(result) }
        }
    }

    func enqueuePendingFinalCheckpointRetry() {
        Self.ioQueue.async { _ = self.replayPendingFinalCheckpoints() }
    }

    @discardableResult
    func retryPendingFinalCheckpoints() -> Bool {
        Self.ioQueue.sync { replayPendingFinalCheckpoints() }
    }

    @discardableResult
    func mergeReadingSessions(_ sessions: [ReadingSession]) -> Bool {
        guard !sessions.isEmpty else { return true }
        return Self.ioQueue.sync { commitReadingSessions(sessions) }
    }

    func enqueueMergeReadingSessions(_ sessions: [ReadingSession], completion: ((Bool) -> Void)? = nil) {
        guard !sessions.isEmpty else {
            if let completion { DispatchQueue.main.async { completion(true) } }
            return
        }
        Self.ioQueue.async {
            let success = self.commitReadingSessions(sessions)
            if let completion { DispatchQueue.main.async { completion(success) } }
        }
    }

    @discardableResult
    func recordReadingSession(seconds: Int, bookId: Book.Id, date: Date = Date()) -> Bool {
        guard seconds > 0 else { return true }
        return Self.ioQueue.sync {
            var statsByDate = loadStatsByDate()
            let key = dateKey(for: date)
            var stat = statsByDate[key] ?? .empty(dateKey: key)
            stat.sessions += 1
            stat.accumulate(seconds: seconds, bookId: bookId, hour: calendar.component(.hour, from: date))
            statsByDate[key] = stat
            return persistAndNotify(statsByDate)
        }
    }

    // MARK: - Queries

    func snapshot(for scope: ReadingStatsScope, referenceDate: Date = Date()) -> ReadingStatsSnapshot {
        let allStats = Self.ioQueue.sync { loadStatsByDate().values.sorted { $0.dateKey < $1.dateKey } }
        let filtered: [DailyReadingStat]
        switch scope {
        case .summary:
            filtered = allStats
        case .day:
            let key = dateKey(for: referenceDate)
            filtered = allStats.filter { $0.dateKey == key }
        case .week, .month, .year:
            filtered = allStats.filter {
                date(from: $0.dateKey).map { calendar.isDate($0, equalTo: referenceDate, toGranularity: scope.unit) } ?? false
            }
        }
        return ReadingStatsSnapshot(
            totalSeconds: filtered.reduce(0) { $0 + $1.seconds },
            activeDays: filtered.filter { $0.seconds > 0 }.count,
            sessions: filtered.reduce(0) { $0 + $1.sessions },
            distinctBooks: Set(filtered.flatMap(\.bookIds)).count,
            currentStreakDays: currentStreakDays(from: allStats, referenceDate: referenceDate),
            dailyStats: filtered.sorted { $0.dateKey > $1.dateKey }
        )
    }

    func todayReadingSeconds(referenceDate: Date = Date()) -> Int {
        Self.ioQueue.sync { loadStatsByDate()[dateKey(for: referenceDate)]?.seconds ?? 0 }
    }

    func recentActivity(days: Int, endingAt date: Date = Date()) -> [ReadingActivityDay] {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: date)
        let dates = (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        return Self.ioQueue.sync {
            let stats = loadStatsByDate()
            return dates.map { ReadingActivityDay(date: $0, seconds: stats[dateKey(for: $0)]?.seconds ?? 0) }
        }
    }

    // MARK: - IO Queue Internals

    private func readPendingFinalCheckpoints() throws -> [String: PendingFinalReadingCheckpoint] {
        guard FileManager.default.fileExists(atPath: finalRecoveryURL.path) else { return [:] }
        return try decoder.decode([String: PendingFinalReadingCheckpoint].self, from: try Data(contentsOf: finalRecoveryURL))
    }

    @discardableResult
    private func writePendingFinalCheckpoints(_ pending: [String: PendingFinalReadingCheckpoint]) -> Bool {
        do {
            try writeAtomic(try JSONEncoder().encode(pending), to: finalRecoveryURL)
            return true
        } catch {
            print("ReadingStatsStore: failed to persist final checkpoint journal: \(error)")
            return false
        }
    }

    @discardableResult
    private func stagePendingFinalCheckpoint(_ checkpoint: PendingFinalReadingCheckpoint) -> Bool {
        var transient = Self.transientFinals[finalRecoveryURL] ?? [:]
        transient[checkpoint.sessionID] = checkpoint
        Self.transientFinals[finalRecoveryURL] = transient
        do {
            var pending = try readPendingFinalCheckpoints()
            pending[checkpoint.sessionID] = checkpoint
            guard writePendingFinalCheckpoints(pending) else { return false }
            transient.removeValue(forKey: checkpoint.sessionID)
            Self.transientFinals[finalRecoveryURL] = transient
            return true
        } catch {
            print("ReadingStatsStore: recovery journal unavailable; not overwriting: \(error)")
            return false
        }
    }

    private func removePendingFinalCheckpoint(sessionID: String) {
        Self.transientFinals[finalRecoveryURL]?.removeValue(forKey: sessionID)
        do {
            var pending = try readPendingFinalCheckpoints()
            guard pending.removeValue(forKey: sessionID) != nil else { return }
            _ = writePendingFinalCheckpoints(pending)
        } catch {
            print("ReadingStatsStore: preserving unreadable recovery journal: \(error)")
        }
    }

    private func replayPendingFinalCheckpoints() -> Bool {
        let durable: [String: PendingFinalReadingCheckpoint]
        let journalReadable: Bool
        do {
            durable = try readPendingFinalCheckpoints()
            journalReadable = true
        } catch {
            print("ReadingStatsStore: cannot decode recovery journal; preserved for repair: \(error)")
            durable = [:]
            journalReadable = false
        }
        let pending = durable.merging(Self.transientFinals[finalRecoveryURL] ?? [:]) { _, newest in newest }
        var allSaved = journalReadable
        for checkpoint in pending.values.sorted(by: { $0.sessionID < $1.sessionID }) {
            if commitCheckpoint(checkpoint) {
                removePendingFinalCheckpoint(sessionID: checkpoint.sessionID)
            } else {
                allSaved = false
            }
        }
        return allSaved
    }

    private func commitCheckpoint(_ checkpoint: PendingFinalReadingCheckpoint) -> Bool {
        guard !checkpoint.sessionID.isEmpty, checkpoint.elapsedSeconds > 0 else { return true }
        let interval = signposter.beginInterval("CheckpointPersist")
        defer { signposter.endInterval("CheckpointPersist", interval) }

        var statsByDate = loadStatsByDate()
        guard applyCheckpointDelta(to: &statsByDate, checkpoint: checkpoint) else { return true }
        return persistAndNotify(statsByDate)
    }

    private func commitReadingSessions(_ sessions: [ReadingSession]) -> Bool {
        var statsByDate = loadStatsByDate()
        var didMutate = false
        let ordered = sessions.sorted { ($0.startedAt, $0.sessionID) < ($1.startedAt, $1.sessionID) }

        for session in ordered {
            guard !session.sessionID.isEmpty, session.durationSeconds > 0 else { continue }
            let committed = committedCursor(for: session.sessionID, in: statsByDate)
            guard session.durationSeconds > committed else { continue }

            let recordedAt: Date = (committed == 0 && session.endedAt >= session.startedAt)
                ? min(session.endedAt, session.startedAt.addingTimeInterval(TimeInterval(session.durationSeconds)))
                : session.endedAt
            let checkpoint = PendingFinalReadingCheckpoint(
                sessionID: session.sessionID,
                startedAt: session.startedAt,
                elapsedSeconds: session.durationSeconds,
                recordedAt: recordedAt,
                bookId: session.bookId
            )
            if applyCheckpointDelta(to: &statsByDate, checkpoint: checkpoint) { didMutate = true }
        }
        return didMutate ? persistAndNotify(statsByDate) : true
    }

    private func committedCursor(for sessionID: String, in statsByDate: [String: DailyReadingStat]) -> Int {
        statsByDate.values.compactMap { $0.checkpointedSessionSeconds?[sessionID] }.max() ?? 0
    }

    private func applyCheckpointDelta(
        to statsByDate: inout [String: DailyReadingStat],
        checkpoint: PendingFinalReadingCheckpoint
    ) -> Bool {
        let sessionID = checkpoint.sessionID
        let elapsedSeconds = checkpoint.elapsedSeconds
        guard !sessionID.isEmpty, elapsedSeconds > 0 else { return false }

        let existingAnchor = statsByDate.first { $0.value.checkpointedSessionSeconds?[sessionID] != nil }?.key
        let committed = committedCursor(for: sessionID, in: statsByDate)
        guard elapsedSeconds > committed else { return false }

        let delta = elapsedSeconds - committed
        let intervalStart = checkpoint.recordedAt.addingTimeInterval(-Double(delta))
        var offset = 0
        while offset < delta {
            let segmentDate = intervalStart.addingTimeInterval(TimeInterval(offset))
            let hourEnd = calendar.dateInterval(of: .hour, for: segmentDate)?.end ?? segmentDate.addingTimeInterval(3600)
            let dayEnd = calendar.dateInterval(of: .day, for: segmentDate)?.end ?? segmentDate.addingTimeInterval(86400)
            let endOffset = min(delta, max(offset + 1, Int(ceil(min(hourEnd, dayEnd).timeIntervalSince(intervalStart)))))
            let seconds = endOffset - offset
            let key = dateKey(for: segmentDate)

            var stat = statsByDate[key] ?? .empty(dateKey: key)
            var ids = stat.checkpointedSessionIDs ?? []
            if !ids.contains(sessionID) {
                ids.append(sessionID)
                stat.sessions += 1
            }
            stat.checkpointedSessionIDs = ids
            stat.accumulate(seconds: seconds, bookId: checkpoint.bookId, hour: calendar.component(.hour, from: segmentDate))
            statsByDate[key] = stat
            offset = endOffset
        }

        let anchorKey = existingAnchor ?? dateKey(for: checkpoint.startedAt)
        var anchor = statsByDate[anchorKey] ?? .empty(dateKey: anchorKey)
        var cursors = anchor.checkpointedSessionSeconds ?? [:]
        cursors[sessionID] = elapsedSeconds
        anchor.checkpointedSessionSeconds = cursors
        var observations = anchor.checkpointedSessionObservedAt ?? [:]
        observations[sessionID] = checkpoint.recordedAt
        anchor.checkpointedSessionObservedAt = observations
        statsByDate[anchorKey] = anchor
        return true
    }

    private func currentStreakDays(from stats: [DailyReadingStat], referenceDate: Date) -> Int {
        let activeDates = Set(stats.filter { $0.seconds >= Self.minimumStreakDaySeconds }.map(\.dateKey))
        var date = calendar.startOfDay(for: referenceDate)
        if !activeDates.contains(dateKey(for: date)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: date),
                  activeDates.contains(dateKey(for: yesterday)) else { return 0 }
            date = yesterday
        }
        var streak = 0
        while activeDates.contains(dateKey(for: date)) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: date) else { break }
            date = previous
        }
        return streak
    }

    private func loadStatsByDate() -> [String: DailyReadingStat] {
        if let cached = Self.committedCache[storageURL] { return cached }
        migrateUserDefaultsStatsIfNeeded()
        guard let data = try? Data(contentsOf: storageURL),
              let stats = try? decoder.decode([String: DailyReadingStat].self, from: data) else { return [:] }
        Self.committedCache[storageURL] = stats
        return stats
    }

    private func persistAndNotify(_ stats: [String: DailyReadingStat]) -> Bool {
        do {
            try writeAtomic(try encodeStats(stats), to: storageURL)
            Self.committedCache[storageURL] = stats
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .readingStatsDidChange, object: self)
            }
            return true
        } catch {
            print("ReadingStatsStore: failed to save stats: \(error)")
            return false
        }
    }

    private func migrateUserDefaultsStatsIfNeeded() {
        guard !defaults.bool(forKey: Keys.didMigrateDailyStats) else { return }
        guard let data = defaults.data(forKey: Keys.dailyStats) else {
            defaults.set(true, forKey: Keys.didMigrateDailyStats)
            return
        }
        do {
            _ = try decoder.decode([String: DailyReadingStat].self, from: data)
            try writeAtomic(data, to: storageURL)
            defaults.set(true, forKey: Keys.didMigrateDailyStats)
        } catch {
            print("ReadingStatsStore: failed to migrate stats: \(error)")
        }
    }

    private func writeAtomic(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
    }

    private func dateKey(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func date(from key: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }
}
