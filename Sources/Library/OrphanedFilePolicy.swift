//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Decides whether an on-disk file is an orphan safe to delete.
enum OrphanedFilePolicy {
    static let defaultGracePeriod: TimeInterval = 24 * 60 * 60

    static func referencedBookFileURLs(for books: [Book]) -> Set<URL> {
        Set(books.compactMap { ((try? $0.absoluteFileURL()) ?? nil)?.standardizedFileURL })
    }

    static func referencedCoverURLs(for books: [Book]) -> Set<URL> {
        Set(books.compactMap { $0.cover?.url.standardizedFileURL })
    }

    static func isOrphan(
        fileURL: URL,
        referencedURLs: Set<URL>,
        creationDate: Date?,
        now: Date,
        gracePeriod: TimeInterval = OrphanedFilePolicy.defaultGracePeriod
    ) -> Bool {
        guard !referencedURLs.contains(fileURL.standardizedFileURL) else { return false }
        if let creationDate, now.timeIntervalSince(creationDate) < gracePeriod { return false }
        return true
    }
}
