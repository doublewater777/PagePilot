import XCTest
@testable import PagePilot

final class WatchReaderRoutingStateTests: XCTestCase {
    func testNoRelaySelectionGivesPhoneReadingHintInsteadOfConnectionFailure() {
        let hint = WatchReaderRoutingState.relayHintKey(for: WatchPageTurnErrorCode.iPadNotSelected)
        XCTAssertEqual(hint, "watch.hint.openBookIPhone")
        XCTAssertEqual(WatchReaderRoutingState.relayHintKey(for: WatchPageTurnErrorCode.iPadNotFound), "watch.error.ipadNotFound")
        let state = WatchReaderRoutingState(iPhoneReady: true, iPadError: hint ?? "")
        XCTAssertTrue(state.visibleError.isEmpty)
    }

    func testConnectedPhoneWithNoOpenBookHasExplicitGuidanceAfterLiveStatus() {
        for showCrownHint in [true, false] {
            XCTAssertEqual(WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: true, isConnecting: false, readerReady: false,
                activeReaderCount: 0, bookTitle: "", lastError: "",
                hasReceivedStatus: true, showCrownHint: showCrownHint
            ), .connectedIdle)
        }
        XCTAssertEqual(WatchRemoteLayoutMetrics.resolveTopSlot(
            isConnected: false, isConnecting: false, readerReady: false,
            activeReaderCount: 0, bookTitle: "", lastError: "", hasReceivedStatus: true
        ), .disconnected)
    }

    func testTransportFailureInvalidatesStaleReadersAndShowsError() {
        var state = WatchReaderRoutingState(
            iPhoneReady: false,
            iPadReady: true
        )

        state.invalidateForTransportFailure(error: "Open iPhone")

        XCTAssertFalse(state.iPhoneReady)
        XCTAssertFalse(state.iPadReady)
        XCTAssertFalse(state.readerReady)
        XCTAssertEqual(state.activeReaderCount, 0)
        XCTAssertEqual(state.visibleError, "Open iPhone")
    }

    func testStatusPathErrorStaysHiddenWhileAnyReaderIsReady() {
        let state = WatchReaderRoutingState(
            iPhoneReady: true,
            iPadReady: false,
            iPadError: "iPad timeout"
        )

        XCTAssertTrue(state.readerReady)
        XCTAssertEqual(state.visibleError, "")
    }

    func testStatusPathErrorIsVisibleWhenNoReaderIsReady() {
        let state = WatchReaderRoutingState(
            iPhoneReady: false,
            iPadReady: false,
            iPadError: "iPad timeout"
        )

        XCTAssertFalse(state.readerReady)
        XCTAssertEqual(state.visibleError, "iPad timeout")
    }

    func testPageTurnButtonsStayAnchoredAcrossAllWatchSizes() {
        for height in [165.0, 176.0, 184.0, 193.0, 205.0] {
            let metrics = WatchRemoteLayoutMetrics.resolve(containerHeight: height)
            XCTAssertGreaterThan(metrics.topSlotHeight, 55, "Top slot should comfortably hold status/dashboard at height \(height)")
            XCTAssertEqual(
                metrics.topSlotHeight + metrics.sectionSpacing + metrics.buttonsTotalHeight,
                height,
                accuracy: 0.001
            )
            XCTAssertEqual(
                metrics.nextButtonMinY + metrics.nextButtonHeight,
                height,
                accuracy: 0.001
            )
            XCTAssertGreaterThan(metrics.nextButtonHeight, metrics.previousButtonHeight)
        }
    }

    func testTopSlotPriorityCoversAllStatesMutuallyExclusively() {
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: true,
                isConnecting: false,
                readerReady: true,
                activeReaderCount: 1,
                bookTitle: "Book",
                lastError: "Send failed"
            ),
            .actionableError("Send failed")
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: false,
                isConnecting: false,
                readerReady: false,
                activeReaderCount: 0,
                bookTitle: "",
                lastError: "Open iPhone"
            ),
            .passiveError("Open iPhone")
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: false,
                isConnecting: true,
                readerReady: false,
                activeReaderCount: 0,
                bookTitle: "",
                lastError: ""
            ),
            .connecting
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: false,
                isConnecting: false,
                readerReady: false,
                activeReaderCount: 0,
                bookTitle: "",
                lastError: ""
            ),
            .disconnected
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: true,
                isConnecting: false,
                readerReady: true,
                activeReaderCount: 2,
                bookTitle: "Book",
                lastError: ""
            ),
            .multiReader
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: true,
                isConnecting: false,
                readerReady: true,
                activeReaderCount: 1,
                bookTitle: "Book",
                lastError: ""
            ),
            .readingDashboard
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: true,
                isConnecting: false,
                readerReady: false,
                activeReaderCount: 0,
                bookTitle: "",
                lastError: ""
            ),
            .crownHint
        )
        XCTAssertEqual(
            WatchRemoteLayoutMetrics.resolveTopSlot(
                isConnected: true,
                isConnecting: false,
                readerReady: false,
                activeReaderCount: 0,
                bookTitle: "",
                lastError: "",
                showCrownHint: false
            ),
            .empty
        )
    }

    func testCrownAccumulatorIgnoresAccidentalBrushesAndEnforcesFloor() {
        var acc = WatchCrownTurnAccumulator()
        let t0 = Date(timeIntervalSince1970: 1_000)

        // Even if a legacy iOS/iPad peer reports 2.0, the calibrated floor (6.0) holds.
        XCTAssertNil(acc.consume(value: 2.5, at: t0, baseThreshold: 2.0))
        XCTAssertNil(acc.consume(value: 5.4, at: t0.addingTimeInterval(0.1), baseThreshold: 2.0))
        XCTAssertEqual(acc.consume(value: 6.1, at: t0.addingTimeInterval(0.2), baseThreshold: 2.0), .next)
    }

    func testCrownAccumulatorAbsorbsPostTurnMomentumCooldown() {
        var acc = WatchCrownTurnAccumulator()
        let t0 = Date(timeIntervalSince1970: 1_000)

        XCTAssertEqual(acc.consume(value: 6.5, at: t0), .next)
        // Residual coasting within cooldown is absorbed without double-turning.
        XCTAssertNil(acc.consume(value: 15.0, at: t0.addingTimeInterval(0.15)))
        XCTAssertNil(acc.consume(value: 22.0, at: t0.addingTimeInterval(0.28)))
        // After cooldown + speed window, a deliberate roll triggers cleanly.
        XCTAssertEqual(acc.consume(value: 28.5, at: t0.addingTimeInterval(0.90)), .next)
    }

    func testCrownAccumulatorResetsDriftAfterIdlePauseAndOnReversal() {
        var acc = WatchCrownTurnAccumulator()
        let t0 = Date(timeIntervalSince1970: 1_000)

        // Sub-threshold bump of +3.5, followed by >0.65s idle pause, then +3.5 again:
        // must NOT sum to 7.0 and trigger a phantom page turn.
        XCTAssertNil(acc.consume(value: 3.5, at: t0))
        XCTAssertNil(acc.consume(value: 7.0, at: t0.addingTimeInterval(1.0)))

        // Direction reversal re-anchors cleanly at 7.0 so rolling back by -6.2 fires .prev.
        XCTAssertEqual(acc.consume(value: 0.8, at: t0.addingTimeInterval(1.1)), .prev)
    }

    func testUnifiedRelayPolicySkipsDisconnectedIPadWhenLocalReaderIsReady() {
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: true,
                isIPadLinkConnected: false
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: true,
                isIPadLinkConnected: true
            ),
            .useCachedSnapshotOrSkip
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: true,
                isIPadLinkConnected: false
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        )
    }

    func testUnifiedRelayPolicyBoundsDeadlinesAndEnforcesSelectionAndPro() {
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: false,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: false
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotSelected)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: false,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: false
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotSelected)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: true,
                hasProAccess: false,
                localReaderReady: false,
                isIPadLinkConnected: true
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.proRequired)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: true
            ),
            .relayWithDeadline(0.45)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: false
            ),
            .relayWithDeadline(0.55)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: false
            ),
            .relayWithDeadline(2.40)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: true,
                isIPadLinkConnected: true,
                iPadReaderReady: false
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.navigatorNotReady)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: true,
                isIPadLinkConnected: true,
                iPadReaderReady: true
            ),
            .relayWithDeadline(0.25)
        )
    }

    func testReaderAvailabilityAllowsForegroundInactiveAndRejectsBackground() {
        XCTAssertTrue(
            WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
                applicationState: .inactive,
                sceneActivationStates: []
            )
        )
        XCTAssertTrue(
            WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
                applicationState: .active,
                sceneActivationStates: [.foregroundInactive]
            )
        )
        XCTAssertTrue(
            WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
                applicationState: .inactive,
                sceneActivationStates: [.foregroundInactive]
            )
        )
        XCTAssertFalse(
            WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
                applicationState: .background,
                sceneActivationStates: [.foregroundActive]
            )
        )
        XCTAssertFalse(
            WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
                applicationState: .inactive,
                sceneActivationStates: [.background]
            )
        )
    }

    func testUnifiedReplyResolutionRecognizesUnifiedPayloads() {
        let reply: [String: Any] = [
            "unified": true,
            "iphone": ["status": "ok", "ok": true, "didTurnPage": true],
            "ipad": ["status": "error", "ok": false, "errorCode": WatchPageTurnErrorCode.iPadNotSelected]
        ]
        XCTAssertEqual(WatchUnifiedReplyResolution.resolve(reply), .unified)
    }

    func testUnifiedReplyResolutionPreventsDoubleTurnWhenLegacyIPhoneAlreadyHandledAutoTarget() {
        let legacyTurnSuccess: [String: Any] = [
            "status": "ok",
            "ok": true,
            "route": "direct",
            "target": "iphone",
            "didTurnPage": true
        ]
        XCTAssertEqual(
            WatchUnifiedReplyResolution.resolve(legacyTurnSuccess),
            .legacyIPhoneHandledOnlyFanOutIPad
        )

        let legacyNavigatorNotReady: [String: Any] = [
            "status": "error",
            "ok": false,
            "route": "direct",
            "errorCode": "NAVIGATOR_NOT_READY",
            "error": "reader is not ready"
        ]
        XCTAssertEqual(
            WatchUnifiedReplyResolution.resolve(legacyNavigatorNotReady),
            .legacyIPhoneHandledOnlyFanOutIPad
        )
    }

    func testUnifiedReplyResolutionFallsBackToBothRoutesOnlyWhenIgnoredOrEmpty() {
        let ignoredReply: [String: Any] = [
            "status": "ignored",
            "reason": "unsupported target"
        ]
        XCTAssertEqual(WatchUnifiedReplyResolution.resolve(ignoredReply), .legacyIgnoredFanOutBoth)
        XCTAssertEqual(WatchUnifiedReplyResolution.resolve([:]), .legacyIgnoredFanOutBoth)
    }

    @MainActor
    func testWatchBlindTapClassifierDistinguishesSingleDoubleAndCancellation() {
        var commands: [PageCommand] = []
        var scheduled: (@MainActor () -> Void)?

        let classifier = WatchBlindTapClassifier(
            doubleTapWindow: 0.22,
            scheduler: { _, action in
                scheduled = action
                return { scheduled = nil }
            },
            onCommand: { commands.append($0) }
        )

        // Single tap -> .next once window expires.
        classifier.registerTap()
        XCTAssertTrue(classifier.hasPendingSingleTap)
        scheduled?()
        XCTAssertEqual(commands, [.next])

        // Double tap within window -> cancels single tap, fires .prev immediately.
        classifier.registerTap()
        classifier.registerTap()
        XCTAssertFalse(classifier.hasPendingSingleTap)
        scheduled?()
        XCTAssertEqual(commands, [.next, .prev])

        // Cancellation (swipe/long-press/scene inactive) drops pending tap.
        classifier.registerTap()
        classifier.cancelPendingTap()
        scheduled?()
        XCTAssertEqual(commands, [.next, .prev])
    }

    func testActiveIPhoneSuppressesStaleIPadRelayErrorsOnWatch() {
        // When iPhone PagePilot is actively open in foreground (even before opening a book),
        // an offline previously-paired iPad must never show a disconnect error on Watch.
        let activeIPhoneState = WatchReaderRoutingState(
            iPhoneReady: false,
            iPadReady: false,
            iPhoneAppActive: true,
            iPadError: "iPad timeout"
        )
        XCTAssertEqual(activeIPhoneState.visibleError, "")

        XCTAssertFalse(
            WatchReaderRoutingState.shouldSurfaceIPadRelayError(
                iPhoneAppActive: true,
                hasConnectedIPadThisSession: true
            )
        )
        XCTAssertFalse(
            WatchReaderRoutingState.shouldSurfaceIPadRelayError(
                iPhoneAppActive: false,
                hasConnectedIPadThisSession: false
            )
        )
        XCTAssertTrue(
            WatchReaderRoutingState.shouldSurfaceIPadRelayError(
                iPhoneAppActive: false,
                hasConnectedIPadThisSession: true
            )
        )

        // When iPhone is in foreground and iPad isn't linked, status & turn skip waiting on offline iPad immediately.
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: false,
                localAppActive: true
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        )
        XCTAssertEqual(
            WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: true,
                hasProAccess: true,
                localReaderReady: false,
                isIPadLinkConnected: false,
                localAppActive: true
            ),
            .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        )
    }
}
