//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation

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
