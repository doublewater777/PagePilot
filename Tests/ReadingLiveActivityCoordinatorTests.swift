import Foundation
import XCTest
@testable import PagePilot

@MainActor
final class ReadingLiveActivityCoordinatorTests: XCTestCase {
    func testStartsOneActivityWithCurrentReadingState() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(
            title: "Pride and Prejudice",
            progression: 0.42,
            startedAt: startedAt
        )

        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(client.requests[0].attributes.startedAt, startedAt)
        XCTAssertEqual(client.requests[0].state.title, "Pride and Prejudice")
        XCTAssertEqual(client.requests[0].state.progression, 0.42, accuracy: 0.0001)
        XCTAssertEqual(client.activeActivityIDs.count, 1)
    }

    func testRepeatedSyncForSameSessionUpdatesWithoutDuplicate() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        await coordinator.sync(title: "Book", progression: 0.35, startedAt: startedAt)

        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(client.updates.count, 1)
        XCTAssertEqual(client.updates[0].state.progression, 0.35, accuracy: 0.0001)
        XCTAssertEqual(client.activeActivityIDs.count, 1)
    }

    func testInsignificantProgressRefreshDoesNotPublishUpdate() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        await coordinator.sync(title: "Book", progression: 0.2005, startedAt: startedAt)

        XCTAssertEqual(client.requests.count, 1)
        XCTAssertTrue(client.updates.isEmpty)
    }

    func testSmallProgressChangesAccumulateAgainstLastPublishedProgress() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        await coordinator.sync(title: "Book", progression: 0.2006, startedAt: startedAt)
        XCTAssertTrue(client.updates.isEmpty)

        await coordinator.sync(title: "Book", progression: 0.2012, startedAt: startedAt)

        XCTAssertEqual(client.updates.count, 1)
        XCTAssertEqual(client.updates[0].state.progression, 0.2012, accuracy: 0.0001)
    }

    func testFailedUpdateDoesNotAdvancePublishedProgressBaseline() async throws {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        let activityID = try XCTUnwrap(client.activeActivityIDs.first)
        client.failUpdateIDs = [activityID]

        await coordinator.sync(title: "Book", progression: 0.2012, startedAt: startedAt)
        XCTAssertTrue(client.updates.isEmpty)

        client.failUpdateIDs = []
        await coordinator.sync(title: "Book", progression: 0.2013, startedAt: startedAt)

        XCTAssertEqual(client.updates.count, 1)
        XCTAssertEqual(client.updates[0].state.progression, 0.2013, accuracy: 0.0001)
    }

    func testSwitchingSessionsEndsStaleActivityBeforeStartingNext() async throws {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        await coordinator.sync(
            title: "First",
            progression: 0.2,
            startedAt: Date(timeIntervalSince1970: 1_000)
        )
        let firstActivityID = try XCTUnwrap(client.activeActivityIDs.first)

        await coordinator.sync(
            title: "Second",
            progression: 0.6,
            startedAt: Date(timeIntervalSince1970: 2_000)
        )

        XCTAssertTrue(client.ends.contains { $0.activityID == firstActivityID })
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertEqual(client.requests.last?.state.title, "Second")
        XCTAssertEqual(client.activeActivityIDs.count, 1)
    }

    func testOldSessionEndDoesNotEndNewSession() async throws {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let firstStartedAt = Date(timeIntervalSince1970: 1_000)
        let secondStartedAt = Date(timeIntervalSince1970: 2_000)

        await coordinator.sync(title: "First", progression: 0.2, startedAt: firstStartedAt)
        await coordinator.sync(title: "Second", progression: 0.6, startedAt: secondStartedAt)
        let secondActivityID = try XCTUnwrap(client.activeActivityIDs.first)
        let endCountAfterSwitch = client.ends.count

        await coordinator.end(startedAt: firstStartedAt)

        XCTAssertEqual(client.ends.count, endCountAfterSwitch)
        XCTAssertEqual(client.activeActivityIDs, [secondActivityID])
    }

    func testReconcilesActivityLeftByPreviousProcessBeforeStarting() async {
        let client = FakeReadingLiveActivityClient()
        client.activeActivityIDs = ["stale"]
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        await coordinator.sync(
            title: "Book",
            progression: 0.2,
            startedAt: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertEqual(client.ends.map(\.activityID), ["stale"])
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(client.activeActivityIDs.count, 1)
        XCTAssertNotEqual(client.activeActivityIDs.first, "stale")
    }

    func testLaunchReconciliationEndsStaleActivitiesWithoutStartingNewOne() async {
        let client = FakeReadingLiveActivityClient()
        client.activeActivityIDs = ["stale-1", "stale-2"]
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        await coordinator.reconcileOnLaunch()

        XCTAssertEqual(Set(client.ends.map(\.activityID)), ["stale-1", "stale-2"])
        XCTAssertTrue(client.activeActivityIDs.isEmpty)
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testLaunchReconciliationDoesNotEndCurrentProcessActivity() async throws {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        let activityID = try XCTUnwrap(client.activeActivityIDs.first)
        let endCount = client.ends.count

        await coordinator.reconcileOnLaunch()

        XCTAssertEqual(client.ends.count, endCount)
        XCTAssertEqual(client.activeActivityIDs, [activityID])
    }

    func testDisabledAuthorizationDoesNotRequestActivity() async {
        let client = FakeReadingLiveActivityClient()
        client.areActivitiesEnabled = false
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        await coordinator.sync(
            title: "Book",
            progression: 0.2,
            startedAt: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertTrue(client.requests.isEmpty)
        XCTAssertTrue(client.activeActivityIDs.isEmpty)
    }

    func testRequestFailureIsContainedAndRetriedOnNextSync() async {
        let client = FakeReadingLiveActivityClient()
        client.failNextRequest = true
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        XCTAssertTrue(client.activeActivityIDs.isEmpty)

        await coordinator.sync(title: "Book", progression: 0.3, startedAt: startedAt)

        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(client.requests[0].state.progression, 0.3, accuracy: 0.0001)
        XCTAssertEqual(client.activeActivityIDs.count, 1)
    }

    func testUpdateFailureIsContainedAndSessionCanStillEnd() async throws {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.2, startedAt: startedAt)
        let activityID = try XCTUnwrap(client.activeActivityIDs.first)
        client.failUpdateIDs = [activityID]

        await coordinator.sync(title: "Book", progression: 0.4, startedAt: startedAt)
        await coordinator.end(startedAt: startedAt)

        XCTAssertTrue(client.updates.isEmpty)
        XCTAssertEqual(client.ends.last?.activityID, activityID)
        XCTAssertTrue(client.activeActivityIDs.isEmpty)
    }

    func testStaleCleanupFailureDoesNotCreateDuplicateActivity() async {
        let client = FakeReadingLiveActivityClient()
        client.activeActivityIDs = ["stale"]
        client.failEndIDs = ["stale"]
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        await coordinator.sync(
            title: "Book",
            progression: 0.2,
            startedAt: Date(timeIntervalSince1970: 1_000)
        )

        XCTAssertTrue(client.requests.isEmpty)
        XCTAssertEqual(client.activeActivityIDs, ["stale"])
    }

    func testEndFailureIsContained() async throws {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(
            title: "Book",
            progression: 0.8,
            startedAt: startedAt
        )
        let activityID = try XCTUnwrap(client.activeActivityIDs.first)
        client.failEndIDs = [activityID]

        await coordinator.end(startedAt: startedAt)

        XCTAssertEqual(client.activeActivityIDs, [activityID])
    }

    func testEndClearsActiveReadingActivity() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)
        let startedAt = Date(timeIntervalSince1970: 1_000)

        await coordinator.sync(title: "Book", progression: 0.8, startedAt: startedAt)
        await coordinator.end(startedAt: startedAt)

        XCTAssertEqual(client.ends.count, 1)
        XCTAssertEqual(client.ends[0].state?.title, "Book")
        XCTAssertEqual(client.ends[0].state?.progression, 0.8)
        XCTAssertTrue(client.activeActivityIDs.isEmpty)
    }

    func testPrewarmStartsSynchronouslyAndSyncAdoptsWithoutRecreating() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        coordinator.prewarm(title: "Sapiens", progression: 0.42)
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertEqual(client.activeActivityIDs.count, 1)

        let sessionStart = Date(timeIntervalSince1970: 1_500)
        await coordinator.sync(title: "Sapiens", progression: 0.42, startedAt: sessionStart)

        XCTAssertEqual(client.requests.count, 1)
        XCTAssertTrue(client.ends.isEmpty)
        XCTAssertEqual(client.activeActivityIDs.count, 1)

        await coordinator.end(startedAt: sessionStart)
        XCTAssertEqual(client.ends.count, 1)
        XCTAssertTrue(client.activeActivityIDs.isEmpty)
    }

    func testCancelPrewarmEndsUncommittedActivity() async {
        let client = FakeReadingLiveActivityClient()
        let coordinator = ReadingLiveActivityCoordinator(client: client)

        coordinator.prewarm(title: "Sapiens", progression: 0.42)
        XCTAssertEqual(client.activeActivityIDs.count, 1)

        await coordinator.cancelPrewarmIfNeeded()
        XCTAssertEqual(client.ends.count, 1)
        XCTAssertTrue(client.activeActivityIDs.isEmpty)
    }

    func testWidgetSharedStoreRoundTripAndMidnightReset() throws {
        let suiteName = "com.panyang.PagePilot.widget.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coverURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-cover-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: coverURL) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 21, minute: 30))!
        let tomorrow = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 0, minute: 5))!

        let snapshot = PagePilotWidgetSnapshot(
            todayReadingSeconds: 24 * 60,
            dailyGoalMinutes: 30,
            streakDays: 12,
            bookTitle: "人类简史",
            bookAuthor: "尤瓦尔·赫拉利",
            bookProgression: 0.42,
            hasBookCover: true,
            quotes: [
                PagePilotWidgetQuote(id: "q1", text: "凡是过去，皆为序章。", bookTitle: "暴风雨", author: "莎士比亚"),
            ],
            languageCode: "zh-Hans",
            updatedAt: today
        )
        let sampleCover = Data([0xFF, 0xD8, 0xFF, 0xD9])
        PagePilotWidgetSharedStore.save(snapshot, coverJPEGData: sampleCover, defaults: defaults, coverURL: coverURL)

        let loaded = try XCTUnwrap(PagePilotWidgetSharedStore.load(defaults: defaults))
        XCTAssertEqual(loaded, snapshot)
        XCTAssertEqual(PagePilotWidgetSharedStore.loadCoverData(coverURL: coverURL), sampleCover)
        XCTAssertEqual(loaded.effectiveTodayMinutes(now: today, calendar: calendar), 24)
        XCTAssertEqual(loaded.effectiveGoalProgress(now: today, calendar: calendar), 0.8, accuracy: 0.001)
        XCTAssertEqual(loaded.effectiveTodayReadingSeconds(now: tomorrow, calendar: calendar), 0)
        XCTAssertEqual(loaded.effectiveGoalProgress(now: tomorrow, calendar: calendar), 0.0, accuracy: 0.001)

        PagePilotWidgetSharedStore.save(snapshot, coverJPEGData: nil, defaults: defaults, coverURL: coverURL)
        let cleared = try XCTUnwrap(PagePilotWidgetSharedStore.load(defaults: defaults))
        XCTAssertFalse(cleared.hasBookCover)
        XCTAssertNil(PagePilotWidgetSharedStore.loadCoverData(coverURL: coverURL))
    }
}

