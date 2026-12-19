//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class PostHogAnalyticsTests: XCTestCase {

    final class MockURLProtocol: URLProtocol {
        static var lastRequest: URLRequest?
        static var responseStatusCode: Int = 200
        static var onRequest: ((URLRequest, [String: Any]) -> Void)?

        override class func canInit(with request: URLRequest) -> Bool {
            return true
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            return request
        }

        override func startLoading() {
            Self.lastRequest = request

            if let bodyData = request.httpBody ?? request.httpBodyStreamData() {
                if let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                    Self.onRequest?(request, json)
                }
            }

            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://us.i.posthog.com")!,
                statusCode: Self.responseStatusCode,
                httpVersion: nil,
                headerFields: nil
            )!

            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{\"status\":\"ok\"}".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        static func reset() {
            lastRequest = nil
            responseStatusCode = 200
            onRequest = nil
        }
    }

    private var mockSession: URLSession!
    private var testUserDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        mockSession = URLSession(configuration: config)

        testUserDefaults = UserDefaults(suiteName: "PostHogAnalyticsTests")!
        testUserDefaults.removePersistentDomain(forName: "PostHogAnalyticsTests")
    }

    override func tearDown() {
        MockURLProtocol.onRequest = nil
        testUserDefaults.removePersistentDomain(forName: "PostHogAnalyticsTests")
        super.tearDown()
    }

    func testDefaultConfigurationResolvesGracefully() {
        let testEnvConfig = PostHogConfiguration.resolveFromEnvironment()
        XCTAssertNotNil(testEnvConfig.host)
        XCTAssertFalse(testEnvConfig.isEnabled, "Unit test runs must disable live PostHog telemetry by default")

        let appEnvConfig = PostHogConfiguration.resolveFromEnvironment(isRunningUnitTests: false)
        XCTAssertNotNil(appEnvConfig.host)
        XCTAssertTrue(appEnvConfig.isEnabled)
    }

    func testDisabledConfigurationDoesNotDispatchNetworkRequests() {
        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(
                apiKey: "phc_disabled_test",
                host: URL(string: "https://us.i.posthog.com")!,
                isEnabled: false,
                debugLogging: false
            ),
            session: mockSession,
            userDefaults: testUserDefaults
        )
        client.startObserving()
        defer { client.stopObserving() }

        let requestFired = expectation(description: "No network request should fire when disabled")
        requestFired.isInverted = true
        MockURLProtocol.onRequest = { _, _ in
            requestFired.fulfill()
        }

        client.capture("purchase_succeeded", properties: ["source": "paywall_sheet"])
        Analytics.shared.log(.purchaseStarted(productID: "com.panyang.PagePilot.pro.monthly"))

        withExtendedLifetime(client) {
            waitForExpectations(timeout: 0.5)
        }
        XCTAssertNil(MockURLProtocol.lastRequest)
    }

    func testDistinctIdPersistenceAndReset() {
        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(apiKey: "test_ph_key"),
            session: mockSession,
            userDefaults: testUserDefaults
        )

        let id1 = client.distinctId
        XCTAssertFalse(id1.isEmpty)

        let id2 = client.distinctId
        XCTAssertEqual(id1, id2)

        client.reset()
        let id3 = client.distinctId
        XCTAssertNotEqual(id1, id3)
    }

    func testCaptureDispatchesValidPostHogPayload() {
        let expectation = expectation(description: "Event dispatched")

        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(
                apiKey: "phc_test_12345",
                host: URL(string: "https://us.i.posthog.com")!,
                isEnabled: true,
                debugLogging: false
            ),
            session: mockSession,
            userDefaults: testUserDefaults
        )

        MockURLProtocol.onRequest = { request, body in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/capture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")

            XCTAssertEqual(body["api_key"] as? String, "phc_test_12345")
            XCTAssertEqual(body["event"] as? String, "test_conversion_event")
            XCTAssertEqual(body["distinct_id"] as? String, client.distinctId)

            let props = body["properties"] as? [String: Any]
            XCTAssertNotNil(props)
            XCTAssertEqual(props?["button_name"] as? String, "upgrade_now")
            XCTAssertEqual(props?["tier"] as? String, "pro_yearly")
            XCTAssertEqual(props?["$lib"] as? String, "posthog-ios-light")
            XCTAssertNotNil(props?["$os"])
            XCTAssertNotNil(props?["is_duo"])

            expectation.fulfill()
        }

        client.capture("test_conversion_event", properties: [
            "button_name": "upgrade_now",
            "tier": "pro_yearly"
        ])
        waitForExpectations(timeout: 10)
    }

    func testInvalidReaderEventDoesNotCrashOrBlockNextEvent() {
        let dispatched = expectation(description: "Valid reader event dispatched")
        MockURLProtocol.onRequest = { _, payload in
            XCTAssertEqual(payload["event"] as? String, "reader_opened")
            XCTAssertEqual((payload["properties"] as? [String: Any])?["book_id"] as? Int64, 42)
            dispatched.fulfill()
        }
        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(apiKey: "test_ph_key", debugLogging: false),
            session: mockSession,
            userDefaults: testUserDefaults
        )
        let bookId = Book.Id(rawValue: 42)
        client.screen("reader", properties: ["book_id": bookId])
        client.capture("reader_opened", properties: ["book_id": bookId.rawValue])

        withExtendedLifetime(client) {
            waitForExpectations(timeout: 10)
        }
    }

    func testNotificationCenterObserverForwardsToPostHog() {
        let expectation = expectation(description: "Notification caught and dispatched")

        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(
                apiKey: "phc_observer_test",
                host: URL(string: "https://us.i.posthog.com")!,
                isEnabled: true,
                debugLogging: false
            ),
            session: mockSession,
            userDefaults: testUserDefaults
        )
        client.startObserving()

        MockURLProtocol.onRequest = { _, body in
            XCTAssertEqual(body["event"] as? String, "paywall_viewed")

            let props = body["properties"] as? [String: Any]
            XCTAssertEqual(props?["source"] as? String, "unit_test_source")

            client.stopObserving()
            expectation.fulfill()
        }

        Analytics.shared.log(.paywallViewed(source: "unit_test_source"))
        waitForExpectations(timeout: 10)
    }

    func testSendTestEventWorksWithoutApiKeyInSimulatedMode() {
        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(
                apiKey: nil, // simulated mode
                host: URL(string: "https://us.i.posthog.com")!,
                isEnabled: true,
                debugLogging: true
            ),
            session: mockSession,
            userDefaults: testUserDefaults
        )

        let testId = client.sendTestEvent(context: "simulated_test")
        XCTAssertFalse(testId.isEmpty)
        // In simulated mode, no network request is sent
        XCTAssertNil(MockURLProtocol.lastRequest)
    }

    func testRecordPostureChangeCapturesDuoFoldAndUnfoldStates() {
        let expectation = expectation(description: "Posture dispatched")

        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(
                apiKey: "phc_posture_test",
                host: URL(string: "https://us.i.posthog.com")!,
                isEnabled: true,
                debugLogging: false
            ),
            session: mockSession,
            userDefaults: testUserDefaults
        )

        MockURLProtocol.onRequest = { _, body in
            XCTAssertEqual(body["event"] as? String, "duo_posture_changed")

            let props = body["properties"] as? [String: Any]
            XCTAssertEqual(props?["duo_state"] as? String, "unfolded")
            XCTAssertEqual(props?["width"] as? Double, 669)
            XCTAssertEqual(props?["height"] as? Double, 951)

            expectation.fulfill()
        }

        client.recordPostureChange(size: CGSize(width: 669, height: 951))
        withExtendedLifetime(client) {
            waitForExpectations(timeout: 10)
        }
    }

    func testRetentionTrackerSub60SecondSessionDoesNotFireQualifiedEvent() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let tracker = ReadingRetentionAnalyticsTracker(defaults: testUserDefaults, calendar: calendar)
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 21))!

        let events = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 45,
            bookFormat: "epub",
            turnMethod: "touch",
            todaySeconds: 45,
            goalMinutes: 30,
            currentStreakDays: 0,
            now: day1
        )
        XCTAssertTrue(events.isEmpty)
    }

    func testRetentionTrackerQualifiedSessionsGoalAndDailyDeduplication() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let tracker = ReadingRetentionAnalyticsTracker(defaults: testUserDefaults, calendar: calendar)
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 21))!

        // 1st qualified session on Day 1 (10 min read, goal 30 min): qualified + streak_extended
        let first = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 600,
            bookFormat: "epub",
            turnMethod: "watch",
            todaySeconds: 600,
            goalMinutes: 30,
            currentStreakDays: 1,
            now: day1
        )
        XCTAssertEqual(first.map(\.name), ["reading_session_qualified", "streak_extended"])
        XCTAssertEqual(first[0].parameters["duration_seconds"], "600")
        XCTAssertEqual(first[0].parameters["book_format"], "epub")
        XCTAssertEqual(first[0].parameters["turn_method"], "watch")
        XCTAssertEqual(first[0].parameters["qualified_session_count"], "1")
        XCTAssertEqual(first[0].parameters["is_second_core_action"], "false")
        XCTAssertEqual(first[1].parameters["streak_days"], "1")

        // 2nd qualified session same day (25 min more -> 35 min >= 30 min goal):
        // qualified (is_second_core_action == true) + daily_goal_reached, NO duplicate streak_extended
        let second = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 1500,
            bookFormat: "pdf",
            turnMethod: "volume_key",
            todaySeconds: 2100,
            goalMinutes: 30,
            currentStreakDays: 1,
            now: day1.addingTimeInterval(3600)
        )
        XCTAssertEqual(second.map(\.name), ["reading_session_qualified", "daily_goal_reached"])
        XCTAssertEqual(second[0].parameters["qualified_session_count"], "2")
        XCTAssertEqual(second[0].parameters["is_second_core_action"], "true")
        XCTAssertEqual(second[1].parameters["goal_minutes"], "30")
        XCTAssertEqual(second[1].parameters["today_minutes"], "35")

        // 3rd qualified session same day: only reading_session_qualified (goal & streak deduplicated)
        let third = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 120,
            bookFormat: "epub",
            turnMethod: "auto_turn",
            todaySeconds: 2220,
            goalMinutes: 30,
            currentStreakDays: 1,
            now: day1.addingTimeInterval(5400)
        )
        XCTAssertEqual(third.map(\.name), ["reading_session_qualified"])
        XCTAssertEqual(third[0].parameters["qualified_session_count"], "3")
        XCTAssertEqual(third[0].parameters["is_second_core_action"], "false")
    }

    func testRetentionTrackerConsecutiveDayExtendsAndMissedDayFiresStreakRecovered() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let tracker = ReadingRetentionAnalyticsTracker(defaults: testUserDefaults, calendar: calendar)
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 21))!
        let day2 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 21))!
        // Skip Dec 21 & Dec 22 (2 missed days), return Dec 23
        let day5 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 21))!

        _ = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 120,
            bookFormat: "epub",
            turnMethod: "touch",
            todaySeconds: 120,
            goalMinutes: 30,
            currentStreakDays: 1,
            now: day1
        )

        let consecutive = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 120,
            bookFormat: "epub",
            turnMethod: "watch",
            todaySeconds: 120,
            goalMinutes: 30,
            currentStreakDays: 2,
            now: day2
        )
        XCTAssertEqual(consecutive.map(\.name), ["reading_session_qualified", "streak_extended"])
        XCTAssertEqual(consecutive[1].parameters["streak_days"], "2")

        let recovered = tracker.evaluateFinishedSession(
            sessionDurationSeconds: 90,
            bookFormat: "epub",
            turnMethod: "hardware_key",
            todaySeconds: 90,
            goalMinutes: 30,
            currentStreakDays: 1,
            now: day5
        )
        XCTAssertEqual(recovered.map(\.name), ["reading_session_qualified", "streak_recovered", "streak_extended"])
        XCTAssertEqual(recovered[1].parameters["gap_days"], "2")
        XCTAssertEqual(recovered[1].parameters["previous_streak_days"], "2")
        XCTAssertEqual(recovered[2].parameters["streak_days"], "1")
    }

    func testQuotePostcardSharedEventParameters() {
        let event = AnalyticsEvent.quotePostcardShared(channel: "photos", theme: "paper", hasNote: true)
        XCTAssertEqual(event.name, "quote_postcard_shared")
        XCTAssertEqual(event.parameters["channel"], "photos")
        XCTAssertEqual(event.parameters["theme"], "paper")
        XCTAssertEqual(event.parameters["has_note"], "true")
    }
}

private extension URLRequest {
    func httpBodyStreamData() -> Data? {
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }

        var data = Data()
        let bufferSize = 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read > 0 {
                data.append(buffer, count: read)
            } else {
                break
            }
        }
        return data
    }
}
