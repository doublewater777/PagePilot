//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

final class PDFViewController: VisualReaderViewController<PDFNavigatorViewController> {
    private let preferencesStore: AnyUserPreferencesStore<PDFPreferences>

    override var positionsArePages: Bool { true }

    init(
        publication: Publication,
        locator: Locator?,
        bookId: Book.Id,
        books: BookRepository,
        bookmarks: BookmarkRepository,
        highlights: HighlightRepository,
        initialPreferences: PDFPreferences,
        preferencesStore: AnyUserPreferencesStore<PDFPreferences>
    ) throws {
        self.preferencesStore = preferencesStore
        let navigator = try PDFNavigatorViewController(
            publication: publication,
            initialLocation: locator,
            config: PDFNavigatorViewController.Configuration(preferences: initialPreferences)
        )
        super.init(navigator: navigator, publication: publication, bookId: bookId, books: books, bookmarks: bookmarks, highlights: highlights)
        navigator.delegate = self
    }

    /// Returns when there is a page on the screen.
    func firstPageIsDrawn() async {
        while navigator.pdfView?.currentPage == nil {
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
        }
        try? await Task.sleep(for: .milliseconds(150))
    }

    override func presentUserPreferences() {
        presentReaderPreferencesSheet(
            store: preferencesStore,
            configurable: navigator,
            popoverHeight: 480,
            previewId: "pdfPreview",
            previewMaxHeight: 420,
            previewFraction: 0.52
        )
    }
}

extension PDFViewController: PDFNavigatorDelegate {
    func navigator(_ navigator: PDFNavigatorViewController, setupPDFView view: PDFDocumentView) {
        view.backgroundColor = AppColors.uiBackground
    }
}
