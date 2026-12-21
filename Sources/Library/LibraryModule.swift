//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared
import UIKit

protocol LibraryModuleAPI {
    var service: LibraryService { get }

    @discardableResult
    func importPublication(from url: AbsoluteURL, sender: UIViewController?, progress: @escaping (Double) -> Void) async throws -> Book
    func openBook(_ book: Book, sender: UIViewController) async throws -> Publication?
}

final class LibraryModule: LibraryModuleAPI {
    private let lcp: LCPModuleAPI
    let service: LibraryService

    init(books: BookRepository, readium: Readium) {
        lcp = LCPModule(readium: readium)
        service = LibraryService(books: books, readium: readium, lcp: lcp)
    }

    func importPublication(from url: AbsoluteURL, sender: UIViewController?, progress: @escaping (Double) -> Void) async throws -> Book {
        try await service.importPublication(from: url, sender: sender, progress: progress)
    }

    func openBook(_ book: Book, sender: UIViewController) async throws -> Publication? {
        try await service.openBook(book, sender: sender)
    }
}

extension LibraryModuleAPI {
    @discardableResult
    func importPublication(from url: AbsoluteURL, sender: UIViewController? = nil, progress: @escaping (Double) -> Void = { _ in }) async throws -> Book {
        try await importPublication(from: url, sender: sender, progress: progress)
    }
}
