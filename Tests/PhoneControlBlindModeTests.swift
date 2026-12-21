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

    func testExistingUpgraderKeepsClassicButtonsWithoutModalPopup() {
        let suite = "WhatsNewUpgrader.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Simulate existing user from an earlier version.
        defaults.set(true, forKey: OnboardingSamplePublication.initialSeedDoneKey)

        let style = RemoteControlWhatsNewPolicy.bootstrapIfNeeded(defaults: defaults)
        XCTAssertEqual(style, .classicButtons)
        XCTAssertEqual(defaults.string(forKey: RemoteTurnControlStyle.userDefaultsKey), RemoteTurnControlStyle.classicButtons.rawValue)
        XCTAssertFalse(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))

        // User switches via inline remote switcher or settings; choice persists across launches.
        RemoteControlWhatsNewPolicy.applyChoice(.blindTap, defaults: defaults, syncToWatch: false)
        XCTAssertEqual(defaults.string(forKey: RemoteTurnControlStyle.userDefaultsKey), RemoteTurnControlStyle.blindTap.rawValue)
        XCTAssertFalse(RemoteControlWhatsNewPolicy.shouldShowWhatsNew(defaults: defaults))

        // Subsequent launches stay on the user's chosen style and never show a modal popup.
        XCTAssertEqual(RemoteControlWhatsNewPolicy.bootstrapIfNeeded(defaults: defaults), .blindTap)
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
}
