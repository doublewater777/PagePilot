//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumNavigator
import ReadiumShared
import SwiftSoup
import SwiftUI
import UIKit
import WebKit

public extension FontFamily {
    /// Bundled variable editorial serif.
    static let literata: FontFamily = "Literata"
    /// Apple system Chinese & editorial serif/sans families.
    static let songti: FontFamily = "Songti SC"
    static let pingFang: FontFamily = "PingFang SC"
    static let kaiti: FontFamily = "Kaiti SC"
    static let yuanti: FontFamily = "Yuanti SC"
    static let baskerville: FontFamily = "Baskerville"
}

class EPUBViewController: VisualReaderViewController<EPUBNavigatorViewController> {
    private let preferencesStore: AnyUserPreferencesStore<EPUBPreferences>
    private var latestPreferences: EPUBPreferences
    private var shownPreferences: EPUBPreferences
    private var requestedFonts: Set<FontFamily> = []
    private let selectionMenuPresenter = ReaderTextSelectionMenuPresenter()
    private var colorPickerPopover: UIHostingController<HighlightContextMenu>?

    override var supportsQuickThemeCycle: Bool { true }

    init(
        publication: Publication,
        locator: Locator?,
        bookId: Book.Id,
        books: BookRepository,
        bookmarks: BookmarkRepository,
        highlights: HighlightRepository,
        initialPreferences: EPUBPreferences,
        preferencesStore: AnyUserPreferencesStore<EPUBPreferences>
    ) throws {
        shownPreferences = Self.shown(initialPreferences, style: UITraitCollection.current.userInterfaceStyle)
        let resources = FileURL(url: Bundle.main.resourceURL!)!

        func fontDecl(_ family: FontFamily, alternates: [FontFamily] = [], faces: [CSSFontFace] = []) -> AnyHTMLFontFamilyDeclaration {
            CSSFontFamilyDeclaration(fontFamily: family, alternates: alternates, fontFaces: faces).eraseToAnyHTMLFontFamilyDeclaration()
        }

        let navigator = try EPUBNavigatorViewController(
            publication: publication,
            initialLocation: locator,
            config: EPUBNavigatorViewController.Configuration(
                preferences: shownPreferences,
                editingActions: ReaderEditingActions.epubConfiguration,
                decorationTemplates: HTMLDecorationTemplate.defaultTemplates(),
                fontFamilyDeclarations: [
                    fontDecl(.literata, faces: [
                        CSSFontFace(file: resources.appendingPath("Fonts/Literata-VariableFont_opsz,wght.ttf", isDirectory: false), style: .normal, weight: .variable(200 ... 900)),
                        CSSFontFace(file: resources.appendingPath("Fonts/Literata-Italic-VariableFont_opsz,wght.ttf", isDirectory: false), style: .italic, weight: .variable(200 ... 900)),
                    ]),
                    fontDecl(.songti, alternates: [FontFamily("STSong"), .serif], faces: BookFonts.pageFaces(.songti)),
                    fontDecl(.pingFang, alternates: [.sansSerif]),
                    fontDecl(.kaiti, alternates: [FontFamily("STKaiti"), .serif], faces: BookFonts.pageFaces(.kaiti)),
                    fontDecl(.yuanti, alternates: [.sansSerif], faces: BookFonts.pageFaces(.yuanti)),
                    fontDecl(.georgia, alternates: [.songti, .serif]),
                    fontDecl(.palatino, alternates: [.songti, .serif]),
                    fontDecl(.baskerville, alternates: [.songti, .serif]),
                ]
            )
        )

        self.preferencesStore = preferencesStore
        self.latestPreferences = initialPreferences
        super.init(navigator: navigator, publication: publication, bookId: bookId, books: books, bookmarks: bookmarks, highlights: highlights)
        navigator.delegate = self
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        selectionMenuPresenter.attach(to: navigator.view, handler: self)
        applyPreferencesToChrome()
        requestMissingFontIfNeeded(for: latestPreferences)

        preferencesStore.preferencesPublisher(for: bookId)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.show($0) }
            .store(in: &subscriptions)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.show(self.latestPreferences)
        }
    }

    private func show(_ preferences: EPUBPreferences) {
        latestPreferences = preferences
        requestMissingFontIfNeeded(for: preferences)
        let shown = Self.shown(preferences, style: traitCollection.userInterfaceStyle)
        if shown != shownPreferences {
            shownPreferences = shown
            navigator.submitPreferences(shown)
        }
        applyPreferencesToChrome()
    }

    private func requestMissingFontIfNeeded(for preferences: EPUBPreferences) {
        guard let family = preferences.fontFamily,
              BookFonts.shared.needsDownload(family),
              requestedFonts.insert(family).inserted else { return }
        Task { @MainActor [weak self] in
            try? await BookFonts.shared.fetch(family)
            guard let self else { return }
            self.show(self.latestPreferences)
        }
    }

    private static func shown(_ preferences: EPUBPreferences, style: UIUserInterfaceStyle) -> EPUBPreferences {
        var preferences = preferences.withPaper(for: style)
        if BookFonts.shared.needsDownload(preferences.fontFamily) { preferences.fontFamily = nil }
        return preferences
    }

    /// Returns when the text of the first page is on the screen.
    func firstPageIsDrawn() async {
        while case .failure = await navigator.evaluateJavaScript("0") {
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
        }
    }

    private func applyPreferencesToChrome() {
        let style = traitCollection.userInterfaceStyle
        let appearance = ReaderThemeAppearance.resolve(preferences: shownPreferences, systemStyle: style)
        updateReaderThemeAppearance(appearance)
        let activePreset = ReaderPaperPreset.matching(preferences: shownPreferences, systemStyle: style)
        updateActivePaperPreset(activePreset)
        let indicatorPreset = activePreset ?? (appearance.isDarkSurface ? .midnightInk : .morningPaper)
        updateQuickThemeIndicator(iconName: indicatorPreset.iconName, label: indicatorPreset.localizedTitle)
    }

    override func applyPaperPreset(_ preset: ReaderPaperPreset) {
        Task {
            do {
                var prefs = try await preferencesStore.preferences(for: bookId)
                preset.apply(to: &prefs)
                try await preferencesStore.savePreferences(prefs, of: bookId)
                await MainActor.run { self.show(prefs) }
            } catch {
                moduleDelegate?.presentError(UserError(error), from: self)
            }
        }
    }

    override func cycleQuickReaderTheme() {
        let current = ReaderPaperPreset.matching(preferences: shownPreferences, systemStyle: traitCollection.userInterfaceStyle) ?? .morningPaper
        applyPaperPreset(current.next())
    }

    override func presentUserPreferences() {
        presentReaderPreferencesSheet(
            store: preferencesStore,
            configurable: navigator,
            popoverHeight: 540,
            previewId: "readerLivePreview",
            previewMaxHeight: 460,
            previewFraction: 0.56,
            prefersScrollingExpands: true,
            shown: { [weak self] in Self.shown($0, style: self?.traitCollection.userInterfaceStyle ?? .unspecified) }
        )
    }

    func highlightSelection() {
        guard let selection = navigator.currentSelection else { return }
        colorPickerPopover?.dismiss(animated: false)

        let menuView = HighlightContextMenu(colors: [.yellow, .green, .blue, .red], showsNoteButton: true, showsCopyButton: false, showsDeleteButton: false)
        menuView.selectedColorPublisher.sink { [weak self] color in
            guard let self else { return }
            self.saveHighlight(Highlight(bookId: self.bookId, locator: selection.locator, color: color))
            self.navigator.clearSelection()
            self.colorPickerPopover?.dismiss(animated: true)
            self.colorPickerPopover = nil
        }.store(in: &subscriptions)

        menuView.selectedNotePublisher.sink { [weak self] _ in
            guard let self else { return }
            self.colorPickerPopover?.dismiss(animated: true) { self.addNoteToSelection() }
            self.colorPickerPopover = nil
        }.store(in: &subscriptions)

        colorPickerPopover = presentHighlightPopover(menuView, sourceRect: selection.frame ?? .zero)
    }

    func addNoteToSelection() {
        guard let selection = navigator.currentSelection else { return }
        let quotedText = selection.locator.text.sanitized().highlight ?? ""
        let highlight = Highlight(bookId: bookId, locator: selection.locator, color: .yellow)
        saveHighlight(highlight) { [weak self] highlightID in
            self?.navigator.clearSelection()
            self?.presentHighlightNoteEditor(for: highlightID, quotedText: quotedText)
        }
    }

    func copySelection() async {
        guard let text = navigator.currentSelection?.locator.text.highlight else { return }
        guard await publication.rights.copy(text: text) else {
            moduleDelegate?.presentError(UserError(NavigatorError.copyForbidden), from: self)
            return
        }
        UIPasteboard.general.string = text
        navigator.clearSelection()
    }

    func shareCurrentSelection() {
        guard let text = navigator.currentSelection?.locator.text.highlight else { return }
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let presenter = activity.popoverPresentationController {
            presenter.sourceView = view
            presenter.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            presenter.permittedArrowDirections = []
        }
        present(activity, animated: true)
    }

    private func selectedQuote(from selection: Selection) -> (raw: String, trimmed: String)? {
        let raw = selection.locator.text.sanitized().highlight ?? selection.locator.text.highlight ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : (raw, trimmed)
    }

    func presentQuotePostcardForSelection() {
        guard let selection = navigator.currentSelection, let quote = selectedQuote(from: selection) else { return }
        navigator.clearSelection()
        let authors = publication.metadata.authors.map(\.name).joined(separator: ", ")
        presentQuotePostcard(QuotePostcardPayload(
            quote: quote.raw,
            bookTitle: publication.metadata.title ?? "PagePilot",
            author: authors.isEmpty ? nil : authors,
            chapterTitle: selection.locator.title ?? navigator.currentLocation?.title
        ))
    }

    func presentIntelligenceForSelection() {
        guard ReadingIntelligenceEngine.shared.isFeatureAvailable,
              let selection = navigator.currentSelection,
              let quote = selectedQuote(from: selection) else { return }
        navigator.clearSelection()
        presentReadingIntelligence(task: .explainSelection(
            text: quote.trimmed,
            bookTitle: publication.metadata.title ?? "PagePilot",
            chapterTitle: selection.locator.title ?? navigator.currentLocation?.title
        ))
    }

    func performWebViewAction(_ selectors: [String]) {
        guard let webView = findWebView(in: navigator.view) else { return }
        for name in selectors {
            let selector = NSSelectorFromString(name)
            if webView.responds(to: selector) {
                webView.perform(selector)
                return
            }
        }
    }

    private func findWebView(in view: UIView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap(findWebView).first
    }

    // MARK: - Footnotes

    private func presentFootnote(content: String, referrer: String?) -> Bool {
        let cleanedTitle = referrer.flatMap { try? clean($0, .none()) }
        let title = suitableTitle(cleanedTitle) ? cleanedTitle : nil
        let appearance = ReaderThemeAppearance.resolve(preferences: shownPreferences, systemStyle: traitCollection.userInterfaceStyle)
        let body = (try? clean(content, .none())) ?? ""
        let page = """
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1.0"><style>
        body { margin: 0; padding: 20px 22px 32px; background-color: \(appearance.cssHexBackground); color: \(appearance.cssHexText); font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", Georgia, serif; font-size: 16px; line-height: 1.68; -webkit-text-size-adjust: 100%; }
        p { margin: 0 0 12px; }
        </style></head><body>\(body)</body></html>
        """

        let wk = WKWebView()
        wk.isOpaque = false
        wk.backgroundColor = appearance.backgroundColor
        wk.scrollView.backgroundColor = appearance.backgroundColor
        wk.loadHTMLString(page, baseURL: nil)

        let vc = UIViewController()
        vc.view = wk
        vc.navigationItem.title = title
        let closeItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
            primaryAction: UIAction { _ in vc.dismiss(animated: true) }
        )
        let closeTitle = NSLocalizedString("close_button", comment: "")
        closeItem.title = closeTitle
        closeItem.accessibilityLabel = closeTitle
        vc.navigationItem.rightBarButtonItem = closeItem

        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular ? .formSheet : .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
        return false
    }

    private lazy var noterefTitleRegex = try! NSRegularExpression(pattern: "[\\p{Ll}\\p{Lu}\\p{Lt}\\p{Lo}]{2}")

    private func suitableTitle(_ title: String?) -> Bool {
        guard let title else { return false }
        return noterefTitleRegex.firstMatch(in: title, range: NSRange(location: 0, length: title.utf16.count)) != nil
    }
}

extension EPUBViewController: ReaderTextSelectionMenuHandler {
    var selectionPublication: Publication { publication }

    func performLookupAction() {
        performWebViewAction(["lookup", "_lookup:", "define:", "_define:"])
    }

    func performTranslateAction() {
        performWebViewAction(["translate:", "_translate:"])
    }
}

extension EPUBViewController: EPUBNavigatorDelegate {
    func navigator(_ navigator: Navigator, shouldNavigateToNoteAt link: ReadiumShared.Link, content: String, referrer: String?) -> Bool {
        presentFootnote(content: content, referrer: referrer)
    }

    func navigator(_ navigator: SelectableNavigator, shouldShowMenuForSelection selection: Selection) -> Bool {
        selectionMenuPresenter.present(selection: selection)
        return false
    }
}

extension EPUBViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}
