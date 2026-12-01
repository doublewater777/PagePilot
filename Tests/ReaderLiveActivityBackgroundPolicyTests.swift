import Foundation
import XCTest
@testable import PagePilot

final class ReaderLiveActivityBackgroundPolicyTests: XCTestCase {
    func testReaderBackgroundingFinishesReadingSession() throws {
        let source = try Self.readerViewControllerSource()

        let backgroundHandler = try Self.requiredLine(
            "@objc private func appDidEnterBackground()",
            in: source
        )
        let finishCall = try Self.requiredLine(
            "readingSessionLifecycle.applicationDidEnterBackground(at: Date())",
            in: source,
            startingAfter: backgroundHandler
        )
        let nextBoundary = try Self.requiredLine(
            "@objc private func appDidBecomeActive()",
            in: source,
            startingAfter: finishCall
        )

        XCTAssertGreaterThan(finishCall, backgroundHandler)
        XCTAssertNil(
            Self.range(
                of: "readingSessionLifecycle.applicationDidBecomeActive(",
                in: source,
                startingAfter: backgroundHandler
            ).flatMap { $0 < nextBoundary ? $0 : nil },
            "Backgrounding must not restart the interval it just ended."
        )
    }

    func testReaderForegroundingRestartsReadingSessionOnlyThroughActiveBoundary() throws {
        let source = try Self.readerViewControllerSource()

        let foregroundHandler = try Self.requiredLine(
            "@objc private func appDidBecomeActive()",
            in: source
        )
        let startCall = try Self.requiredLine(
            "readingSessionLifecycle.applicationDidBecomeActive(",
            in: source,
            startingAfter: foregroundHandler
        )

        XCTAssertGreaterThan(startCall, foregroundHandler)
    }

    func testReaderExitEndsTheVisibleSession() throws {
        let source = try Self.readerViewControllerSource()

        let disappearBoundary = try Self.requiredLine(
            "override func viewWillDisappear(_ animated: Bool)",
            in: source
        )
        let finishCall = try Self.requiredLine(
            "readingSessionLifecycle.readerWillDisappear(at: Date())",
            in: source,
            startingAfter: disappearBoundary
        )

        XCTAssertGreaterThan(finishCall, disappearBoundary)
    }

    func testMonotonicCheckpointTimeIgnoresWallClockAdjustment() throws {
        let book = Book.Id(rawValue: 101)
        var uptime = 100.0
        var lifecycle = ReaderSessionLifecycle(bookId: book, systemUptime: { uptime })
        let wallStart = Date(timeIntervalSince1970: 1_000)

        XCTAssertNotNil(lifecycle.readerDidAppear(
            at: wallStart,
            progression: 0.2,
            applicationIsActive: true
        ))
        uptime = 115.9
        let checkpoint = try XCTUnwrap(lifecycle.currentCheckpoint())
        XCTAssertEqual(checkpoint.elapsedSeconds, 15)
        XCTAssertEqual(checkpoint.bookId, book)

        // The user moved the system clock backwards. Duration must not.
        uptime = 131.2
        let finished = try XCTUnwrap(
            lifecycle.readerWillDisappear(at: wallStart.addingTimeInterval(-3_600))
        )
        XCTAssertEqual(finished.elapsedSeconds, 31)
        XCTAssertEqual(finished.sessionID, checkpoint.sessionID)
        XCTAssertNil(lifecycle.currentCheckpoint())
        XCTAssertNil(lifecycle.readerWillDisappear(at: wallStart))
    }

    func testDetailedSessionUsesMonotonicDurationWhenWallClockMoves() {
        let startedAt = Date(timeIntervalSince1970: 10_000)
        let session = ReadingSession(
            sessionID: "clock-adjusted",
            bookId: Book.Id(rawValue: 101),
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(-3_000),
            measuredDurationSeconds: 31,
            startProgression: 0.1,
            endProgression: 0.2,
            watchPageTurns: 0
        )
        XCTAssertEqual(session.durationSeconds, 31)
        XCTAssertEqual(session.endedAt, startedAt.addingTimeInterval(-3_000))
    }

