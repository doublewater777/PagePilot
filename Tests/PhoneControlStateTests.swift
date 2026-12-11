//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class PhoneControlStateTests: XCTestCase {
    func testSnapshotParsesValidReadyPayload() {
        let payload: [String: Any] = [
            "ok": true,
            "readerReady": true,
            "bookTitle": "  Morning Mist & Paper  ",
            "bookProgress": 0.425,
            "didTurnPage": true
        ]
        let snapshot = PhoneControlSnapshot(payload: payload)
        XCTAssertTrue(snapshot.ok)
        XCTAssertTrue(snapshot.readerReady)
        XCTAssertEqual(snapshot.bookTitle, "Morning Mist & Paper")
        XCTAssertEqual(snapshot.bookProgress, 0.425, accuracy: 0.0001)
        XCTAssertEqual(snapshot.didTurnPage, true)
        XCTAssertNil(snapshot.errorCode)
    }

    func testSnapshotClampsOutOfRangeProgress() {
        let high = PhoneControlSnapshot(payload: ["ok": true, "bookProgress": 1.8])
        let low = PhoneControlSnapshot(payload: ["ok": true, "bookProgress": -0.3])
        XCTAssertEqual(high.bookProgress, 1.0)
        XCTAssertEqual(low.bookProgress, 0.0)
    }

    func testSnapshotParsesErrorPayload() {
        let proRequired = PhoneControlSnapshot.error(WatchPageTurnErrorCode.proRequired)
        XCTAssertFalse(proRequired.ok)
        XCTAssertFalse(proRequired.readerReady)
        XCTAssertEqual(proRequired.errorCode, WatchPageTurnErrorCode.proRequired)
        XCTAssertEqual(proRequired.bookTitle, "")
    }

    func testVolumeKeyBehaviorTurnsPageOnlyWhenReadyAndForeground() {
        XCTAssertEqual(
            PhoneControlVolumeKeyBridge.behavior(
                isActive: true,
                hasProAccess: true,
                hasSelectedTarget: true,
                isPresentingModal: false
            ),
            .turnPage
        )
        XCTAssertEqual(
            PhoneControlVolumeKeyBridge.behavior(
                isActive: false,
                hasProAccess: true,
                hasSelectedTarget: true,
                isPresentingModal: false
            ),
            .controlVolume
        )
        XCTAssertEqual(
            PhoneControlVolumeKeyBridge.behavior(
                isActive: true,
                hasProAccess: false,
                hasSelectedTarget: true,
                isPresentingModal: false
            ),
            .controlVolume
        )
        XCTAssertEqual(
            PhoneControlVolumeKeyBridge.behavior(
                isActive: true,
                hasProAccess: true,
                hasSelectedTarget: false,
                isPresentingModal: false
            ),
            .controlVolume
        )
        XCTAssertEqual(
            PhoneControlVolumeKeyBridge.behavior(
                isActive: true,
                hasProAccess: true,
                hasSelectedTarget: true,
                isPresentingModal: true
            ),
            .controlVolume
        )
    }

    func testRemoteControlTrialQuotaTracksFreeTurnsUntilExhausted() throws {
        let suite = "PhoneControlTrialQuotaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(RemoteControlTrialQuota.usedTurns(defaults: defaults), 0)
        XCTAssertEqual(
            RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: false, defaults: defaults),
            RemoteControlTrialQuota.freeTurnLimit
        )
        XCTAssertTrue(RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: false, defaults: defaults))

        for step in 1...RemoteControlTrialQuota.freeTurnLimit {
            let remaining = RemoteControlTrialQuota.recordSuccessfulFreeTurn(hasProAccess: false, defaults: defaults)
            XCTAssertEqual(remaining, RemoteControlTrialQuota.freeTurnLimit - step)
        }

        XCTAssertEqual(RemoteControlTrialQuota.usedTurns(defaults: defaults), RemoteControlTrialQuota.freeTurnLimit)
        XCTAssertEqual(RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: false, defaults: defaults), 0)
        XCTAssertFalse(RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: false, defaults: defaults))

        // Pro users are always allowed and do not consume free turns.
        XCTAssertTrue(RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: true, defaults: defaults))
        XCTAssertEqual(RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: true, defaults: defaults), .max)

        RemoteControlTrialQuota.reset(defaults: defaults)
        XCTAssertEqual(RemoteControlTrialQuota.usedTurns(defaults: defaults), 0)
        XCTAssertEqual(RemoteControlTrialQuota.recordSuccessfulFreeTurn(hasProAccess: true, defaults: defaults), .max)
        XCTAssertEqual(RemoteControlTrialQuota.usedTurns(defaults: defaults), 0)
    }

    func testPhoneControlInputMethodAnalyticsValuesAreStable() {
        XCTAssertEqual(PhoneControlInputMethod.tap.rawValue, "tap")
        XCTAssertEqual(PhoneControlInputMethod.swipe.rawValue, "swipe")
        XCTAssertEqual(PhoneControlInputMethod.volumeKey.rawValue, "volume_key")
    }
}
