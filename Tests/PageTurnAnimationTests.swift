//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumNavigator
import XCTest
@testable import PagePilot

final class PageTurnAnimationTests: XCTestCase {
    func testReduceMotionDegradesCurlAndSlideToFade() {
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .curl, reduceMotion: false), .curl)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .slide, reduceMotion: false), .slide)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .curl, reduceMotion: true), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .slide, reduceMotion: true), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .fade, reduceMotion: true), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .none, reduceMotion: true), .none)
    }

    func testVisualForwardPolarityHandlesLTRAndRTL() {
        XCTAssertTrue(PageTurnDirection.forward.isVisuallyForward(readingProgression: .ltr))
        XCTAssertFalse(PageTurnDirection.backward.isVisuallyForward(readingProgression: .ltr))
        XCTAssertTrue(PageTurnDirection.right.isVisuallyForward(readingProgression: .ltr))
        XCTAssertFalse(PageTurnDirection.left.isVisuallyForward(readingProgression: .ltr))

        // In RTL books, tapping the left edge advances forward.
        XCTAssertTrue(PageTurnDirection.left.isVisuallyForward(readingProgression: .rtl))
        XCTAssertFalse(PageTurnDirection.right.isVisuallyForward(readingProgression: .rtl))
    }

    func testCuratedFontFamiliesHaveCleanUnquotedCSSNames() {
        assertCleanCSSFont(FontFamily.songti)
        assertCleanCSSFont(FontFamily.pingFang)
        assertCleanCSSFont(FontFamily.kaiti)
        assertCleanCSSFont(FontFamily.yuanti)
        assertCleanCSSFont(FontFamily.literata)
        assertCleanCSSFont(FontFamily.georgia)
        assertCleanCSSFont(FontFamily.palatino)
        assertCleanCSSFont(FontFamily.baskerville)
    }

    private func assertCleanCSSFont(_ family: FontFamily) {
        let name: String = family.rawValue
        XCTAssertFalse(name.isEmpty)
        XCTAssertFalse(name.contains("\""))
        XCTAssertFalse(name.contains(","))
    }
}
