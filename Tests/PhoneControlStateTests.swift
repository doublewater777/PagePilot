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

    func testDimmingStateSavesAndRestoresBrightnessSafely() {
        var state = PhoneControlDimmingState()
        XCTAssertFalse(state.isDimmed)
        XCTAssertNil(state.restore())

        let dimmed = state.toggle(currentBrightness: 0.72)
        XCTAssertTrue(state.isDimmed)
        XCTAssertEqual(dimmed, PhoneControlDimmingState.dimmedBrightness, accuracy: 0.001)
        XCTAssertEqual(state.savedBrightness ?? -1, 0.72, accuracy: 0.001)

        let restored = state.toggle(currentBrightness: dimmed)
        XCTAssertFalse(state.isDimmed)
        XCTAssertEqual(restored, 0.72, accuracy: 0.001)
        XCTAssertNil(state.savedBrightness)
        XCTAssertNil(state.restore())
    }

    func testDimmingDoesNotBrightenAlreadyVeryDimScreen() {
        var state = PhoneControlDimmingState()
        let dimmed = state.toggle(currentBrightness: 0.02)
        XCTAssertEqual(dimmed, 0.02, accuracy: 0.001)
        XCTAssertEqual(state.restore() ?? -1, 0.02, accuracy: 0.001)
    }
}
