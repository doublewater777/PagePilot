//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Picks the book shown on the home "continue reading" card and wooden desk stand.
enum ContinueReadingSelector {
    /// Prefer most-recently-opened order (`lastReadIds`); fall back to books
    /// that already have progress. Finished books are eligible (reread).
    ///
    /// When `lastReadIds` has no match (e.g. after reinstall or on a 2nd iCloud-synced
    /// device), prefers real user books over the built-in onboarding sample book and
    /// ranks candidates by latest `updatedAt` (tie-breaking by `created`, then position).
    static func select(from books: [Book], lastReadIds: [Int64]) -> Book? {
        guard !books.isEmpty else { return nil }

        var byId: [Int64: Book] = [:]
        byId.reserveCapacity(books.count)
        for book in books {
            if let id = book.id {
                byId[id.rawValue] = book
            }
        }

        for rawId in lastReadIds {
            if let book = byId[rawId] {
                return book
            }
        }

        // Fallback when MRU list is empty or stale (e.g. after reinstall or 2nd-device iCloud sync).
        let indexed = Array(books.enumerated())
        let realCandidates = indexed.filter { !OnboardingSamplePublication.isSampleBook($0.element) }
        let pool = realCandidates.isEmpty ? indexed : realCandidates

        let started = pool.filter { $0.element.progression > 0 }
        let inProgress = started.filter { $0.element.progression < finishedProgressThreshold }
        if let bestInProgress = inProgress.max(by: isEarlierFallbackCandidate) {
            return bestInProgress.element
        }
        return started.max(by: isEarlierFallbackCandidate)?.element
    }

    /// Selects the book standing on the wooden desk stand (`HomeView.featured`).
    ///
    /// - An actively-read (in-progress) real user book stays on the stand even when new books
    ///   arrive via import or iCloud Sync.
    /// - When the stand holds the sample book, an unread/finished book, or nothing, a newly
    ///   arrived real user book takes the stand immediately.
    /// - When no book has been started/opened yet, prefers real user books over the sample book.
    static func selectFeaturedDeskBook(
        allBooks: [Book],
        lastReadBookId: Book.Id?,
        arrivals: [Book]
    ) -> Book? {
        let validBooks = allBooks.filter { $0.id != nil }
        guard !validBooks.isEmpty else { return nil }

        let active = lastReadBookId.flatMap { id in
            validBooks.first { $0.id == id }
        }

        if let active,
           !OnboardingSamplePublication.isSampleBook(active),
           active.progression > 0,
           active.progression < finishedProgressThreshold {
            return active
        }

        if let arrival = arrivals.last(where: { $0.id != nil && !OnboardingSamplePublication.isSampleBook($0) }) {
            return arrival
        }

        if let active {
            return active
        }

        return validBooks.last(where: { !OnboardingSamplePublication.isSampleBook($0) })
            ?? validBooks.last
    }

    private static func isEarlierFallbackCandidate(
        lhs: (offset: Int, element: Book),
        rhs: (offset: Int, element: Book)
    ) -> Bool {
        if lhs.element.updatedAt != rhs.element.updatedAt {
            return lhs.element.updatedAt < rhs.element.updatedAt
        }
        if lhs.element.created != rhs.element.created {
            return lhs.element.created < rhs.element.created
        }
        return lhs.offset < rhs.offset
    }

    /// Progress at or above this is treated as finished for home UI.
    static let finishedProgressThreshold: Double = 0.999
}
