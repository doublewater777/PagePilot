//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

#if !targetEnvironment(macCatalyst)
import ActivityKit
#if canImport(WidgetKit)
import WidgetKit
#endif
#endif
import Foundation
import ImageIO
import UIKit

@MainActor
protocol ReadingLiveActivityClient: AnyObject {
    var areActivitiesEnabled: Bool { get }
    var activeActivityIDs: [String] { get }
    func request(attributes: ReadingLiveActivityAttributes, state: ReadingLiveActivityAttributes.ContentState) throws -> String
    func update(activityID: String, state: ReadingLiveActivityAttributes.ContentState) async throws
    func end(activityID: String, state: ReadingLiveActivityAttributes.ContentState?) async throws
}

#if !targetEnvironment(macCatalyst)
@MainActor
final class ActivityKitReadingLiveActivityClient: ReadingLiveActivityClient {
    enum ClientError: Error { case activityNotFound }

    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var activeActivityIDs: [String] { Activity<ReadingLiveActivityAttributes>.activities.map(\.id) }

    func request(attributes: ReadingLiveActivityAttributes, state: ReadingLiveActivityAttributes.ContentState) throws -> String {
        try Activity<ReadingLiveActivityAttributes>.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        ).id
    }

    func update(activityID: String, state: ReadingLiveActivityAttributes.ContentState) async throws {
        guard let activity = activity(withID: activityID) else { throw ClientError.activityNotFound }
        await activity.update(ActivityContent(state: state, staleDate: nil))
    }

    func end(activityID: String, state: ReadingLiveActivityAttributes.ContentState?) async throws {
        guard let activity = activity(withID: activityID) else { return }
        await activity.end(state.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: .immediate)
    }

    private func activity(withID id: String) -> Activity<ReadingLiveActivityAttributes>? {
        Activity<ReadingLiveActivityAttributes>.activities.first { $0.id == id }
    }
}
#else
@MainActor
final class ActivityKitReadingLiveActivityClient: ReadingLiveActivityClient {
    enum ClientError: Error { case unavailable }
    var areActivitiesEnabled: Bool { false }
    var activeActivityIDs: [String] { [] }
    func request(attributes: ReadingLiveActivityAttributes, state: ReadingLiveActivityAttributes.ContentState) throws -> String { throw ClientError.unavailable }
    func update(activityID: String, state: ReadingLiveActivityAttributes.ContentState) async throws {}
    func end(activityID: String, state: ReadingLiveActivityAttributes.ContentState?) async throws {}
}
#endif

@MainActor
final class ReadingLiveActivityCoordinator {
    static let shared = ReadingLiveActivityCoordinator()
    private static let progressionUpdateThreshold = 0.001

    private struct Session: Equatable {
        let id: String
        var startedAt: Date
        var title: String
        var progression: Double
        var isPrewarmed: Bool = false
        var lastPublishedState: ReadingLiveActivityAttributes.ContentState?

        var attributes: ReadingLiveActivityAttributes {
            ReadingLiveActivityAttributes(sessionID: id, startedAt: startedAt)
        }
        var state: ReadingLiveActivityAttributes.ContentState {
            ReadingLiveActivityAttributes.ContentState(title: title, progression: progression)
        }
    }

    private let client: ReadingLiveActivityClient
    private var session: Session?
    private var activityID: String?
    private var startingSessionID: String?

    init() { self.client = ActivityKitReadingLiveActivityClient() }
    init(client: ReadingLiveActivityClient) { self.client = client }

    /// Dismisses stale Live Activities left over from a previous app process.
    func reconcileOnLaunch() async {
        guard session == nil, activityID == nil else { return }
        _ = await endActivities(client.activeActivityIDs, state: nil, context: "launch cleanup")
    }

