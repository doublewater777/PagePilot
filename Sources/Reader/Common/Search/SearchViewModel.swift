//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared

@MainActor
final class SearchViewModel: ObservableObject {
    enum State {
        case empty, starting, idle(SearchIterator), loadingNext(SearchIterator, Task<Void, Never>), end, failure(SearchError)
    }

    @Published private(set) var state: State = .empty
    @Published private(set) var results: [Locator] = []
    @Published private(set) var query: String = ""
    @Published var selectedLocator: Locator?
    var selectedIndex: Int?
    private var publication: Publication

    var searchJob: Task<Void, Never>? { didSet { oldValue?.cancel() } }

    init(publication: Publication) { self.publication = publication }

    func selectSearchResultCell(locator: Locator?, index: Int) {
        selectedIndex = index
        selectedLocator = locator
    }

    func search(with query: String) {
        self.query = query
        cancelSearch()
        state = .starting
        searchJob = Task {
            switch await publication.search(query: query) {
            case let .success(iterator):
                state = .idle(iterator)
                loadNextPage()
            case let .failure(error):
                state = .failure(error)
            }
        }
    }

    func loadNextPage() {
        guard case let .idle(iterator) = state else { return }
        state = .loadingNext(iterator, Task {
            switch await iterator.next() {
            case let .success(collection):
                if let collection {
                    results.append(contentsOf: collection.locators)
                    state = .idle(iterator)
                } else {
                    state = .end
                }
            case let .failure(error):
                state = .failure(error)
            }
        })
    }

    func cancelSearch() {
        if case let .loadingNext(_, task) = state { task.cancel() }
        results.removeAll()
        state = .empty
    }
}