@MainActor
private final class FakeReadingLiveActivityClient: ReadingLiveActivityClient {
    struct Request {
        let attributes: ReadingLiveActivityAttributes
        let state: ReadingLiveActivityAttributes.ContentState
    }

    struct Update {
        let activityID: String
        let state: ReadingLiveActivityAttributes.ContentState
    }

    struct End {
        let activityID: String
        let state: ReadingLiveActivityAttributes.ContentState?
    }

    enum Failure: Error {
        case requested
    }

    var areActivitiesEnabled = true
    var activeActivityIDs: [String] = []
    var requests: [Request] = []
    var updates: [Update] = []
    var ends: [End] = []
    var failNextRequest = false
    var failUpdateIDs: Set<String> = []
    var failEndIDs: Set<String> = []

    func request(
        attributes: ReadingLiveActivityAttributes,
        state: ReadingLiveActivityAttributes.ContentState
    ) throws -> String {
        if failNextRequest {
            failNextRequest = false
            throw Failure.requested
        }

        let id = "activity-\(requests.count + 1)"
        requests.append(Request(attributes: attributes, state: state))
        activeActivityIDs.append(id)
        return id
    }

    func update(
        activityID: String,
        state: ReadingLiveActivityAttributes.ContentState
    ) async throws {
        if failUpdateIDs.contains(activityID) {
            throw Failure.requested
        }
        updates.append(Update(activityID: activityID, state: state))
    }

    func end(
        activityID: String,
        state: ReadingLiveActivityAttributes.ContentState?
    ) async throws {
        if failEndIDs.contains(activityID) {
            throw Failure.requested
        }
        ends.append(End(activityID: activityID, state: state))
        activeActivityIDs.removeAll { $0 == activityID }
    }
}