    func testBackgroundAndResumeReceiveDifferentCheckpointIDs() throws {
        var uptime = 10.0
        var lifecycle = ReaderSessionLifecycle(
            bookId: Book.Id(rawValue: 102),
            systemUptime: { uptime }
        )
        let start = Date(timeIntervalSince1970: 2_000)
        _ = lifecycle.readerDidAppear(at: start, progression: 0.1, applicationIsActive: true)
        uptime = 40
        let first = try XCTUnwrap(lifecycle.applicationDidEnterBackground(at: start.addingTimeInterval(30)))
        XCTAssertEqual(first.elapsedSeconds, 30)
        XCTAssertNil(lifecycle.currentCheckpoint())

        uptime = 200
        _ = lifecycle.applicationDidBecomeActive(at: start.addingTimeInterval(100), progression: 0.3)
        let second = try XCTUnwrap(lifecycle.currentCheckpoint())
        XCTAssertNotEqual(second.sessionID, first.sessionID)
        XCTAssertEqual(second.elapsedSeconds, 0)
    }

    func testSceneRoutingOnlyAcceptsMatchingWindowIdentity() {
        let sceneA = NSObject()
        let sceneB = NSObject()
        XCTAssertTrue(ReaderSceneRouting.matches(eventScene: sceneA, readerScene: sceneA))
        XCTAssertFalse(ReaderSceneRouting.matches(eventScene: sceneA, readerScene: sceneB))
        XCTAssertFalse(ReaderSceneRouting.matches(eventScene: nil, readerScene: sceneA))
        XCTAssertFalse(ReaderSceneRouting.matches(eventScene: sceneB, readerScene: nil))
    }

    func testDuplicateAppAndSceneLifecycleEventsAreIdempotent() throws {
        var clock = 10.0
        let firstStart = Date(timeIntervalSince1970: 1000)
        var lifecycle = ReaderSessionLifecycle(
            bookId: Book.Id(rawValue: 99),
            systemUptime: { clock }
        )
        _ = lifecycle.readerDidAppear(
            at: firstStart, progression: 0.1, applicationIsActive: true
        )
        clock = 40
        XCTAssertNotNil(lifecycle.applicationDidEnterBackground(at: firstStart.addingTimeInterval(30)))
        XCTAssertNil(lifecycle.applicationDidEnterBackground(at: firstStart.addingTimeInterval(30)))
        XCTAssertNil(lifecycle.currentCheckpoint())

        clock = 100
        XCTAssertNotNil(lifecycle.applicationDidBecomeActive(
            at: firstStart.addingTimeInterval(90), progression: 0.1
        ))
        XCTAssertNil(lifecycle.applicationDidBecomeActive(
            at: firstStart.addingTimeInterval(90), progression: 0.1
        ))
        clock = 110
        XCTAssertEqual(lifecycle.currentCheckpoint()?.elapsedSeconds, 10)
    }

    func testBackgroundTaskExpirationAndCompletionCanEndOnlyOnce() {
        let endGate = ReadingBackgroundTaskEndGate()
        let lock = NSLock()
        var claimedCount = 0

        // Concurrent callers model an iOS expiration callback racing the
        // normal successful final-checkpoint completion callback.
        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            if endGate.claimEnd() {
                lock.lock()
                claimedCount += 1
                lock.unlock()
            }
        }

