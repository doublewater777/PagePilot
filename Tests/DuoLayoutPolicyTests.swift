//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CoreGraphics
import SwiftUI
import XCTest
@testable import PagePilot

final class DuoLayoutPolicyTests: XCTestCase {
    func testShelfHasFourCoversInARowOnAPhoneAndUpToSixOnAnIPad() {
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 240), 3)
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 335), 4)
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 362), 4)
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 900), 6)
    }

    func testTwoPagesMeetAtTheFold() {
        let bar = UIEdgeInsets(top: 29, left: 0, bottom: 29, right: 84)
        let unfolded = DuoLayoutPolicy.pageFrame(in: CGRect(x: 0, y: 0, width: 951, height: 669), insets: bar)
        XCTAssertEqual(unfolded, CGRect(x: 73.5, y: 29, width: 804, height: 611))
        XCTAssertEqual(unfolded.midX, 475.5)

        // The outer screen has no room for two.
        let outer = DuoLayoutPolicy.pageFrame(in: CGRect(x: 0, y: 0, width: 466, height: 678), insets: bar)
        XCTAssertEqual(outer, CGRect(x: 0, y: 29, width: 382, height: 620))
    }

    func testFloatingControlPlacementFlatAndTableTopStaysCenteredInSafeBounds() {
        // Outer Duo portrait with 84pt trailing vertical bar -> safe X is [0, 382]
        let outerSafe = CGRect(x: 0, y: 29, width: 382, height: 614)
        let outerPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: outerSafe,
            activeDivision: nil
        )
        XCTAssertEqual(outerPlacement.centerX, 191, accuracy: 0.01)
        XCTAssertEqual(outerPlacement.maxWidth, 354, accuracy: 0.01)
        XCTAssertFalse(outerPlacement.avoidsVerticalDivision)

        // Inner Landscape flat with 84pt trailing vertical bar -> safe X is [0, 867]
        let innerSafe = CGRect(x: 0, y: 29, width: 867, height: 611)
        let flatPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: innerSafe,
            activeDivision: nil
        )
        XCTAssertEqual(flatPlacement.centerX, 433.5, accuracy: 0.01)
        XCTAssertEqual(flatPlacement.maxWidth, 500, accuracy: 0.01)
        XCTAssertFalse(flatPlacement.avoidsVerticalDivision)

        // Table-top pose (horizontal 40pt division band across the middle) keeps bottom dock centered
        let horizontalDivision = CGRect(x: 0, y: 314.5, width: 951, height: 40)
        let tableTopPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: innerSafe,
            activeDivision: horizontalDivision
        )
        XCTAssertEqual(tableTopPlacement.centerX, 433.5, accuracy: 0.01)
        XCTAssertEqual(tableTopPlacement.maxWidth, 500, accuracy: 0.01)
        XCTAssertFalse(tableTopPlacement.avoidsVerticalDivision)
    }

    func testFloatingControlPlacementBookPoseAvoidsVerticalDivisionWithTrailingAndLeadingBar() {
        let verticalDivision = CGRect(x: 455.5, y: 0, width: 40, height: 669)

        // Fullscreen Book pose (84pt trailing bar -> leading half 455.5pt > trailing half 371.5pt)
        let trailingBarSafe = CGRect(x: 0, y: 29, width: 867, height: 611)
        let leadingHalfPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: trailingBarSafe,
            activeDivision: verticalDivision
        )
        XCTAssertTrue(leadingHalfPlacement.avoidsVerticalDivision)
        XCTAssertEqual(leadingHalfPlacement.centerX, 227.75, accuracy: 0.01)
        XCTAssertEqual(leadingHalfPlacement.maxWidth, 427.5, accuracy: 0.01)
        XCTAssertLessThanOrEqual(
            leadingHalfPlacement.centerX + leadingHalfPlacement.maxWidth / 2,
            verticalDivision.minX
        )

        // Split View Book pose (84pt leading bar -> trailing half 455.5pt > leading half 371.5pt)
        let leadingBarSafe = CGRect(x: 84, y: 29, width: 867, height: 611)
        let trailingHalfPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: leadingBarSafe,
            activeDivision: verticalDivision
        )
        XCTAssertTrue(trailingHalfPlacement.avoidsVerticalDivision)
        XCTAssertEqual(trailingHalfPlacement.centerX, 723.25, accuracy: 0.01)
        XCTAssertEqual(trailingHalfPlacement.maxWidth, 427.5, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(
            trailingHalfPlacement.centerX - trailingHalfPlacement.maxWidth / 2,
            verticalDivision.maxX
        )
    }
}
