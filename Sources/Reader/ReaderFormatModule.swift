//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumNavigator
import ReadiumShared
import UIKit

/// Sub-module of ReaderModule that handles publications of a given format.
protocol ReaderFormatModule {
    var delegate: ReaderFormatModuleDelegate? { get }
    func supports(_ publication: Publication) -> Bool
    func makeReaderViewController(
        for publication: Publication,
        locator: Locator?,
        bookId: Book.Id,
        books: BookRepository,
        bookmarks: BookmarkRepository,
        highlights: HighlightRepository,
        readium: Readium
    ) async throws -> UIViewController
}

extension ReaderFormatModule {
    func makeCompositePreferencesStore<P: ConfigurablePreferences>(
        books: BookRepository,
        publicationFilter: @escaping (P) -> P,
        sharedFilter: @escaping (P) -> P
    ) -> AnyUserPreferencesStore<P> {
        CompositeUserPreferencesStore(
            publicationStore: DatabaseUserPreferencesStore(books: books),
            sharedStore: UserDefaultsUserPreferencesStore(),
            publicationFilter: publicationFilter,
            sharedFilter: sharedFilter
        ).eraseToAnyPreferencesStore()
    }
}

protocol ReaderFormatModuleDelegate: AnyObject {
    func presentOutline(of publication: Publication, bookId: Book.Id, currentLocator: Locator?, from viewController: UIViewController) -> AnyPublisher<Locator, Never>
    func presentDRM(for publication: Publication, from viewController: UIViewController)
    func presentAlert(_ title: String, message: String, from viewController: UIViewController)
    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController)
}