    /// Starts the Live Activity early (during viewWillAppear) so iOS can mirror it to Apple Watch
    /// while the reader transition is still animating; `sync` later adopts it without recreating.
    func prewarm(title: String, progression: Double) {
        guard client.areActivitiesEnabled, session == nil, activityID == nil else { return }
        let clamped = min(max(progression, 0.0), 1.0)
        let pending = Session(
            id: UUID().uuidString,
            startedAt: Date(),
            title: title,
            progression: clamped,
            isPrewarmed: true,
            lastPublishedState: nil
        )
        session = pending
        if client.activeActivityIDs.isEmpty {
            requestActivitySynchronously(for: pending)
        } else {
            Task { @MainActor in await startActivityIfNeeded(for: pending) }
        }
    }

    /// Cleans up a prewarmed Live Activity if the reader exited before `viewDidAppear` committed it.
    func cancelPrewarmIfNeeded() async {
        guard let current = session, current.isPrewarmed else { return }
        session = nil
        var ids = Set(client.activeActivityIDs)
        if let activityID { ids.insert(activityID) }
        self.activityID = nil
        _ = await endActivities(ids, state: nil, context: "prewarm cancel")
    }

    func sync(title: String, progression: Double, startedAt: Date) async {
        let progression = min(max(progression, 0.0), 1.0)
        if var current = session, current.startedAt == startedAt || current.isPrewarmed {
            current.startedAt = startedAt
            current.isPrewarmed = false
            current.title = title
            current.progression = progression
            let stateToPublish = current.state
            let shouldPublishUpdate = shouldPublish(stateToPublish, after: current.lastPublishedState)
            session = current
            guard let activityID else {
                await startActivityIfNeeded(for: current)
                return
            }
            guard shouldPublishUpdate else { return }
            do {
                try await client.update(activityID: activityID, state: stateToPublish)
                markPublished(stateToPublish, forSessionID: current.id)
            } catch {
                print("ReadingLiveActivityCoordinator: update failed: \(error)")
                if !client.activeActivityIDs.contains(activityID) {
                    self.activityID = nil
                    await startActivityIfNeeded(for: current)
                }
            }
            return
        }

        let next = Session(id: UUID().uuidString, startedAt: startedAt, title: title, progression: progression, lastPublishedState: nil)
        session = next
        activityID = nil
        await startActivityIfNeeded(for: next)
    }

    /// Synchronous entry point for callers already on MainActor: avoids an extra Task hop when no cleanup is needed.
    func syncFast(title: String, progression: Double, startedAt: Date) {
        let clamped = min(max(progression, 0.0), 1.0)
        if session == nil, activityID == nil, client.areActivitiesEnabled, client.activeActivityIDs.isEmpty {
            let next = Session(id: UUID().uuidString, startedAt: startedAt, title: title, progression: clamped, lastPublishedState: nil)
            session = next
            requestActivitySynchronously(for: next)
            return
        }
        Task { @MainActor in await sync(title: title, progression: clamped, startedAt: startedAt) }
    }

    func end(startedAt: Date) async {
        if let session, session.startedAt != startedAt { return }
        let finalState = session?.state
        session = nil
        var ids = Set(client.activeActivityIDs)
        if let activityID { ids.insert(activityID) }
        self.activityID = nil
        _ = await endActivities(ids, state: finalState, context: "end")
        PagePilotWidgetSyncCoordinator.shared.scheduleRefresh(delay: .milliseconds(150), forceReloadTimelines: true)
    }

    private func shouldPublish(
        _ state: ReadingLiveActivityAttributes.ContentState,
        after lastPublishedState: ReadingLiveActivityAttributes.ContentState?
    ) -> Bool {
        guard let lastPublishedState else { return true }
        return lastPublishedState.title != state.title
            || abs(lastPublishedState.progression - state.progression) >= Self.progressionUpdateThreshold
    }

    private func markPublished(_ state: ReadingLiveActivityAttributes.ContentState, forSessionID sessionID: String) {
        guard var current = session, current.id == sessionID else { return }
        current.lastPublishedState = state
        session = current
    }

