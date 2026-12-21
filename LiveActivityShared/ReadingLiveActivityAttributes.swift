//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation

struct ReadingLiveActivityAttributes: Codable {
    struct ContentState: Codable, Hashable {
        let title: String
        let progression: Double
    }

    let sessionID: String
    let startedAt: Date
}

#if !targetEnvironment(macCatalyst)
extension ReadingLiveActivityAttributes: ActivityAttributes {}
#endif

// MARK: - Home & Lock Screen Widget Shared Snapshot

struct PagePilotWidgetQuote: Codable, Hashable, Identifiable {
    let id: String
    let text: String
    let bookTitle: String
    let author: String?
}

struct PagePilotWidgetSnapshot: Codable, Equatable {
    let todayReadingSeconds: Int
    let dailyGoalMinutes: Int
    let streakDays: Int
    let bookTitle: String?
    let bookAuthor: String?
    let bookProgression: Double
    let hasBookCover: Bool
    let quotes: [PagePilotWidgetQuote]
    let languageCode: String
    let updatedAt: Date

    func effectiveTodayReadingSeconds(now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard calendar.isDate(updatedAt, inSameDayAs: now) else { return 0 }
        return max(0, todayReadingSeconds)
    }

    func effectiveTodayMinutes(now: Date = Date(), calendar: Calendar = .current) -> Int {
        effectiveTodayReadingSeconds(now: now, calendar: calendar) / 60
    }

    func effectiveGoalProgress(now: Date = Date(), calendar: Calendar = .current) -> Double {
        let goalSeconds = Double(max(1, dailyGoalMinutes) * 60)
        let today = Double(effectiveTodayReadingSeconds(now: now, calendar: calendar))
        return min(max(today / goalSeconds, 0.0), 1.0)
    }

    var clampedBookProgression: Double {
        min(max(bookProgression, 0.0), 1.0)
    }

    static func placeholder(languageCode: String = Locale.preferredLanguages.first ?? "zh-Hans") -> PagePilotWidgetSnapshot {
        let lang = languageCode.lowercased()
        let isChinese = lang.hasPrefix("zh")
        return PagePilotWidgetSnapshot(
            todayReadingSeconds: 24 * 60,
            dailyGoalMinutes: 30,
            streakDays: 12,
            bookTitle: isChinese ? "人类简史" : "Sapiens",
            bookAuthor: isChinese ? "尤瓦尔·赫拉利" : "Yuval Noah Harari",
            bookProgression: 0.42,
            hasBookCover: false,
            quotes: [
                PagePilotWidgetQuote(
                    id: "placeholder-1",
                    text: isChinese ? "凡是过去，皆为序章。" : "What’s past is prologue.",
                    bookTitle: isChinese ? "暴风雨" : "The Tempest",
                    author: isChinese ? "莎士比亚" : "Shakespeare"
                ),
            ],
            languageCode: languageCode,
            updatedAt: Date()
        )
    }
}

enum PagePilotWidgetSharedStore {
    static let appGroupIdentifier = "group.com.panyang.PagePilot"
    static let snapshotKey = "pagepilot.widget.snapshot.v1"
    static let coverFileName = "widget-continue-cover.jpg"

    static func userDefaults(suiteName: String = appGroupIdentifier) -> UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    static func containerURL(
        groupIdentifier: String = appGroupIdentifier,
        fileManager: FileManager = .default
    ) -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)
    }

    static func coverFileURL(
        groupIdentifier: String = appGroupIdentifier,
        fileManager: FileManager = .default
    ) -> URL? {
        containerURL(groupIdentifier: groupIdentifier, fileManager: fileManager)?
            .appendingPathComponent(coverFileName, isDirectory: false)
    }

    static func save(
        _ snapshot: PagePilotWidgetSnapshot,
        coverJPEGData: Data?,
        defaults: UserDefaults? = userDefaults(),
        coverURL: URL? = coverFileURL()
    ) {
        var coverSaved = false
        if let coverURL {
            if let coverJPEGData, !coverJPEGData.isEmpty {
                do {
                    try coverJPEGData.write(to: coverURL, options: .atomic)
                    coverSaved = true
                } catch {
                    try? FileManager.default.removeItem(at: coverURL)
                }
            } else {
                try? FileManager.default.removeItem(at: coverURL)
            }
        }

        let persisted = PagePilotWidgetSnapshot(
            todayReadingSeconds: snapshot.todayReadingSeconds,
            dailyGoalMinutes: snapshot.dailyGoalMinutes,
            streakDays: snapshot.streakDays,
            bookTitle: snapshot.bookTitle,
            bookAuthor: snapshot.bookAuthor,
            bookProgression: snapshot.bookProgression,
            hasBookCover: coverSaved,
            quotes: snapshot.quotes,
            languageCode: snapshot.languageCode,
            updatedAt: snapshot.updatedAt
        )
        guard let defaults, let data = try? JSONEncoder().encode(persisted) else { return }
        defaults.set(data, forKey: snapshotKey)
    }

    static func load(defaults: UserDefaults? = userDefaults()) -> PagePilotWidgetSnapshot? {
        guard let data = defaults?.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(PagePilotWidgetSnapshot.self, from: data)
    }

    static func loadCoverData(coverURL: URL? = coverFileURL()) -> Data? {
        guard let coverURL else { return nil }
        return try? Data(contentsOf: coverURL)
    }
}
