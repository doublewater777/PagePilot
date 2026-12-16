//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumShared
import SwiftUI
import UIKit

protocol HomeModuleAPI {
    var delegate: HomeModuleDelegate? { get }
    var rootViewController: UINavigationController { get }

    /// Opens the page about the reader's own Pro over the desk.
    @MainActor
    func showProStatus(source: String)
}

protocol HomeModuleDelegate: ModuleDelegate {
    /// Called when user wants to continue reading or open a book.
    @MainActor
    func homeDidSelectContinueReading(bookId: Book.Id) async

    @MainActor
    func homeDidRequestSample() async

    /// Called when user starts a time-boxed reading session.
    @MainActor
    func homeDidSelectMicroReading(bookId: Book.Id, minutes: Int) async

    /// Called when user wants to go to library / import a book.
    func homeDidSelectGoToLibrary()

    /// Opens the system document picker to import local EPUB/PDF/TXT/Markdown books.
    func homeDidRequestImportLocalFiles()

    /// Presents the web article / long-text to EPUB importer sheet.
    func homeDidRequestWebArticleImport(initialURL: String?, autoStart: Bool)

    /// Presents the WebDAV / NAS cloud library browser sheet.
    func homeDidRequestWebDAV()

    /// Presents Wi-Fi transfer sheet.
    func homeDidRequestWiFiTransfer()

    /// Presents device-to-device transfer sheet.
    func homeDidRequestDeviceTransfer(books: [Book])

    /// Presents OPDS catalog browser sheet.
    func homeDidRequestOPDSFeeds()

    /// Presents publication metadata details sheet for a book.
    func homeDidRequestBookDetails(book: Book)

    /// Deletes books independently and returns only those that could not be removed.
    @MainActor
    func homeDidRequestDeleteBooks(_ books: [Book]) async -> [Book]

    /// Opens the Settings modal drawer.
    func homeDidRequestSettings()

    /// Switches to the Journal tab (reading rhythm & quote box).
    func homeDidRequestJournal()

    /// Switches to the Public Domain Library tab when available in the current region.
    func homeDidRequestPublicLibrary()

    /// Opens Apple Watch / iPad Watch connection settings sheet.
    func homeDidRequestWatchSettings()
}

private final class HomeNavigationController: UINavigationController {
    private var didBecomeActiveObserver: NSObjectProtocol?

    override func viewDidLoad() {
        super.viewDidLoad()

        didBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.enforceHiddenNavigationBar()
        }
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) { (self: Self, _) in
                self.enforceHiddenNavigationBar()
            }
        }
        #endif
        enforceHiddenNavigationBar()
    }

    deinit {
        if let didBecomeActiveObserver {
            NotificationCenter.default.removeObserver(didBecomeActiveObserver)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        enforceHiddenNavigationBar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        enforceHiddenNavigationBar()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        enforceHiddenNavigationBar()
    }

    private func enforceHiddenNavigationBar() {
        // Desk hides the horizontal bar so its editorial serif header leads cleanly,
        // while revealing the transparent bar whenever iPhone Duo provides a vertical
        // side bar so Import (+) and Settings move natively onto the side edge.
        guard topViewController === viewControllers.first else { return }
        let wantsVerticalBar: Bool = {
            #if compiler(>=6.4.1)
            if #available(iOS 27.1, *) {
                return traitCollection.verticalBarEdge != .unspecified
            }
            #endif
            return false
        }()
        let shouldHide = !wantsVerticalBar
        guard isNavigationBarHidden != shouldHide else { return }
        setNavigationBarHidden(shouldHide, animated: false)
    }
}

final class HomeModule: HomeModuleAPI {
    weak var delegate: HomeModuleDelegate?

    private let books: BookRepository

    init(delegate: HomeModuleDelegate?, books: BookRepository) {
        self.delegate = delegate
        self.books = books
    }

    private lazy var viewModel = HomeViewModel(books: books)

    func showProStatus(source: String) {
        rootViewController.popToRootViewController(animated: false)
        viewModel.proStatusSource = source
    }

    private(set) lazy var rootViewController: UINavigationController = {
        let homeView = HomeRootView(
            viewModel: viewModel,
            delegate: delegate
        )
        let hostingController = PaintedHostingController(page: homeView)
        hostingController.view.backgroundColor = AppColors.uiBackground
        let navigationController = HomeNavigationController(rootViewController: hostingController)
        navigationController.view.backgroundColor = hostingController.view.backgroundColor
        return navigationController
    }()
}
