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

    // iPhone Duo half-folded Book pose trailing half width:
    // 951pt total - 84pt vertical bar - 40pt division band = 827pt across two halves:
    // 455.5pt full half + 371.5pt bar-adjacent half.
    private let duoNarrowHalfWidth: CGFloat = 371.5

    func testSplitPaneMinimumsFitInsideDuoHalfFoldedHalf() {
        XCTAssertLessThan(DuoLayoutPolicy.deskPrimaryMinWidth, duoNarrowHalfWidth)
        XCTAssertLessThan(DuoLayoutPolicy.deskSecondaryMinWidth, duoNarrowHalfWidth)
        XCTAssertLessThan(DuoLayoutPolicy.journalPrimaryMinWidth, duoNarrowHalfWidth)
        XCTAssertLessThan(DuoLayoutPolicy.journalSecondaryMinWidth, duoNarrowHalfWidth)
    }

    func testUsesSplitPanesAcrossDuoIPhoneAndIPadGeometries() {
        let minWidth = DuoLayoutPolicy.deskSplitMinTotalWidth

        // iPhone Duo Outer Portrait (466×678, compact/regular)
        XCTAssertFalse(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            viewportSize: CGSize(width: 382, height: 614),
            minTotalWidth: minWidth
        ))

        // iPhone Duo Outer Landscape (678×466, compact/compact)
        XCTAssertFalse(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .compact,
            verticalSizeClass: .compact,
            viewportSize: CGSize(width: 594, height: 420),
            minTotalWidth: minWidth
        ))

        // iPhone Duo Inner Portrait (669×951, regular/regular) — portrait stays single column
        XCTAssertFalse(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            viewportSize: CGSize(width: 669, height: 951),
            minTotalWidth: minWidth
        ))

        // iPhone Duo Inner Landscape (951×669, safe content 867×611, regular/regular) — two panes
        XCTAssertTrue(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            viewportSize: CGSize(width: 867, height: 611),
            minTotalWidth: minWidth
        ))

        // Plus/Max iPhone Landscape (932×430, regular/compact) — MUST stay single column
        XCTAssertFalse(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .regular,
            verticalSizeClass: .compact,
            viewportSize: CGSize(width: 932, height: 430),
            minTotalWidth: minWidth
        ))

        // iPad Pro Landscape (1194×834, regular/regular) — two panes
        XCTAssertTrue(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            viewportSize: CGSize(width: 1194, height: 834),
            minTotalWidth: minWidth
        ))

        // iPad Split View narrow window (438×834, compact/regular) — single column
        XCTAssertFalse(DuoLayoutPolicy.usesSplitPanes(
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            viewportSize: CGSize(width: 438, height: 834),
            minTotalWidth: minWidth
        ))
    }

    func testBookshelfColumnCountRoundingAndHingeEvenPreference() {
        // Very narrow Split View / popover width drops to 2 columns
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 260, hasHinge: false), 2)

        // iPhone Duo outer content width (~350pt after padding) fits 3 columns comfortably
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 350, hasHinge: false), 3)

        // Wide single-column view with a display hinge prefers an even column count so the
        // 40pt hinge band lands cleanly in a gutter between book covers rather than splitting a cover.
        let unhingedCount = DuoLayoutPolicy.bookshelfColumnCount(for: 629, hasHinge: false)
        let hingedCount = DuoLayoutPolicy.bookshelfColumnCount(for: 629, hasHinge: true)
        XCTAssertEqual(unhingedCount, 5)
        XCTAssertEqual(hingedCount, 6)
        XCTAssertTrue(hingedCount.isMultiple(of: 2))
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
