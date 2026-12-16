//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class PhoneControlStateTests: XCTestCase {
    func testRemoteReadinessRequiresLiveLinkAndCurrentBook() {
        let book = PhoneControlSnapshot(payload: ["ok": true, "readerReady": true, "bookTitle": "A"])
        XCTAssertEqual(RemoteReaderState.resolve(hasTarget: false, connected: true, snapshot: book), .unselected)
        XCTAssertEqual(RemoteReaderState.resolve(hasTarget: true, connected: false, snapshot: book), .disconnected)
        XCTAssertEqual(RemoteReaderState.resolve(hasTarget: true, connected: true, snapshot: nil), .checking)
        XCTAssertEqual(RemoteReaderState.resolve(hasTarget: true, connected: true, snapshot: book), .ready)
    }

    func testConnectedWithoutBookIsDifferentFromLinkFailureOrPaywall() {
        func state(_ response: PhoneControlSnapshot) -> RemoteReaderState {
            RemoteReaderState.resolve(hasTarget: true, connected: true, snapshot: response)
        }
        XCTAssertEqual(state(PhoneControlSnapshot(payload: ["ok": true, "readerReady": false])), .waitingForBook)
        XCTAssertEqual(state(.error(WatchPageTurnErrorCode.navigatorNotReady)), .waitingForBook)
        XCTAssertEqual(state(.error(WatchPageTurnErrorCode.iPadNotFound)), .disconnected)
        XCTAssertEqual(state(.error(WatchPageTurnErrorCode.proRequired)), .proRequired)
    }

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

    func testPhoneControlInputMethodAnalyticsValuesAreStable() {
        XCTAssertEqual(PhoneControlInputMethod.tap.rawValue, "tap")
        XCTAssertEqual(PhoneControlInputMethod.swipe.rawValue, "swipe")
    }
}
