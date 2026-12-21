//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumShared
import UIKit

/// Handles the presentation of publications to be read by the user.
protocol ReaderModuleAPI {
    var delegate: ReaderModuleDelegate? { get }
    func presentPublication(publication: Publication, book: Book, in navigationController: UINavigationController)
    func presentPublicationAndAwait(publication: Publication, book: Book, in navigationController: UINavigationController) async throws
}

protocol ReaderModuleDelegate: ModuleDelegate {}

final class ReaderModule: ReaderModuleAPI {
    weak var delegate: ReaderModuleDelegate?
    private let books: BookRepository
    private let bookmarks: BookmarkRepository
    private let highlights: HighlightRepository
    private let readium: Readium
    var formatModules: [ReaderFormatModule] = []
    private let factory = ReaderFactory()

    init(
        delegate: ReaderModuleDelegate?,
        books: BookRepository,
        bookmarks: BookmarkRepository,
        highlights: HighlightRepository,
        readium: Readium
    ) {
        self.delegate = delegate
        self.books = books
        self.bookmarks = bookmarks
        self.highlights = highlights
        self.readium = readium
        formatModules = [
            AudiobookModule(delegate: self),
            EPUBModule(delegate: self),
            PDFModule(delegate: self),
        ]
    }

    func presentPublication(publication: Publication, book: Book, in navigationController: UINavigationController) {
        Task {
            do {
                try await presentPublicationAndAwait(publication: publication, book: book, in: navigationController)
            } catch let error as ReaderError {
                delegate?.presentError(error, from: navigationController)
            } catch {
                delegate?.presentError(UserError(error), from: navigationController)
            }
        }
    }

    func presentPublicationAndAwait(publication: Publication, book: Book, in navigationController: UINavigationController) async throws {
        guard let bookId = book.id else { throw LibraryError.bookNotFound }

        StartupProfiler.shared.record("ReaderModule: selecting format module")
        guard let module = formatModules.first(where: { $0.supports(publication) }) else {
            throw ReaderError.formatNotSupported
        }

        #if targetEnvironment(macCatalyst)
        let isDedicatedMacReaderScene = await MainActor.run {
            navigationController.view.window?.windowScene?.delegate is MacReaderSceneDelegate
        }
        if !isDedicatedMacReaderScene {
            await MainActor.run { MacReaderSceneDelegate.open(book, from: navigationController) }
            return
        }
        #endif

        StartupProfiler.shared.record("ReaderModule: making reader view controller")
        let initialLocator: Locator? = await MainActor.run {
            if let target = AppModule.shared?.pendingNavigationTarget, target.bookId == bookId {
                return target.locator
            }
            return book.locator
        }

        let readerViewController = try await module.makeReaderViewController(
            for: publication,
            locator: initialLocator,
            bookId: bookId,
            books: books,
            bookmarks: bookmarks,
            highlights: highlights,
            readium: readium
        )
        StartupProfiler.shared.record("ReaderModule: reader view controller ready")

        await MainActor.run {
            let backItem = UIBarButtonItem()
            backItem.title = ""
            readerViewController.navigationItem.backBarButtonItem = backItem
            readerViewController.hidesBottomBarWhenPushed = true
            #if targetEnvironment(macCatalyst)
            readerViewController.title = book.title
            navigationController.setViewControllers([readerViewController], animated: false)
            #else
            if let opening = BookOpening.current {
                opening.push(readerViewController, in: navigationController)
            } else {
                navigationController.pushViewController(readerViewController, animated: true)
            }
            #endif
        }
    }
}

extension ReaderModule: ReaderFormatModuleDelegate {
    func presentDRM(for publication: Publication, from viewController: UIViewController) {}

    func presentOutline(
        of publication: Publication,
        bookId: Book.Id,
        currentLocator: Locator?,
        from viewController: UIViewController
    ) -> AnyPublisher<Locator, Never> {
        let (outlineVC, locatorPublisher) = factory.make(
            publication: publication,
            bookId: bookId,
            bookmarks: bookmarks,
            highlights: highlights,
            currentLocator: currentLocator
        )
        let navigation = UINavigationController(rootViewController: outlineVC)
        navigation.modalPresentationStyle = viewController.traitCollection.horizontalSizeClass == .regular ? .formSheet : .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        navigation.configureReaderPanelKeyboard()
        viewController.present(navigation, animated: true)
        return locatorPublisher
    }

    func presentAlert(_ title: String, message: String, from viewController: UIViewController) {
        delegate?.presentAlert(title, message: message, from: viewController)
    }

    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController) {
        delegate?.presentError(error, from: viewController)
    }
}
