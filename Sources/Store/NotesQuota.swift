//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Free-tier highlight quota: count global highlights, gate only creates.
enum NotesQuota {
    static let warningThreshold = 8

    enum AddDecision: Equatable {
        case allow
        case allowWithWarning(remaining: Int)
        case blocked(limit: Int)
    }

    static func evaluateAdd(currentCount: Int, hasProAccess: Bool) -> AddDecision {
        guard !hasProAccess else { return .allow }
        let limit = ProPurchaseManager.freeHighlightLimit
        if currentCount >= limit { return .blocked(limit: limit) }
        let remainingAfter = limit - currentCount - 1
        return currentCount + 1 >= warningThreshold && remainingAfter > 0
            ? .allowWithWarning(remaining: remainingAfter)
            : .allow
    }
}