    private func endActivities(
        _ ids: some Sequence<String>,
        state: ReadingLiveActivityAttributes.ContentState?,
        context: String
    ) async -> Bool {
        var allSucceeded = true
        for id in ids {
            do {
                try await client.end(activityID: id, state: state)
            } catch {
                allSucceeded = false
                print("ReadingLiveActivityCoordinator: \(context) failed: \(error)")
            }
        }
        return allSucceeded
    }

    private func startActivityIfNeeded(for expectedSession: Session) async {
        guard client.areActivitiesEnabled, startingSessionID != expectedSession.id else { return }
        let staleIDs = client.activeActivityIDs
        if staleIDs.isEmpty {
            guard activityID == nil, let current = session, current.id == expectedSession.id else { return }
            requestActivitySynchronously(for: current)
            return
        }
        startingSessionID = expectedSession.id
        defer { if startingSessionID == expectedSession.id { startingSessionID = nil } }
        let cleaned = await endActivities(staleIDs, state: nil, context: "stale activity cleanup")
        guard cleaned, activityID == nil, let current = session, current.id == expectedSession.id else { return }
        requestActivitySynchronously(for: current)
    }

    private func requestActivitySynchronously(for current: Session) {
        do {
            activityID = try client.request(attributes: current.attributes, state: current.state)
            markPublished(current.state, forSessionID: current.id)
        } catch {
            print("ReadingLiveActivityCoordinator: request failed: \(error)")
        }
    }
}

// MARK: - Home & Lock Screen Widget Sync Coordinator

@MainActor
final class PagePilotWidgetSyncCoordinator {
    static let shared = PagePilotWidgetSyncCoordinator()

    private struct VisualFingerprint: Equatable {
        let todayMinutes: Int
        let todayUnderMinute: Bool
        let dailyGoalMinutes: Int
        let streakDays: Int
        let bookTitle: String?
        let bookAuthor: String?
        let bookPercent: Int
        let coverSignature: String?
        let quotes: [PagePilotWidgetQuote]
        let languageCode: String
    }

    private var books: BookRepository?
    private var highlights: HighlightRepository?
    private var observerTokens: [NSObjectProtocol] = []
    private var pendingTask: Task<Void, Never>?
    private var lastFingerprint: VisualFingerprint?
    private var lastCoverSignature: String?
    private var lastCoverJPEGData: Data?

    private init() {}

