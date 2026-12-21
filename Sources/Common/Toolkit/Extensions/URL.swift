//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

func uniquePathComponent(_ pathComponent: String?, isAvailable: (String) -> Bool) -> String {
    let base = pathComponent ?? UUID().uuidString
    let rawExt = (base as NSString).pathExtension
    let ext = rawExt.isEmpty ? "" : ".\(rawExt)"
    let stem = (base as NSString).deletingPathExtension
    var candidate = base
    var i = 0
    while !isAvailable(candidate) {
        i += 1
        candidate = "\(stem) \(i)\(ext)"
    }
    return candidate
}

public extension URL {
    func appendingUniquePathComponent(_ pathComponent: String? = nil) -> URL {
        let unique = uniquePathComponent(pathComponent) { candidate in
            !((try? appendingPathComponent(candidate).checkResourceIsReachable()) ?? false)
        }
        return appendingPathComponent(unique)
    }
}
