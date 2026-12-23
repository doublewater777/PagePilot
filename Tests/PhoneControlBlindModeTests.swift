//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

@MainActor
final class PhoneControlBlindModeTests: XCTestCase {
    func testSingleTapFiresNextWhenDoubleTapWindowElapses() {
        var events: [(PageCommand, PhoneControlInputMethod)] = []
        var scheduledCallback: (@MainActor () -> Void)?

        let classifier = PhoneControlBlindTapClassifier(
            doubleTapWindow: 0.22,
            scheduler: { _, action in
                scheduledCallback = action
                return { scheduledCallback = nil }
            },
            onAction: { command, method in
                events.append((command, method))
            }
        )

        classifier.registerTap()
        XCTAssertTrue(classifier.hasPendingSingleTap)
        XCTAssertTrue(events.isEmpty)

        scheduledCallback?()
        XCTAssertFalse(classifier.hasPendingSingleTap)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.0, .next)
        XCTAssertEqual(events.first?.1, .blindTap)
    }

    func testDoubleTapCancelsSingleTapAndFiresPreviousImmediately() {
        var events: [(PageCommand, PhoneControlInputMethod)] = []
        var wasCancelled = false
        var scheduledCallback: (@MainActor () -> Void)?

        let classifier = PhoneControlBlindTapClassifier(
            doubleTapWindow: 0.22,
            scheduler: { _, action in
                scheduledCallback = action
                return {
                    wasCancelled = true
                    scheduledCallback = nil
                }
            },
            onAction: { command, method in
                events.append((command, method))
            }
        )

        classifier.registerTap()
        XCTAssertTrue(classifier.hasPendingSingleTap)

        classifier.registerTap()
        XCTAssertTrue(wasCancelled)
        XCTAssertFalse(classifier.hasPendingSingleTap)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.0, .prev)
        XCTAssertEqual(events.first?.1, .blindDoubleTap)

        // Even if the cancelled timer fired late, it must not emit a duplicate `.next`.
        scheduledCallback?()
        XCTAssertEqual(events.count, 1)
    }

    func testCancelPendingTapPreventsStaleTurnOnSwipeOrLongPressExit() {
        var events: [(PageCommand, PhoneControlInputMethod)] = []
        var scheduledCallback: (@MainActor () -> Void)?

        let classifier = PhoneControlBlindTapClassifier(
            doubleTapWindow: 0.22,
            scheduler: { _, action in
                scheduledCallback = action
                return { scheduledCallback = nil }
            },
            onAction: { command, method in
                events.append((command, method))
            }
        )

        classifier.registerTap()
        classifier.cancelPendingTap()
        XCTAssertFalse(classifier.hasPendingSingleTap)

        scheduledCallback?()
        XCTAssertTrue(events.isEmpty)
    }

    func testPhoneControlVolumeBridgeRespectsReadyStateAndUserOptInPolicy() {
        let bridge = PhoneControlVolumeBridge()
        XCTAssertEqual(bridge.volumeKeyBehavior, .controlVolume)

        bridge.isRemoteReady = true
        XCTAssertEqual(bridge.volumeKeyBehavior, .turnPage)

        // App Review 2.5.9: must remain opt-in when the user has not enabled Volume Key Page Turn.
        XCTAssertFalse(
            VolumeKeyDecisionPolicy.shouldIntercept(
                VolumeKeyState(
                    isEnabled: false,
                    isKeyWindow: true,
                    isOtherAudioPlaying: false,
                    providerBehavior: bridge.volumeKeyBehavior
                )
            )
        )
        XCTAssertTrue(
            VolumeKeyDecisionPolicy.shouldIntercept(
                VolumeKeyState(
                    isEnabled: true,
                    isKeyWindow: true,
                    isOtherAudioPlaying: false,
                    providerBehavior: bridge.volumeKeyBehavior
                )
            )
        )
    }

    func testFreshInstallDefaultsToBlindTapWithoutShowingWhatsNew() {
        let suite = "WhatsNewFresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let style = RemoteControlWhatsNewPolicy.bootstrapIfNeeded(defaults: defaults)
        XCTAssertEqual(style, .blindTap)
        XCTAssertEqual(defaults.string(forKey: RemoteTurnControlStyle.userDefaultsKey), RemoteTurnControlStyle.blindTap.rawValue)
        XCTAssertFalse(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))
    }

    func testExistingUpgraderKeepsClassicButtonsAndShowsWatchWhatsNewOnce() {
        let suite = "WhatsNewUpgrader.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Simulate existing user from an earlier version.
        defaults.set(true, forKey: OnboardingSamplePublication.initialSeedDoneKey)

        let style = RemoteControlWhatsNewPolicy.bootstrapIfNeeded(defaults: defaults)
        XCTAssertEqual(style, .classicButtons)
        XCTAssertEqual(defaults.string(forKey: RemoteTurnControlStyle.userDefaultsKey), RemoteTurnControlStyle.classicButtons.rawValue)
        XCTAssertTrue(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))

        // User chooses blindTap from the animated Watch What's New sheet; choice persists and sheet won't repeat.
        RemoteControlWhatsNewPolicy.applyChoice(.blindTap, defaults: defaults, syncToWatch: false)
        XCTAssertEqual(defaults.string(forKey: RemoteTurnControlStyle.userDefaultsKey), RemoteTurnControlStyle.blindTap.rawValue)
        XCTAssertFalse(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))

        // Subsequent launches stay on the user's chosen style and do not re-show What's New.
        XCTAssertEqual(RemoteControlWhatsNewPolicy.bootstrapIfNeeded(defaults: defaults), .blindTap)
        XCTAssertFalse(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))
    }

    func testPriorBootstrappedUserOnOlderReleaseSeesWatchWhatsNewOnceWithoutLosingStyle() {
        let suite = "WhatsNewV1Upgrade.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(true, forKey: RemoteControlWhatsNewPolicy.Keys.bootstrapped)
        defaults.set("blind_tap_v1", forKey: RemoteControlWhatsNewPolicy.Keys.seenReleaseID)
        defaults.set(RemoteTurnControlStyle.blindTap.rawValue, forKey: RemoteTurnControlStyle.userDefaultsKey)

        let style = RemoteControlWhatsNewPolicy.bootstrapIfNeeded(defaults: defaults)
        XCTAssertEqual(style, .blindTap)
        XCTAssertTrue(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))

        RemoteControlWhatsNewPolicy.markWhatsNewSeen(defaults: defaults)
        XCTAssertFalse(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))
    }

    func testWatchInitialStylePreservesClassicForExistingUpgraderAndBlindTapForFreshInstall() {
        // Fresh Watch install with no synced setting defaults to blindTap.
        XCTAssertEqual(
            RemoteTurnControlStyle.resolveWatchInitialStyle(
                savedRawStyle: nil,
                watchPageTurnCount: 0,
                hasSavedLegacyWatchSetting: false
            ),
            .blindTap
        )

        // Existing Watch upgrader who opens Watch before iPhone syncs preserves classicButtons.
        XCTAssertEqual(
            RemoteTurnControlStyle.resolveWatchInitialStyle(
                savedRawStyle: nil,
                watchPageTurnCount: 5,
                hasSavedLegacyWatchSetting: false
            ),
            .classicButtons
        )
        XCTAssertEqual(
            RemoteTurnControlStyle.resolveWatchInitialStyle(
                savedRawStyle: nil,
                watchPageTurnCount: 0,
                hasSavedLegacyWatchSetting: true
            ),
            .classicButtons
        )

        // Explicit value synced from iPhone always wins.
        XCTAssertEqual(
            RemoteTurnControlStyle.resolveWatchInitialStyle(
                savedRawStyle: RemoteTurnControlStyle.blindTap.rawValue,
                watchPageTurnCount: 42,
                hasSavedLegacyWatchSetting: true
            ),
            .blindTap
        )
    }

    func testBlindSurfaceStateMachineZeroDelayTapRestingThumbAndSwipeBack() {
        var sm = BlindSurfaceGestureStateMachine(config: .iPhone)
        let t0 = Date(timeIntervalSince1970: 1_000)

        // 1. Short crisp tap -> .next immediately on touch-up (0ms delay)
        sm.begin(x: 150, y: 300, at: t0)
        XCTAssertEqual(sm.end(x: 154, y: 303, at: t0.addingTimeInterval(0.08)), .next)

        // 2. Resting thumb (>320ms without swipe) -> silently disarms, never emits phantom turn
        sm.begin(x: 150, y: 300, at: t0)
        XCTAssertEqual(sm.end(x: 152, y: 301, at: t0.addingTimeInterval(0.60)), .none)

        // 3. Swipe down >=44pt -> arms detent on move, commits .previous on lift
        sm.begin(x: 150, y: 300, at: t0)
        XCTAssertEqual(sm.move(x: 152, y: 350, at: t0.addingTimeInterval(0.10)), .armedPrevious)
        XCTAssertTrue(sm.isPreviousArmed)
        XCTAssertEqual(sm.end(x: 153, y: 356, at: t0.addingTimeInterval(0.16)), .previous)

        // 4. Swipe right >=44pt -> also commits .previous
        sm.begin(x: 150, y: 300, at: t0)
        XCTAssertEqual(sm.move(x: 202, y: 304, at: t0.addingTimeInterval(0.10)), .armedPrevious)
        XCTAssertEqual(sm.end(x: 210, y: 305, at: t0.addingTimeInterval(0.15)), .previous)

        // 5. Armed swipe-back retracted back toward start -> disarms cleanly and emits .none
        sm.begin(x: 150, y: 300, at: t0)
        XCTAssertEqual(sm.move(x: 150, y: 352, at: t0.addingTimeInterval(0.10)), .armedPrevious)
        XCTAssertEqual(sm.move(x: 150, y: 312, at: t0.addingTimeInterval(0.18)), .disarmedPrevious)
        XCTAssertFalse(sm.isPreviousArmed)
        XCTAssertEqual(sm.end(x: 150, y: 308, at: t0.addingTimeInterval(0.22)), .none)

        // 6. Palm / oversized contact rejected cleanly
        sm.begin(x: 150, y: 300, at: t0, majorRadius: 64)
        XCTAssertEqual(sm.end(x: 150, y: 300, at: t0.addingTimeInterval(0.08)), .none)
    }

    func testIdempotentTurnTrackerCoalescesLagRetriesAndUnlocksOnAck() {
        var tracker = IdempotentTurnTracker(coalesceWindow: 0.75)
        let t0 = Date(timeIntervalSince1970: 2_000)

        XCTAssertTrue(tracker.shouldDispatch(.next, positionKey: "Sapiens|4200", at: t0))
        // Rapid retry on same unacknowledged page is coalesced
        XCTAssertFalse(tracker.shouldDispatch(.next, positionKey: "Sapiens|4200", at: t0.addingTimeInterval(0.25)))
        // Opposite direction is never coalesced
        XCTAssertTrue(tracker.shouldDispatch(.prev, positionKey: "Sapiens|4200", at: t0.addingTimeInterval(0.30)))
        // Once acknowledged, next deliberate turn dispatches immediately
        tracker.acknowledge(newPositionKey: "Sapiens|4210")
        XCTAssertTrue(tracker.shouldDispatch(.next, positionKey: "Sapiens|4210", at: t0.addingTimeInterval(0.35)))
    }

    func testSlumberGuardStagesEscalateFromActiveToArmorToSleep() {
        XCTAssertEqual(SlumberGuardStage.resolve(idleSeconds: 60), .active)
        XCTAssertEqual(SlumberGuardStage.resolve(idleSeconds: 300), .bookmarkArmor)
        XCTAssertEqual(SlumberGuardStage.resolve(idleSeconds: 600), .bookmarkArmor)
        XCTAssertEqual(SlumberGuardStage.resolve(idleSeconds: 720), .systemSleepAllowed)
    }

    func testServerPositionIdempotencyGateDropsStaleDuplicateAfterAdvance() {
        var gate = ServerPositionIdempotencyGate(window: 2.0)
        let t0 = Date(timeIntervalSince1970: 3_000)
        let page1 = RemotePositionKey.make(title: "Dune", progress: 0.4200)
        let page2 = RemotePositionKey.make(title: "Dune", progress: 0.4215)

        // First turn from page1 executes cleanly.
        XCTAssertTrue(gate.shouldExecute(direction: .next, originPositionKey: page1, currentPositionKey: page1, at: t0))
        // Late duplicate arriving after reader has already advanced to page2 is dropped.
        XCTAssertFalse(gate.shouldExecute(direction: .next, originPositionKey: page1, currentPositionKey: page2, at: t0.addingTimeInterval(0.6)))
        // Deliberate turn targeting page2 executes cleanly.
        XCTAssertTrue(gate.shouldExecute(direction: .next, originPositionKey: page2, currentPositionKey: page2, at: t0.addingTimeInterval(0.8)))
        // Opposite direction (undo) from page1 is never dropped.
        XCTAssertTrue(gate.shouldExecute(direction: .prev, originPositionKey: page1, currentPositionKey: page2, at: t0.addingTimeInterval(0.9)))
        // After the 2.0s window expires, old origin keys are pruned.
        XCTAssertTrue(gate.shouldExecute(direction: .next, originPositionKey: page1, currentPositionKey: page2, at: t0.addingTimeInterval(2.5)))
        // Missing originPositionKey stays backwards-compatible and always executes.
        XCTAssertTrue(gate.shouldExecute(direction: .next, originPositionKey: nil, currentPositionKey: page2, at: t0.addingTimeInterval(2.6)))
    }

    func testTourControlPaintingsSwitchBetweenBlindTapAndClassicAndAllAssetsLoad() {
        XCTAssertEqual(TourControl.watch.painting(for: .iPhone, style: .blindTap), "TourTurnWatchBlind")
        XCTAssertEqual(TourControl.watch.painting(for: .iPhone, style: .classicButtons), "TourTurnWatch")
        XCTAssertEqual(TourControl.watch.painting(for: .iPad, style: .blindTap), "TourTurnWatchPadBlind")
        XCTAssertEqual(TourControl.watch.painting(for: .iPad, style: .classicButtons), "TourTurnWatchPad")
        XCTAssertEqual(TourControl.phone.painting(for: .iPhone, style: .blindTap), "TourTurnPhoneBlind")
        XCTAssertEqual(TourControl.phone.painting(for: .iPhone, style: .classicButtons), "TourTurnPhone")
        XCTAssertEqual(TourControl.phone.painting(for: .iPad, style: .blindTap), "TourTurnPhoneBlind")
        XCTAssertEqual(TourControl.phone.painting(for: .iPad, style: .classicButtons), "TourTurnPhone")
        XCTAssertEqual(TourControl.volume.painting(for: .iPhone, style: .blindTap), "TourTurnVolume")
        XCTAssertEqual(TourControl.volume.painting(for: .iPad, style: .blindTap), "TourTurnVolumePad")
        XCTAssertEqual(TourControl.clicker.painting(for: .iPhone, style: .blindTap), "TourTurnClicker")
        XCTAssertEqual(TourControl.clicker.painting(for: .iPad, style: .blindTap), "TourTurnClickerPad")

        for platform in [OnboardingFlow.Platform.iPhone, .iPad] {
            for control in TourControl.allCases {
                for style in RemoteTurnControlStyle.allCases {
                    let assetName = control.painting(for: platform, style: style)
                    XCTAssertNotNil(UIImage(named: assetName), "Missing painting asset in bundle: \(assetName)")
                }
            }
        }
    }
}