    func start(books: BookRepository, highlights: HighlightRepository) {
        self.books = books
        self.highlights = highlights
        guard observerTokens.isEmpty else {
            scheduleRefresh(delay: .milliseconds(100))
            return
        }

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            .readingStatsDidChange,
            LastReadBooks.didChange,
            ReadingPreferences.dailyGoalDidChange,
            AppAppearancePreferences.languageDidChange,
            .NSCalendarDayChanged,
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
        ]
        observerTokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let force = name == UIApplication.willResignActiveNotification
                    || name == UIApplication.didEnterBackgroundNotification
                    || name == ReadingPreferences.dailyGoalDidChange
                    || name == AppAppearancePreferences.languageDidChange
                Task { @MainActor [weak self] in
                    self?.scheduleRefresh(delay: force ? .zero : .milliseconds(300), forceReloadTimelines: force)
                }
            }
        }
        scheduleRefresh(delay: .milliseconds(150), forceReloadTimelines: true)
    }

    func scheduleRefresh(delay: Duration = .milliseconds(250), forceReloadTimelines: Bool = false) {
        pendingTask?.cancel()
        pendingTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.refreshNow(forceReloadTimelines: forceReloadTimelines)
        }
    }

    func refreshNow(forceReloadTimelines: Bool = false) async {
        guard let books, let highlights else { return }
        let allBooks = (try? await books.allOnce()) ?? []
        let allHighlights = (try? await highlights.allOnce()) ?? []

        let selectedBook = Self.selectWidgetBook(from: allBooks)
        let todaySeconds = ReadingStatsStore.shared.todayReadingSeconds()
        let dailyGoal = ReadingPreferences.dailyGoalMinutes
        let streakDays = ReadingStatsStore.shared.snapshot(for: .summary).currentStreakDays
        let languageCode = AppAppearancePreferences.language.rawValue

        let quotes = Self.extractQuotes(from: allHighlights, books: allBooks)
        let coverFileURL = selectedBook?.cover?.url
        let coverSignature = Self.coverFileSignature(for: coverFileURL)
        let coverJPEGData: Data?
        if coverSignature == lastCoverSignature {
            coverJPEGData = lastCoverJPEGData
        } else {
            let resized = await Self.renderThumbnailJPEG(from: coverFileURL, maxPixelSize: 320)
            lastCoverSignature = coverSignature
            lastCoverJPEGData = resized
            coverJPEGData = resized
        }

        let snapshot = PagePilotWidgetSnapshot(
            todayReadingSeconds: todaySeconds,
            dailyGoalMinutes: dailyGoal,
            streakDays: streakDays,
            bookTitle: selectedBook?.title,
            bookAuthor: selectedBook?.authors,
            bookProgression: selectedBook?.progression ?? 0,
            hasBookCover: coverJPEGData != nil,
            quotes: quotes,
            languageCode: languageCode,
            updatedAt: Date()
        )

        let fingerprint = VisualFingerprint(
            todayMinutes: todaySeconds / 60,
            todayUnderMinute: todaySeconds > 0 && todaySeconds < 60,
            dailyGoalMinutes: dailyGoal,
            streakDays: streakDays,
            bookTitle: snapshot.bookTitle,
            bookAuthor: snapshot.bookAuthor,
            bookPercent: Int((snapshot.clampedBookProgression * 100).rounded()),
            coverSignature: coverSignature,
            quotes: quotes,
            languageCode: languageCode
        )

        PagePilotWidgetSharedStore.save(snapshot, coverJPEGData: coverJPEGData)

        let changed = fingerprint != lastFingerprint
        lastFingerprint = fingerprint
        if changed || forceReloadTimelines {
            #if canImport(WidgetKit) && !targetEnvironment(macCatalyst)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
    }

    static func selectWidgetBook(from allBooks: [Book]) -> Book? {
        if let continued = ContinueReadingSelector.select(from: allBooks, lastReadIds: LastReadBooks.orderedIds) {
            return continued
        }
        return allBooks.first(where: { !OnboardingSamplePublication.isSampleBook($0) }) ?? allBooks.first
    }

    private static func extractQuotes(from highlights: [Highlight], books: [Book]) -> [PagePilotWidgetQuote] {
        let booksById = Dictionary(
            books.compactMap { book in book.id.map { ($0, book) } },
            uniquingKeysWith: { _, latest in latest }
        )
        var result: [PagePilotWidgetQuote] = []
        var seenTexts: Set<String> = []
        for highlight in highlights {
            guard let raw = highlight.locator.text.highlight?
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines),
                raw.count >= 4
            else { continue }
            let clipped = raw.count > 120 ? String(raw.prefix(118)) + "…" : raw
            guard seenTexts.insert(clipped).inserted else { continue }
            let book = booksById[highlight.bookId]
            let title = book?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }
            let author = book?.authors?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(
                PagePilotWidgetQuote(
                    id: highlight.syncID,
                    text: clipped,
                    bookTitle: title,
                    author: (author?.isEmpty == false) ? author : nil
                )
            )
            if result.count >= 12 { break }
        }
        return result
    }

    private static func coverFileSignature(for url: URL?) -> String? {
        guard let url else { return nil }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mod = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.lastPathComponent)-\(size)-\(Int(mod))"
    }

    private static func renderThumbnailJPEG(from url: URL?, maxPixelSize: Int) async -> Data? {
        guard let url else { return nil }
        return await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.82)
        }.value
    }
}
