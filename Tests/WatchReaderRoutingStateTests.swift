import XCTest
@testable import PagePilot

final class WatchReaderRoutingStateTests: XCTestCase {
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
}
