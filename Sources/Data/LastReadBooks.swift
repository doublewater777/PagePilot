//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Tracks recently opened books in MRU order for bookshelf sorting and Continue Reading.
enum LastReadBooks {
    static let userDefaultsKey = "lastReadBookIds"
    static let didChange = Notification.Name("LastReadBookIdsDidChange")

    static var orderedIds: [Int64] {
        UserDefaults.standard.array(forKey: userDefaultsKey) as? [Int64] ?? []
    }

    static func record(id: Int64) {
        var list = orderedIds
        guard list.first != id else { return }
        list.removeAll { $0 == id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(list, forKey: userDefaultsKey)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
