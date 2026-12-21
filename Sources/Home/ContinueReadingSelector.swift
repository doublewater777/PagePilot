//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Picks the book shown on the home "continue reading" card and wooden desk stand.
enum ContinueReadingSelector {
    static let finishedProgressThreshold: Double = 0.999

    static func select(from books: [Book], lastReadIds: [Int64]) -> Book? {
        guard !books.isEmpty else { return nil }

        let byId = Dictionary(
            books.compactMap { book in book.id.map { ($0.rawValue, book) } },
            uniquingKeysWith: { _, latest in latest }
        )
        if let match = lastReadIds.lazy.compactMap({ byId[$0] }).first {
            return match
        }

        let indexed = Array(books.enumerated())
        let real = indexed.filter { !OnboardingSamplePublication.isSampleBook($0.element) }
        let started = (real.isEmpty ? indexed : real).filter { $0.element.progression > 0 }
        let inProgress = started.filter { $0.element.progression < finishedProgressThreshold }
        return (inProgress.max(by: isEarlierFallbackCandidate) ?? started.max(by: isEarlierFallbackCandidate))?.element
    }

    static func selectFeaturedDeskBook(
        allBooks: [Book],
        lastReadBookId: Book.Id?,
        arrivals: [Book]
    ) -> Book? {
        let valid = allBooks.filter { $0.id != nil }
        guard !valid.isEmpty else { return nil }

        let active = lastReadBookId.flatMap { id in valid.first { $0.id == id } }
        if let active,
           !OnboardingSamplePublication.isSampleBook(active),
           active.progression > 0,
           active.progression < finishedProgressThreshold {
            return active
        }
        if let arrival = arrivals.last(where: { $0.id != nil && !OnboardingSamplePublication.isSampleBook($0) }) {
            return arrival
        }
        return active ?? valid.last(where: { !OnboardingSamplePublication.isSampleBook($0) }) ?? valid.last
    }

    private static func isEarlierFallbackCandidate(
        lhs: (offset: Int, element: Book),
        rhs: (offset: Int, element: Book)
    ) -> Bool {
        if lhs.element.updatedAt != rhs.element.updatedAt { return lhs.element.updatedAt < rhs.element.updatedAt }
        if lhs.element.created != rhs.element.created { return lhs.element.created < rhs.element.created }
        return lhs.offset < rhs.offset
    }
}