        XCTAssertEqual(claimedCount, 1)
        XCTAssertFalse(endGate.claimEnd())
    }

    func testBackgroundTaskEndsOnMainAndUsesEndGate() throws {
        let source = try Self.readerViewControllerSource()
        XCTAssertTrue(source.contains("guard endGate.claimEnd() else { return }"))
        XCTAssertTrue(source.contains("if Thread.isMainThread"))
        XCTAssertTrue(source.contains("DispatchQueue.main.async {"))
        XCTAssertTrue(source.contains("UIApplication.shared.endBackgroundTask(current)"))
    }

    func testFinalCheckpointGetsBackgroundExecutionAndFrozenProgress() throws {
        let source = try Self.readerViewControllerSource()
        let begin = try XCTUnwrap(source.range(of: "private func finishReadingSession("))
        let snapshot = try XCTUnwrap(
            source.range(of: "let detailedSession: ReadingSession?", range: begin.lowerBound..<source.endIndex)
        )
        let backgroundLease = try XCTUnwrap(
            source.range(of: "let backgroundTask = ReadingFinalCheckpointBackgroundTask()",
                         range: snapshot.lowerBound..<source.endIndex)
        )
        let finalEnqueue = try XCTUnwrap(
            source.range(of: "enqueueFinalReadingCheckpoint(", range: backgroundLease.lowerBound..<source.endIndex)
        )
        let callback = try XCTUnwrap(
            source.range(of: "private func presentReadingSessionFeedback(",
                         range: finalEnqueue.lowerBound..<source.endIndex)
        )
        let nextMethod = try XCTUnwrap(
            source.range(of: "var isReadingWindowActive: Bool",
                         range: callback.lowerBound..<source.endIndex)
        )
        XCTAssertTrue(source[snapshot.lowerBound..<finalEnqueue.lowerBound].contains(
            "navigator.currentLocation?.locations.totalProgression"
        ))
        XCTAssertFalse(source[callback.lowerBound..<nextMethod.lowerBound].contains(
            "navigator.currentLocation"
        ))
        XCTAssertTrue(source[finalEnqueue.lowerBound..<callback.lowerBound].contains(
            "backgroundTask.end()"
        ))
        XCTAssertTrue(source.contains("enqueuePendingFinalCheckpointRetry()"))
    }

    func testBackgroundForegroundCreatesTwoNonOverlappingSessions() throws {
        let bookId = Book.Id(rawValue: 11)
        var lifecycle = ReaderSessionLifecycle(bookId: bookId)
        let firstStart = Date(timeIntervalSince1970: 100)
        let backgroundAt = firstStart.addingTimeInterval(30)
        let secondStart = backgroundAt.addingTimeInterval(5)
        let dismissalAt = secondStart.addingTimeInterval(20)

        let first = try XCTUnwrap(
            lifecycle.readerDidAppear(
                at: firstStart,
                progression: 0.1,
                applicationIsActive: true
            )
        )
        XCTAssertEqual(first.bookId, bookId)

        let firstFinished = try XCTUnwrap(
            lifecycle.applicationDidEnterBackground(at: backgroundAt)
        )
        let second = try XCTUnwrap(
            lifecycle.applicationDidBecomeActive(
                at: secondStart,
                progression: 0.2
            )
        )
        let secondFinished = try XCTUnwrap(
            lifecycle.readerWillDisappear(at: dismissalAt)
        )

        XCTAssertLessThanOrEqual(firstFinished.endedAt, second.startedAt)
        XCTAssertEqual(firstFinished.bookId, bookId)
        XCTAssertEqual(secondFinished.bookId, bookId)
        XCTAssertEqual(secondFinished.startedAt, secondStart)
    }

    func testReaderDismissalFinalizesExactlyOnce() throws {
        var lifecycle = ReaderSessionLifecycle(bookId: Book.Id(rawValue: 12))
        let start = Date(timeIntervalSince1970: 200)

        XCTAssertNotNil(
            lifecycle.readerDidAppear(
                at: start,
                progression: 0.3,
                applicationIsActive: true
            )
        )
        XCTAssertNotNil(
            lifecycle.readerWillDisappear(at: start.addingTimeInterval(10))
        )
        XCTAssertNil(
            lifecycle.readerWillDisappear(at: start.addingTimeInterval(11))
        )
        XCTAssertNil(
            lifecycle.applicationDidEnterBackground(at: start.addingTimeInterval(12))
        )
    }

    func testSuccessfulDirectAndRelayWatchTurnsCountOnlyInsideActiveSession() throws {
        var lifecycle = ReaderSessionLifecycle(bookId: Book.Id(rawValue: 13))
        let start = Date(timeIntervalSince1970: 300)

        lifecycle.recordSuccessfulWatchPageTurn(origin: .direct)
        _ = lifecycle.readerDidAppear(
            at: start,
            progression: 0.4,
            applicationIsActive: true
        )
        lifecycle.recordSuccessfulWatchPageTurn(origin: .direct)
        lifecycle.recordSuccessfulWatchPageTurn(origin: .iPadRelay)

        let finished = try XCTUnwrap(
            lifecycle.readerWillDisappear(at: start.addingTimeInterval(15))
        )
        XCTAssertEqual(finished.watchPageTurns, 2)

        lifecycle.recordSuccessfulWatchPageTurn(origin: .direct)
        XCTAssertNil(
            lifecycle.applicationDidEnterBackground(at: start.addingTimeInterval(16))
        )
    }

    func testSeparateReadersKeepTheirOwnBookAttribution() throws {
        let firstBook = Book.Id(rawValue: 21)
        let secondBook = Book.Id(rawValue: 22)
        var firstReader = ReaderSessionLifecycle(bookId: firstBook)
        var secondReader = ReaderSessionLifecycle(bookId: secondBook)
        let start = Date(timeIntervalSince1970: 400)

        _ = firstReader.readerDidAppear(
            at: start,
            progression: 0.1,
            applicationIsActive: true
        )
        let firstFinished = try XCTUnwrap(
            firstReader.readerWillDisappear(at: start.addingTimeInterval(5))
        )

        _ = secondReader.readerDidAppear(
            at: start.addingTimeInterval(6),
            progression: 0.7,
            applicationIsActive: true
        )
        secondReader.recordSuccessfulWatchPageTurn(origin: .iPadRelay)
        let secondFinished = try XCTUnwrap(
            secondReader.readerWillDisappear(at: start.addingTimeInterval(12))
        )

        XCTAssertEqual(firstFinished.bookId, firstBook)
        XCTAssertEqual(secondFinished.bookId, secondBook)
        XCTAssertEqual(firstFinished.watchPageTurns, 0)
        XCTAssertEqual(secondFinished.watchPageTurns, 1)
    }

    func testSessionRequiresVisibleReaderAndActiveApplication() {
        var lifecycle = ReaderSessionLifecycle(bookId: Book.Id(rawValue: 30))
        let now = Date(timeIntervalSince1970: 500)

        XCTAssertNil(
            lifecycle.applicationDidBecomeActive(
                at: now,
                progression: 0.2
            )
        )
        XCTAssertNil(
            lifecycle.readerDidAppear(
                at: now,
                progression: 0.2,
                applicationIsActive: false
            )
        )
        XCTAssertNotNil(
            lifecycle.applicationDidBecomeActive(
                at: now.addingTimeInterval(1),
                progression: 0.2
            )
        )
    }

    func testWatchDirectAndIPadRelaySuccessPathsPublishMeasuredTurns() throws {
        let source = try Self.watchPageTurnServiceSource()

        // Both paths run through handleCommand, which records the turn for
        // the origin it was given (direct by default, iPadRelay from the link).
        XCTAssertEqual(
            Self.occurrenceCount(
                of: "recordSuccessfulWatchPageTurn(origin: origin)",
                in: source
            ),
            1
        )
        XCTAssertEqual(
            Self.occurrenceCount(
                of: "origin: WatchPageTurnOrigin = .direct",
                in: source
            ),
            1
        )
        XCTAssertEqual(
            Self.occurrenceCount(
                of: "handleCommand(command, origin: .iPadRelay",
                in: source
            ),
            1
        )
    }

    func testVisibleVisualReaderOwnsWatchNavigatorRegistration() throws {
        let source = try Self.visualReaderViewControllerSource()

        let appearBoundary = try Self.requiredLine(
            "override func viewWillAppear(_ animated: Bool)",
            in: source
        )
        let registerCall = try Self.requiredLine(
            "WatchPageTurnService.shared.registerNavigator(visualNavigator, publication: publication)",
            in: source,
            startingAfter: appearBoundary
        )
        let disappearBoundary = try Self.requiredLine(
            "override func viewWillDisappear(_ animated: Bool)",
            in: source,
            startingAfter: registerCall
        )
        let unregisterCall = try Self.requiredLine(
            "WatchPageTurnService.shared.unregisterNavigator(visualNavigator)",
            in: source,
            startingAfter: disappearBoundary
        )

        XCTAssertGreaterThan(registerCall, appearBoundary)
        XCTAssertLessThan(registerCall, disappearBoundary)
        XCTAssertGreaterThan(unregisterCall, disappearBoundary)

        let didAppearBoundary = try Self.requiredLine(
            "override func viewDidAppear(_ animated: Bool)",
            in: source,
            startingAfter: appearBoundary
        )
        let didAppearRegister = try Self.requiredLine(
            "WatchPageTurnService.shared.registerNavigator(visualNavigator, publication: publication)",
            in: source,
            startingAfter: didAppearBoundary
        )
        let superDidAppear = try Self.requiredLine(
            "super.viewDidAppear(animated)",
            in: source,
            startingAfter: didAppearBoundary
        )
        XCTAssertLessThan(didAppearRegister, superDidAppear)

        let activateBoundary = try Self.requiredLine(
            "override func readingWindowDidActivate()",
            in: source,
            startingAfter: didAppearBoundary
        )
        let activateRegister = try Self.requiredLine(
            "WatchPageTurnService.shared.registerNavigator(visualNavigator, publication: publication)",
            in: source,
            startingAfter: activateBoundary
        )
        let superActivate = try Self.requiredLine(
            "super.readingWindowDidActivate()",
            in: source,
            startingAfter: activateBoundary
        )
        XCTAssertLessThan(activateRegister, superActivate)
        XCTAssertTrue(source.contains("isReadingWindowActiveForAppearance"))
        XCTAssertTrue(source.contains(#""volume_key_page_turn""#))

        let readerSource = try Self.readerViewControllerSource()
        XCTAssertTrue(readerSource.contains("selector: #selector(readingWindowDidActivate)"))
        let sceneActivate = try Self.requiredLine(
            "@objc private func sceneDidActivate(_ notification: Notification)",
            in: readerSource
        )
        let sceneActivateCall = try Self.requiredLine(
            "readingWindowDidActivate()",
            in: readerSource,
            startingAfter: sceneActivate
        )
        let appBackground = try Self.requiredLine(
            "@objc private func appDidEnterBackground()",
            in: readerSource,
            startingAfter: sceneActivate
        )
        XCTAssertLessThan(sceneActivateCall, appBackground)

        let serviceSource = try Self.watchPageTurnServiceSource()
        XCTAssertTrue(serviceSource.contains(#""reader_ready": isReaderReady"#))
        XCTAssertTrue(serviceSource.contains(#""has_navigator": activeNavigator != nil"#))
        XCTAssertTrue(serviceSource.contains(#""application_state": Self.applicationStateName"#))
    }

    private static func readerViewControllerSource() throws -> String {
        try source(named: "Sources/Reader/Common/ReaderViewController.swift")
    }

    private static func visualReaderViewControllerSource() throws -> String {
        try source(named: "Sources/Reader/Common/VisualReaderViewController.swift")
    }

    private static func watchPageTurnServiceSource() throws -> String {
        try source(named: "Sources/App/Services/WatchPageTurnService.swift")
    }

    private static func source(named path: String) throws -> String {
        let repositoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = repositoryURL.appendingPathComponent(path)
        return try String(contentsOf: sourceURL, encoding: .utf8)
    }

    private static func requiredLine(
        _ line: String,
        in source: String,
        startingAfter offset: Int = 0,
        file: StaticString = #filePath,
        lineNumber: UInt = #line
    ) throws -> Int {
        guard let position = self.range(of: line, in: source, startingAfter: offset) else {
            XCTFail("Required source boundary is missing: \(line)", file: file, line: lineNumber)
            return offset
        }
        return position
    }

    private static func range(of line: String, in source: String, startingAfter offset: Int = 0) -> Int? {
        guard offset <= source.utf16.count else { return nil }
        let start = String.Index(utf16Offset: offset, in: source)
        return source.range(of: line, range: start..<source.endIndex)?
            .lowerBound
            .utf16Offset(in: source)
    }

    private static func occurrenceCount(of needle: String, in source: String) -> Int {
        source.components(separatedBy: needle).count - 1
    }
}

final class ReadingSessionSummaryTests: XCTestCase {
    func testMeaningfulThresholdQualifiesAtDurationBoundary() {
        XCTAssertNotNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(durationSeconds: 120),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testMeaningfulThresholdQualifiesAtOnePercentForwardProgress() {
        XCTAssertNotNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 10,
                    startProgression: 0.20,
                    endProgression: 0.21
                ),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testMeaningfulThresholdQualifiesAtFiveWatchTurns() {
        XCTAssertNotNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(durationSeconds: 10, watchPageTurns: 5),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testTrivialExitDoesNotProduceSummary() {
        XCTAssertNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 119,
                    startProgression: 0.20,
                    endProgression: 0.209,
                    watchPageTurns: 4
                ),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testExtremelyShortSessionDoesNotProduceSummaryEvenWithProgress() {
        XCTAssertNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 3,
                    startProgression: 0.20,
                    endProgression: 0.25
                ),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testNineSecondSessionIsSuppressedAtFloorBoundaryEvenWithProgress() {
        XCTAssertNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 9,
                    startProgression: 0.20,
                    endProgression: 0.25
                ),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testTenSecondSessionQualifiesAtFloorBoundaryWithProgress() {
        XCTAssertNotNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 10,
                    startProgression: 0.20,
                    endProgression: 0.25
                ),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testExtremelyShortSessionDoesNotProduceSummaryEvenWithWatchTurns() {
        XCTAssertNil(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 5,
                    watchPageTurns: 6
                ),
                todaySeconds: 0,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
    }

    func testSummaryCarriesSessionMetricsWithoutInventingWatchTurns() throws {
        let summary = try XCTUnwrap(
            ReadingSessionSummaryPolicy.makeSummary(
                for: makeSession(
                    durationSeconds: 125,
                    startProgression: 0.20,
                    endProgression: 0.35,
                    watchPageTurns: 0
                ),
                todaySeconds: 20 * 60,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )

        XCTAssertEqual(summary.durationSeconds, 125)
        XCTAssertEqual(summary.startProgression, 0.20, accuracy: 0.0001)
        XCTAssertEqual(summary.endProgression, 0.35, accuracy: 0.0001)
        XCTAssertEqual(summary.progressDelta, 0.15, accuracy: 0.0001)
        XCTAssertEqual(summary.watchPageTurns, 0)
        XCTAssertEqual(summary.dailyGoalFeedback, .remaining(minutes: 10))
    }

    func testDailyGoalCompletionIsSuppressedWhenExistingCelebrationWillFire() throws {
        let session = makeSession(durationSeconds: 120)

        let suppressed = try XCTUnwrap(
            ReadingSessionSummaryPolicy.makeSummary(
                for: session,
                todaySeconds: 30 * 60,
                goalMinutes: 30,
                suppressGoalCompletion: true
            )
        )
        XCTAssertNil(suppressed.dailyGoalFeedback)

        let alreadyCelebrated = try XCTUnwrap(
            ReadingSessionSummaryPolicy.makeSummary(
                for: session,
                todaySeconds: 30 * 60,
                goalMinutes: 30,
                suppressGoalCompletion: false
            )
        )
        XCTAssertEqual(alreadyCelebrated.dailyGoalFeedback, .complete)
    }

    func testSummaryIsOnlyRequestedForActualReaderExit() throws {
        let source = try Self.readerViewControllerSource()

        XCTAssertTrue(source.contains("isVisibleReaderExit: isReaderExit"))
        XCTAssertTrue(source.contains("isVisibleReaderExit: false"))
        XCTAssertTrue(source.contains("if isVisibleReaderExit, let detailedSession"))
    }

    func testSummaryLayoutPolicySupportsNarrowAndWideContainers() {
        XCTAssertEqual(
            ReadingSessionSummaryLayoutPolicy.contentWidth(for: 320),
            272,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ReadingSessionSummaryLayoutPolicy.contentWidth(for: 1024),
            480,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ReadingSessionSummaryLayoutPolicy.contentWidth(for: 40),
            0,
            accuracy: 0.001
        )
    }

    func testSummaryPresentationDoesNotRequirePoppedReaderToStayAlive() throws {
        let source = try Self.readerViewControllerSource()

        XCTAssertTrue(source.contains("let readerIdentifier = ObjectIdentifier(reader)"))
        XCTAssertTrue(source.contains("let presentationBlock: () -> Void = { [weak navigationController] in"))
        XCTAssertTrue(source.contains("ObjectIdentifier(host) != readerIdentifier"))
        XCTAssertFalse(
            source.contains("[weak navigationController, weak reader]"),
            "The deferred post-pop presenter must not depend on the popped Reader surviving."
        )
    }

    func testSummaryViewDeclaresDismissalAccessibilityAndDynamicTypeBehavior() throws {
        let source = try Self.readerViewControllerSource()

        XCTAssertTrue(source.contains("isModalInPresentation = false"))
        XCTAssertTrue(source.contains("view.accessibilityViewIsModal = true"))
        XCTAssertTrue(source.contains("titleLabel.accessibilityTraits.insert(.header)"))
        XCTAssertTrue(source.contains("label.adjustsFontForContentSizeCategory = true"))
        XCTAssertTrue(source.contains(#"dismissButton.accessibilityIdentifier = "readingSessionSummary.dismiss""#))
        XCTAssertTrue(source.contains("dismissButton.addTarget(self, action: #selector(dismissSummary)"))
        XCTAssertTrue(source.contains("if summary.watchPageTurns > 0"))
        XCTAssertTrue(source.contains("let scrollView = UIScrollView()"))
        XCTAssertTrue(
            source.contains(
                "lessThanOrEqualToConstant: ReadingSessionSummaryLayoutPolicy.maximumContentWidth"
            )
        )
    }

    private func makeSession(
        durationSeconds: Int,
        startProgression: Double = 0.20,
        endProgression: Double = 0.20,
        watchPageTurns: Int = 0
    ) -> ReadingSession {
        let start = Date(timeIntervalSince1970: 1_000)
        return ReadingSession(
            bookId: Book.Id(rawValue: 1),
            startedAt: start,
            endedAt: start.addingTimeInterval(TimeInterval(durationSeconds)),
            startProgression: startProgression,
            endProgression: endProgression,
            watchPageTurns: watchPageTurns
        )
    }

    private static func readerViewControllerSource() throws -> String {
        let repositoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceURL = repositoryURL.appendingPathComponent(
            "Sources/Reader/Common/ReaderViewController.swift"
        )
        return try String(contentsOf: sourceURL, encoding: .utf8)
    }
}
