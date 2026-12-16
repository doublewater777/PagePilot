//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumShared
import UIKit

/// The ReaderModule handles the presentation of publications to be read by the user.
/// It contains sub-modules implementing ReaderFormatModule to handle each format of publication (eg. CBZ, EPUB).
protocol ReaderModuleAPI {
    var delegate: ReaderModuleDelegate? { get }

    /// Presents the given publication to the user, inside the given navigation controller.
    /// - Parameter completion: Called once the publication is presented, or if an error occured.
    func presentPublication(publication: Publication, book: Book, in navigationController: UINavigationController)

    /// Presents the given publication and awaits completion, throwing on failure so
    /// callers such as App Intents can accurately report errors.
    func presentPublicationAndAwait(publication: Publication, book: Book, in navigationController: UINavigationController) async throws
}

protocol ReaderModuleDelegate: ModuleDelegate {}

final class ReaderModule: ReaderModuleAPI {
    weak var delegate: ReaderModuleDelegate?
    private let books: BookRepository
    private let bookmarks: BookmarkRepository
    private let highlights: HighlightRepository
    private let readium: Readium

    /// Sub-modules to handle different publication formats (eg. EPUB, CBZ)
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
                try await presentPublicationAndAwait(
                    publication: publication,
                    book: book,
                    in: navigationController
                )
            } catch let error as ReaderError {
                delegate?.presentError(error, from: navigationController)
            } catch {
                delegate?.presentError(UserError(error), from: navigationController)
            }
        }
    }

    func presentPublicationAndAwait(
        publication: Publication,
        book: Book,
        in navigationController: UINavigationController
    ) async throws {
        guard let bookId = book.id else {
            throw LibraryError.bookNotFound
        }

        StartupProfiler.shared.record("ReaderModule: selecting format module")
        guard let module = self.formatModules.first(where: { $0.supports(publication) }) else {
            await MicroReadingLaunchStore.clear()
            throw ReaderError.formatNotSupported
        }

        #if targetEnvironment(macCatalyst)
        let isDedicatedMacReaderScene = await MainActor.run {
            navigationController.view.window?.windowScene?.delegate is MacReaderSceneDelegate
        }
        if !isDedicatedMacReaderScene {
            await MainActor.run {
                MacReaderSceneDelegate.open(book, from: navigationController)
            }
            return
        }
        #endif

        @MainActor func present(_ viewController: UIViewController) {
            let backItem = UIBarButtonItem()
            backItem.title = ""
            viewController.navigationItem.backBarButtonItem = backItem
            viewController.hidesBottomBarWhenPushed = true
            #if targetEnvironment(macCatalyst)
            viewController.title = book.title
            navigationController.setViewControllers([viewController], animated: false)
            #else
            if let opening = BookOpening.current {
                opening.push(viewController, in: navigationController)
            } else {
                navigationController.pushViewController(viewController, animated: true)
            }
            #endif

            if let session = MicroReadingLaunchStore.consume(for: bookId) {
                MicroReadingSessionPresenter.attach(session, to: viewController)
            }
        }

        StartupProfiler.shared.record("ReaderModule: making reader view controller")
        do {
            let initialLocator: Locator? = await MainActor.run {
                if let target = AppModule.shared?.pendingNavigationTarget,
                   target.bookId == bookId {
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
            await present(readerViewController)
        } catch {
            await MicroReadingLaunchStore.clear()
            throw error
        }
    }
}

extension ReaderModule: ReaderFormatModuleDelegate {
    func presentDRM(for publication: Publication, from viewController: UIViewController) {
        #if LCP
            guard let drmViewController: LCPManagementTableViewController = factory.make(publication: publication, delegate: delegate) else {
                return
            }
            let backItem = UIBarButtonItem()
            backItem.title = ""
            drmViewController.navigationItem.backBarButtonItem = backItem
            viewController.navigationController?.pushViewController(drmViewController, animated: true)
        #endif
    }

    func presentOutline(
        of publication: Publication,
        bookId: Book.Id,
        currentLocator: Locator?,
        from viewController: UIViewController
    ) -> AnyPublisher<Locator, Never> {
        let outlineAdapter = factory.make(
            publication: publication,
            bookId: bookId,
            bookmarks: bookmarks,
            highlights: highlights,
            currentLocator: currentLocator
        )
        let outlineLocatorPublisher = outlineAdapter.1

        let navigation = UINavigationController(rootViewController: outlineAdapter.0)
        navigation.modalPresentationStyle = viewController.traitCollection.horizontalSizeClass == .regular ? .formSheet : .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        navigation.configureReaderPanelKeyboard()
        viewController.present(navigation, animated: true)

        return outlineLocatorPublisher
    }

    func presentAlert(_ title: String, message: String, from viewController: UIViewController) {
        delegate?.presentAlert(title, message: message, from: viewController)
    }

    func presentError<T: UserErrorConvertible>(_ error: T, from viewController: UIViewController) {
        delegate?.presentError(error, from: viewController)
    }
}
