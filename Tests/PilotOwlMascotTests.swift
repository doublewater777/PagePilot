//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class PilotOwlMascotTests: XCTestCase {
    func testPostcardSealHasItsPicture() {
        XCTAssertNotNil(UIImage(named: "MascotOwlReading"))
    }
}
