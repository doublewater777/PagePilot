//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared

enum LCPModuleError: Error { case lcpNotEnabled }

struct LCPPublication {
    let localURL: FileURL
    let suggestedFilename: String
}

protocol LCPModuleAPI {
    init(readium: Readium)
    func fulfill(_ file: FileURL, progress: @escaping (Double) -> Void) async throws -> LCPPublication
}

extension LCPModuleAPI {
    func canFulfill(_ file: FileURL) -> Bool { file.pathExtension == .lcpl }
}

final class LCPModule: LCPModuleAPI {
    init(readium: Readium) {}
    func fulfill(_ file: FileURL, progress: @escaping (Double) -> Void) async throws -> LCPPublication {
        throw LCPModuleError.lcpNotEnabled
    }
}
