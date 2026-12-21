//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import SwiftUI

final class HighlightsViewModel: ObservableObject {
    @Published var highlights = [Highlight]()

    private let bookId: Book.Id
    private let repository: HighlightRepository
    private let loader = OutlineListLoader<Highlight>()

    init(bookId: Book.Id, repository: HighlightRepository) {
        self.bookId = bookId
        self.repository = repository
    }

    func load() { loader.load(from: repository.all(for: bookId)) { [weak self] in self?.highlights = $0 } }
    func loadIfNeeded() { loader.loadIfNeeded(from: repository.all(for: bookId)) { [weak self] in self?.highlights = $0 } }

    func delete(_ highlight: Highlight) {
        guard let id = highlight.id else { return }
        Task { try? await repository.remove(id) }
    }
}

final class BookmarksViewModel: ObservableObject {
    @Published var bookmarks = [Bookmark]()

    private let bookId: Book.Id
    private let repository: BookmarkRepository
    private let loader = OutlineListLoader<Bookmark>()

    init(bookId: Book.Id, repository: BookmarkRepository) {
        self.bookId = bookId
        self.repository = repository
    }

    func load() { loader.load(from: repository.all(for: bookId)) { [weak self] in self?.bookmarks = $0 } }
    func loadIfNeeded() { loader.loadIfNeeded(from: repository.all(for: bookId)) { [weak self] in self?.bookmarks = $0 } }

    func delete(_ bookmark: Bookmark) {
        guard let id = bookmark.id else { return }
        Task { try? await repository.remove(id) }
    }
}

private final class OutlineListLoader<Item> {
    private enum State { case ready, loading(Combine.Cancellable), loaded, error(Error) }
    private var state = State.ready

    func load(from publisher: AnyPublisher<[Item], Error>, assign: @escaping ([Item]) -> Void) {
        assert(Thread.isMainThread)
        state = .loading(publisher.sink(
            receiveCompletion: { if case let .failure(error) = $0 { self.state = .error(error) } },
            receiveValue: { value in
                self.state = .loaded
                assign(value)
            }
        ))
    }

    func loadIfNeeded(from publisher: AnyPublisher<[Item], Error>, assign: @escaping ([Item]) -> Void) {
        assert(Thread.isMainThread)
        guard case .ready = state else { return }
        load(from: publisher, assign: assign)
    }
}
