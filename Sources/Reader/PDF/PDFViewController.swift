//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import PDFKit
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit
import Vision

// MARK: - PDF Highlight Geometry & Codec

struct PDFHighlightRect: Equatable, Hashable {
    /// 1-based PDF page number.
    let page: Int
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    init(page: Int, rect: CGRect) {
        self.page = page
        x = (Double(rect.origin.x) * 100).rounded() / 100
        y = (Double(rect.origin.y) * 100).rounded() / 100
        width = (Double(rect.size.width) * 100).rounded() / 100
        height = (Double(rect.size.height) * 100).rounded() / 100
    }

    init(page: Int, x: Double, y: Double, width: Double, height: Double) {
        self.page = page
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

enum PDFHighlightGeometry {
    static let otherLocationsKey = "pdfHighlights"
    static let highlightTagPrefix = "pagepilot.pdf.highlight:"
    static let searchAnnotationTag = "pagepilot.pdf.search"
    static let ttsAnnotationTag = "pagepilot.pdf.tts"

    static func annotationTag(for highlightID: Highlight.Id) -> String {
        "\(highlightTagPrefix)\(highlightID.rawValue)"
    }

    static func highlightID(from annotationTag: String?) -> Highlight.Id? {
        guard let annotationTag, annotationTag.hasPrefix(highlightTagPrefix) else { return nil }
        return Highlight.Id(string: String(annotationTag.dropFirst(highlightTagPrefix.count)))
    }

    static func encode(_ rects: [PDFHighlightRect]) -> JSONValue {
        .array(rects.map { rect in
            .object([
                "p": .integer(rect.page),
                "x": .double(rect.x),
                "y": .double(rect.y),
                "w": .double(rect.width),
                "h": .double(rect.height),
            ])
        })
    }

    static func decode(from locator: Locator) -> [PDFHighlightRect] {
        guard case let .array(items)? = locator.locations.otherLocations[otherLocationsKey] else {
            return []
        }
        return items.compactMap { item in
            guard case let .object(dict) = item,
                  let page = intValue(dict["p"]),
                  page > 0,
                  let x = doubleValue(dict["x"]),
                  let y = doubleValue(dict["y"]),
                  let width = doubleValue(dict["w"]),
                  let height = doubleValue(dict["h"]),
                  width > 0.5, height > 0.5 else { return nil }
            return PDFHighlightRect(page: page, x: x, y: y, width: width, height: height)
        }
    }

    static func enrichedLocator(
        base: Locator,
        rects: [PDFHighlightRect],
        selectedText: String,
        pageCount: Int?
    ) -> Locator {
        let trimmedText = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstPage = rects.map(\.page).min()
        return base.copy(
            locations: { locations in
                if let firstPage, firstPage > 0 {
                    var fragments = locations.fragments.filter { !$0.hasPrefix("page=") }
                    fragments.insert("page=\(firstPage)", at: 0)
                    locations.fragments = fragments
                    locations.position = firstPage
                    if let pageCount, pageCount > 0 {
                        let progression = min(max(Double(firstPage - 1) / Double(pageCount), 0), 1)
                        locations.progression = progression
                        if locations.totalProgression == nil {
                            locations.totalProgression = progression
                        }
                    }
                }
                if !rects.isEmpty {
                    locations.otherLocations[otherLocationsKey] = encode(rects)
                }
            },
            text: { text in
                if !trimmedText.isEmpty {
                    text.highlight = trimmedText
                }
            }
        )
    }

    static func extractRects(from selection: PDFSelection, in document: PDFKit.PDFDocument) -> [PDFHighlightRect] {
        let lineSelections = selection.selectionsByLine()
        let sources = lineSelections.isEmpty ? [selection] : lineSelections
        var rects: [PDFHighlightRect] = []
        for item in sources {
            for page in item.pages {
                let pageIndex = document.index(for: page)
                guard pageIndex != NSNotFound else { continue }
                let bounds = item.bounds(for: page)
                guard bounds.width > 0.5, bounds.height > 0.5 else { continue }
                rects.append(PDFHighlightRect(page: pageIndex + 1, rect: bounds))
            }
        }
        return rects
    }

    static func resolvedPageNumber(for locator: Locator) -> Int? {
        if let position = locator.locations.position, position > 0 { return position }
        for fragment in locator.locations.fragments where fragment.hasPrefix("page=") {
            if let page = Int(fragment.dropFirst(5)), page > 0 { return page }
        }
        return nil
    }

    static func fallbackRects(for locator: Locator, in document: PDFKit.PDFDocument) -> [PDFHighlightRect] {
        guard let targetPageNumber = resolvedPageNumber(for: locator),
              targetPageNumber > 0, targetPageNumber <= document.pageCount,
              let targetPage = document.page(at: targetPageNumber - 1),
              let query = locator.text.highlight?.trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else {
            return []
        }

        if let pageText = targetPage.string as NSString? {
            let range = pageText.range(of: query, options: [.caseInsensitive, .diacriticInsensitive])
            if range.location != NSNotFound, let selection = targetPage.selection(for: range) {
                let rects = extractRects(from: selection, in: document)
                if !rects.isEmpty { return rects }
            }
        }

        let matches = document.findString(query, withOptions: [.caseInsensitive])
        for match in matches where match.pages.contains(targetPage) {
            let rects = extractRects(from: match, in: document).filter { $0.page == targetPageNumber }
            if !rects.isEmpty { return rects }
        }
        return []
    }

    private static func intValue(_ raw: JSONValue?) -> Int? {
        switch raw {
        case .integer(let value): return value
        case .double(let value): return Int(value)
        default: return nil
        }
    }

    private static func doubleValue(_ raw: JSONValue?) -> Double? {
        switch raw {
        case .double(let value): return value
        case .integer(let value): return Double(value)
        default: return nil
        }
    }
}

// MARK: - On-Device Vision OCR for Scanned PDF Regions

enum PDFRegionOCR {
    /// Renders a PDF page region into a high-DPI image and recognizes text locally via Apple Vision.
    static func recognizeText(in pageRect: CGRect, on page: PDFPage) async -> String? {
        guard let cgImage = renderRegion(pageRect, on: page, scale: 2.5) else { return nil }
        return await recognizeText(in: cgImage)
    }

    static func renderRegion(_ pageRect: CGRect, on page: PDFPage, scale: CGFloat = 2.5) -> CGImage? {
        let clamped = pageRect.intersection(page.bounds(for: .mediaBox)).integral
        guard clamped.width >= 4, clamped.height >= 4 else { return nil }
        let pixelSize = CGSize(
            width: min(max(clamped.width * scale, 16), 2400),
            height: min(max(clamped.height * scale, 16), 2400)
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
        let image = renderer.image { rendererContext in
            let ctx = rendererContext.cgContext
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: pixelSize))
            // Flip UIKit top-left origin into PDF bottom-left coordinate space and translate to the cropped box.
            ctx.translateBy(x: 0, y: pixelSize.height)
            ctx.scaleBy(x: pixelSize.width / clamped.width, y: -(pixelSize.height / clamped.height))
            ctx.translateBy(x: -clamped.origin.x, y: -clamped.origin.y)
            page.draw(with: .mediaBox, to: ctx)
        }
        return image.cgImage
    }

    static func recognizeText(in cgImage: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let lines = (request.results ?? [])
                        .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    let joined = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: joined.isEmpty ? nil : joined)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - PDF Eye-Care Theme Filter Config

struct PDFThemeOverlayStyle: Equatable {
    static let midnightInvertMask = UIColor(red: 235 / 255, green: 234 / 255, blue: 229 / 255, alpha: 1)

    let tintColor: UIColor?
    let compositingFilter: String?
    let canvasBackgroundColor: UIColor
    let chromeAppearance: ReaderThemeAppearance

    /// Computes the PDF annotation tint color so highlights stay true-to-hue even under
    /// Midnight's `differenceBlendMode` inversion layer (instead of turning yellow into blue/purple).
    static func annotationColor(for baseColor: UIColor, alpha: CGFloat = 0.38, preset: ReaderPaperPreset) -> UIColor {
        guard preset == .midnightInk else {
            return baseColor.withAlphaComponent(alpha)
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard baseColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return baseColor.withAlphaComponent(alpha)
        }
        // Under differenceBlendMode with invertMask M (~0.92), white paper (1.0) becomes dark charcoal (1 - M).
        // Multiplying white paper by (1 - r, 1 - g, 1 - b) at `alpha` pushes the post-difference output
        // directly toward the original hue `(r, g, b)` on the dark surface.
        let invR = max(0, min(1, 1 - r))
        let invG = max(0, min(1, 1 - g))
        let invB = max(0, min(1, 1 - b))
        return UIColor(red: invR, green: invG, blue: invB, alpha: min(alpha * 1.15, 0.52))
    }

    static func resolve(for preset: ReaderPaperPreset) -> PDFThemeOverlayStyle {
        switch preset {
        case .morningPaper:
            return PDFThemeOverlayStyle(
                tintColor: preset.uiBackgroundColor,
                compositingFilter: "multiplyBlendMode",
                canvasBackgroundColor: .white,
                chromeAppearance: ReaderThemeAppearance(
                    backgroundColor: preset.uiBackgroundColor,
                    primaryTextColor: preset.uiTextColor,
                    secondaryTextColor: preset.uiTextColor.withAlphaComponent(0.62),
                    isDarkSurface: false
                )
            )
        case .sepia:
            return PDFThemeOverlayStyle(
                tintColor: AppColors.readerSepiaBackground,
                compositingFilter: "multiplyBlendMode",
                canvasBackgroundColor: .white,
                chromeAppearance: ReaderThemeAppearance(
                    backgroundColor: AppColors.readerSepiaBackground,
                    primaryTextColor: AppColors.readerSepiaText,
                    secondaryTextColor: AppColors.readerSepiaText.withAlphaComponent(0.62),
                    isDarkSurface: false
                )
            )
        case .eink:
            let matte = UIColor(red: 236 / 255, green: 236 / 255, blue: 231 / 255, alpha: 1)
            return PDFThemeOverlayStyle(
                tintColor: matte,
                compositingFilter: "multiplyBlendMode",
                canvasBackgroundColor: .white,
                chromeAppearance: ReaderThemeAppearance(
                    backgroundColor: preset.uiBackgroundColor,
                    primaryTextColor: preset.uiTextColor,
                    secondaryTextColor: preset.uiTextColor.withAlphaComponent(0.60),
                    isDarkSurface: false
                )
            )
        case .midnightInk:
            // Soft difference blend turns pure white PDF paper & canvas gutter into #14141A charcoal and black ink into warm #EBEAE5.
            return PDFThemeOverlayStyle(
                tintColor: midnightInvertMask,
                compositingFilter: "differenceBlendMode",
                canvasBackgroundColor: .white,
                chromeAppearance: ReaderThemeAppearance(
                    backgroundColor: preset.uiBackgroundColor,
                    primaryTextColor: preset.uiTextColor,
                    secondaryTextColor: preset.uiTextColor.withAlphaComponent(0.58),
                    isDarkSurface: true
                )
            )
        }
    }
}

// MARK: - PDF Chrome Inset Stabilizer

/// Isolates the embedded `PDFNavigatorViewController` from fluctuating top safe-area insets
/// when `UINavigationController` shows or hides the reader navigation bar and status bar.
final class PDFSafeAreaLockedContainerView: UIView {
    var lockedSafeAreaInsets: UIEdgeInsets?

    override var safeAreaInsets: UIEdgeInsets {
        lockedSafeAreaInsets ?? super.safeAreaInsets
    }
}

/// Computes stable hardware-only safe-area insets for `PDFSafeAreaLockedContainerView` and
/// `PDFDocumentView.contentInset` so toggling the reader navigation bar never shifts the page.
struct PDFChromeInsetStabilizer: Equatable {
    private(set) var baselineSize: CGSize = .zero
    private(set) var baselineInsets: UIEdgeInsets = .zero
    private(set) var hasBaseline = false

    mutating func recordHiddenBaseline(size: CGSize, safeAreaInsets: UIEdgeInsets) {
        guard size.width > 0, size.height > 0 else { return }
        baselineSize = size
        baselineInsets = safeAreaInsets
        hasBaseline = true
    }

    func lockedSafeAreaInsets(
        navigationBarHidden: Bool,
        viewSize: CGSize,
        currentSafeAreaInsets: UIEdgeInsets,
        windowSafeAreaInsets: UIEdgeInsets,
        isPhone: Bool
    ) -> UIEdgeInsets {
        if navigationBarHidden {
            return currentSafeAreaInsets
        }
        return stableInsets(
            viewSize: viewSize,
            windowSafeAreaInsets: windowSafeAreaInsets,
            isPhone: isPhone
        )
    }

    func stableContentInset(
        viewSize: CGSize,
        windowSafeAreaInsets: UIEdgeInsets,
        isPhone: Bool
    ) -> UIEdgeInsets {
        guard isPhone else { return .zero }
        return stableInsets(
            viewSize: viewSize,
            windowSafeAreaInsets: windowSafeAreaInsets,
            isPhone: true
        )
    }

    private func stableInsets(
        viewSize: CGSize,
        windowSafeAreaInsets: UIEdgeInsets,
        isPhone: Bool
    ) -> UIEdgeInsets {
        if hasBaseline,
           abs(baselineSize.width - viewSize.width) < 1,
           abs(baselineSize.height - viewSize.height) < 1 {
            return baselineInsets
        }
        guard isPhone else {
            return UIEdgeInsets(top: 0, left: 0, bottom: windowSafeAreaInsets.bottom, right: 0)
        }
        let isLandscape = viewSize.width > viewSize.height
        return UIEdgeInsets(
            top: isLandscape ? 0 : windowSafeAreaInsets.top,
            left: windowSafeAreaInsets.left,
            bottom: windowSafeAreaInsets.bottom,
            right: windowSafeAreaInsets.right
        )
    }
}

// MARK: - PDFViewController

final class PDFViewController: VisualReaderViewController<PDFNavigatorViewController> {
    private let preferencesStore: AnyUserPreferencesStore<PDFPreferences>
    private let selectionMenuPresenter = ReaderTextSelectionMenuPresenter()
    private var regionSelection: (locator: Locator, text: String, sourceRect: CGRect)?
    private var regionTask: Task<Void, Never>?
    private var latestHighlights: [Highlight] = []
    private var activeSearchLocator: Locator?
    private var activeTTSLocator: Locator?
    private weak var observedPDFView: PDFDocumentView?
    private var highlightTapRecognizer: UITapGestureRecognizer?
    private var areaHighlightPanRecognizer: UIPanGestureRecognizer?
    private var areaHighlightPreviewView: UIView?
    private var areaHighlightBannerView: UIView?
    private var areaHighlightStartPoint: CGPoint?
    private var isAreaHighlightMode = false
    private var pdfThemeOverlayView: UIView?
    private var pdfObserverTokens: [NSObjectProtocol] = []
    private var currentPaperPreset: ReaderPaperPreset = PDFPaperThemeStore.current
    private var chromeInsetStabilizer = PDFChromeInsetStabilizer()
    private lazy var pdfSafeAreaContainer = PDFSafeAreaLockedContainerView()

    override var positionsArePages: Bool { true }
    override var supportsQuickThemeCycle: Bool { true }
    override var allowsPageTurnPanGesture: Bool {
        guard !isAreaHighlightMode else { return false }
        if let pdfView = navigator.pdfView,
           pdfView.scaleFactorForSizeToFit > 0,
           pdfView.scaleFactor > pdfView.scaleFactorForSizeToFit * 1.02 {
            return false
        }
        return true
    }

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
        var effectivePreferences = initialPreferences
        effectivePreferences.backgroundColor = ReadiumNavigator.Color(color: .white)
        let navigator = try PDFNavigatorViewController(
            publication: publication,
            initialLocation: locator,
            config: PDFNavigatorViewController.Configuration(
                preferences: effectivePreferences,
                editingActions: ReaderEditingActions.pdfConfiguration
            )
        )
        super.init(navigator: navigator, publication: publication, bookId: bookId, books: books, bookmarks: bookmarks, highlights: highlights)
        navigator.delegate = self
    }

    deinit {
        pdfObserverTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    override func navigatorContentInset(_ navigator: VisualNavigator) -> UIEdgeInsets? {
        #if targetEnvironment(macCatalyst)
        return .zero
        #else
        return chromeInsetStabilizer.stableContentInset(
            viewSize: view.bounds.size,
            windowSafeAreaInsets: view.window?.safeAreaInsets ?? .zero,
            isPhone: UIDevice.current.userInterfaceIdiom == .phone
        )
        #endif
    }

    private func wrapPDFViewInSafeAreaLock(_ pdfView: PDFDocumentView) {
        #if !targetEnvironment(macCatalyst)
        guard pdfView.superview !== pdfSafeAreaContainer,
              let hostView = pdfView.superview else { return }
        if pdfSafeAreaContainer.superview !== hostView {
            pdfSafeAreaContainer.removeFromSuperview()
            pdfSafeAreaContainer.frame = hostView.bounds
            pdfSafeAreaContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            pdfSafeAreaContainer.backgroundColor = .clear
            if let index = hostView.subviews.firstIndex(of: pdfView) {
                hostView.insertSubview(pdfSafeAreaContainer, at: index)
            } else {
                hostView.addSubview(pdfSafeAreaContainer)
            }
        }
        pdfView.removeFromSuperview()
        pdfView.translatesAutoresizingMaskIntoConstraints = true
        pdfView.frame = pdfSafeAreaContainer.bounds
        pdfView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pdfSafeAreaContainer.addSubview(pdfView)
        #endif
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyPDFPaperTheme(PDFPaperThemeStore.resolved(for: traitCollection.userInterfaceStyle))

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            if PDFPaperThemeStore.storedPreset == nil {
                self.applyPDFPaperTheme(PDFPaperThemeStore.resolved(for: self.traitCollection.userInterfaceStyle))
            }
        }

        NotificationCenter.default.publisher(for: PDFPaperThemeStore.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyPDFPaperTheme(PDFPaperThemeStore.resolved(for: self.traitCollection.userInterfaceStyle))
            }
            .store(in: &subscriptions)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        stabilizePDFChromeInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stabilizePDFChromeInsets()
    }

    override func updateNavigationBar(animated: Bool = true) {
        #if !targetEnvironment(macCatalyst)
        if !isNavigationBarHidden, navigationController?.isNavigationBarHidden ?? true {
            // Capture the exact hidden safe-area baseline right before the navigation bar & status bar appear.
            chromeInsetStabilizer.recordHiddenBaseline(size: view.bounds.size, safeAreaInsets: view.safeAreaInsets)
        }
        if let pdfView = navigator.pdfView {
            disableAutomaticContentInsetAdjustment(in: pdfView)
        }
        #endif
        super.updateNavigationBar(animated: animated)
        #if !targetEnvironment(macCatalyst)
        UIView.performWithoutAnimation {
            stabilizePDFChromeInsets()
            if let pdfView = navigator.pdfView {
                disableAutomaticContentInsetAdjustment(in: pdfView)
            }
            view.layoutIfNeeded()
        }
        #endif
    }

    private func stabilizePDFChromeInsets() {
        #if !targetEnvironment(macCatalyst)
        guard isViewLoaded else { return }
        let navBarCurrentlyHidden = navigationController?.isNavigationBarHidden ?? true
        if isNavigationBarHidden, navBarCurrentlyHidden {
            chromeInsetStabilizer.recordHiddenBaseline(size: view.bounds.size, safeAreaInsets: view.safeAreaInsets)
        }
        let targetLocked = chromeInsetStabilizer.lockedSafeAreaInsets(
            navigationBarHidden: isNavigationBarHidden && navBarCurrentlyHidden,
            viewSize: view.bounds.size,
            currentSafeAreaInsets: view.safeAreaInsets,
            windowSafeAreaInsets: view.window?.safeAreaInsets ?? .zero,
            isPhone: UIDevice.current.userInterfaceIdiom == .phone
        )
        if pdfSafeAreaContainer.lockedSafeAreaInsets != targetLocked {
            UIView.performWithoutAnimation {
                pdfSafeAreaContainer.lockedSafeAreaInsets = targetLocked
                pdfSafeAreaContainer.setNeedsLayout()
            }
        }
        #endif
    }

    private func disableAutomaticContentInsetAdjustment(in root: UIView) {
        if let scrollView = root as? UIScrollView,
           scrollView.contentInsetAdjustmentBehavior != .never {
            scrollView.contentInsetAdjustmentBehavior = .never
        }
        for subview in root.subviews {
            disableAutomaticContentInsetAdjustment(in: subview)
        }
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
            popoverHeight: 520,
            previewId: "pdfPreview",
            previewMaxHeight: 420,
            previewFraction: 0.52,
            shown: { [weak self] prefs in
                var adjusted = prefs
                adjusted.backgroundColor = ReadiumNavigator.Color(color: .white)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.applyPDFPaperTheme(self.currentPaperPreset)
                }
                return adjusted
            }
        )
    }

    override func applyPaperPreset(_ preset: ReaderPaperPreset) {
        PDFPaperThemeStore.selectAndSyncToEPUB(preset)
        applyPDFPaperTheme(preset)
    }

    override func cycleQuickReaderTheme() {
        applyPaperPreset(currentPaperPreset.next())
    }

    override func makeNavigationBarButtons() -> [UIBarButtonItem] {
        var buttons = super.makeNavigationBarButtons()
        let icon = isAreaHighlightMode ? "highlighter" : "highlighter"
        let button = makeBarButton(
            image: icon,
            titleKey: "pdf_area_highlight_toggle",
            action: #selector(toggleAreaHighlightMode)
        )
        if isAreaHighlightMode {
            button.tintColor = AppColors.uiAccentBlue
            if #available(iOS 17.0, *) { button.isSelected = true }
        }
        buttons.insert(button, at: 0)
        return buttons
    }

    override func applyHighlights(_ highlights: [Highlight]) {
        latestHighlights = highlights
        renderPDFHighlights()
    }

    override func applySearchResultHighlight(locator: Locator?) {
        activeSearchLocator = locator
        let color = PDFThemeOverlayStyle.annotationColor(for: HighlightColor.yellow.uiColor, alpha: 0.45, preset: currentPaperPreset)
        renderPDFTransientHighlight(locator: locator, tag: PDFHighlightGeometry.searchAnnotationTag, color: color)
    }

    override func applyTTSUtteranceHighlight(locator: Locator?) {
        activeTTSLocator = locator
        let color = PDFThemeOverlayStyle.annotationColor(for: AppColors.uiAccentBlue, alpha: 0.28, preset: currentPaperPreset)
        renderPDFTransientHighlight(locator: locator, tag: PDFHighlightGeometry.ttsAnnotationTag, color: color)
    }

    // MARK: - PDF Eye-Care Theme Rendering

    private func applyPDFPaperTheme(_ preset: ReaderPaperPreset) {
        currentPaperPreset = preset
        let style = PDFThemeOverlayStyle.resolve(for: preset)
        updateReaderThemeAppearance(style.chromeAppearance)
        updateActivePaperPreset(preset)
        updateQuickThemeIndicator(iconName: preset.iconName, label: preset.localizedTitle)

        navigator.view.backgroundColor = style.chromeAppearance.backgroundColor
        areaHighlightBannerView?.overrideUserInterfaceStyle = style.chromeAppearance.isDarkSurface ? .dark : .light
        if let pdfView = navigator.pdfView {
            pdfView.overrideUserInterfaceStyle = .light
            pdfView.backgroundColor = style.canvasBackgroundColor
            applyOverlay(style, to: pdfView)
            renderPDFHighlights()
            applySearchResultHighlight(locator: activeSearchLocator)
            applyTTSUtteranceHighlight(locator: activeTTSLocator)
        }
    }

    private func applyOverlay(_ style: PDFThemeOverlayStyle, to pdfView: PDFDocumentView) {
        guard let tintColor = style.tintColor, let filterName = style.compositingFilter else {
            pdfThemeOverlayView?.removeFromSuperview()
            pdfThemeOverlayView = nil
            return
        }
        let overlay: UIView
        if let existing = pdfThemeOverlayView, existing.superview === pdfView {
            overlay = existing
        } else {
            pdfThemeOverlayView?.removeFromSuperview()
            let view = UIView(frame: pdfView.bounds)
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.isUserInteractionEnabled = false
            pdfView.addSubview(view)
            pdfThemeOverlayView = view
            overlay = view
        }
        overlay.backgroundColor = tintColor
        overlay.layer.compositingFilter = filterName
        pdfView.bringSubviewToFront(overlay)
        if let preview = areaHighlightPreviewView, preview.superview === pdfView {
            pdfView.bringSubviewToFront(preview)
        }
    }

    // MARK: - Scanned PDF Area Highlighter + Vision OCR

    @objc private func toggleAreaHighlightMode() {
        regionTask?.cancel()
        regionSelection = nil
        isAreaHighlightMode.toggle()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        navigator.clearSelection()
        selectionMenuPresenter.dismiss()
        updateAreaHighlightInteractionState()
        navigationItem.rightBarButtonItems = makeNavigationBarButtons()

        let messageKey = isAreaHighlightMode ? "pdf_area_highlight_mode_on" : "pdf_area_highlight_mode_off"
        toast(NSLocalizedString(messageKey, comment: ""), on: view, duration: 2.0)
    }

    private func updateAreaHighlightInteractionState() {
        areaHighlightPanRecognizer?.isEnabled = isAreaHighlightMode
        if let pdfView = navigator.pdfView {
            setPDFScrollingEnabled(!isAreaHighlightMode, in: pdfView)
        }
        if !isAreaHighlightMode {
            areaHighlightPreviewView?.isHidden = true
            areaHighlightStartPoint = nil
        }
        updateAreaHighlightBanner()
    }

    private func updateAreaHighlightBanner() {
        guard isAreaHighlightMode else {
            areaHighlightBannerView?.removeFromSuperview()
            areaHighlightBannerView = nil
            return
        }
        if areaHighlightBannerView?.superview === view {
            view.bringSubviewToFront(areaHighlightBannerView!)
            return
        }

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        blur.overrideUserInterfaceStyle = currentPaperPreset.isDark ? .dark : .light
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 18
        blur.clipsToBounds = true
        blur.layer.borderWidth = 0.75
        blur.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor

        let icon = UIImageView(image: UIImage(systemName: "highlighter"))
        icon.tintColor = AppColors.uiAccentBlue
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = UILabel()
        titleLabel.text = NSLocalizedString("pdf_area_highlight_toggle", comment: "")
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .label

        let exitButton = UIButton(type: .system)
        exitButton.setTitle(NSLocalizedString("done_button", comment: ""), for: .normal)
        exitButton.titleLabel?.font = .systemFont(ofSize: 13.5, weight: .bold)
        exitButton.setTitleColor(AppColors.uiAccentBlue, for: .normal)
        exitButton.addTarget(self, action: #selector(toggleAreaHighlightMode), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [icon, titleLabel, exitButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        blur.contentView.addSubview(stack)
        view.addSubview(blur)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -8),
            blur.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            blur.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
        ])

        areaHighlightBannerView = blur
    }

    private func setPDFScrollingEnabled(_ enabled: Bool, in view: UIView) {
        if let scrollView = view as? UIScrollView {
            scrollView.isScrollEnabled = enabled
        }
        for child in view.subviews {
            setPDFScrollingEnabled(enabled, in: child)
        }
    }

    @objc private func handleAreaHighlightPan(_ gesture: UIPanGestureRecognizer) {
        guard isAreaHighlightMode, let pdfView = navigator.pdfView else { return }
        let location = gesture.location(in: pdfView)

        switch gesture.state {
        case .began:
            regionTask?.cancel()
            regionSelection = nil
            selectionMenuPresenter.dismiss()
            areaHighlightStartPoint = location
            let preview = ensureAreaHighlightPreview(in: pdfView)
            preview.frame = CGRect(origin: location, size: .zero)
            preview.isHidden = false
            pdfView.bringSubviewToFront(preview)

        case .changed:
            guard let start = areaHighlightStartPoint else { return }
            let rect = CGRect(
                x: min(start.x, location.x),
                y: min(start.y, location.y),
                width: abs(location.x - start.x),
                height: abs(location.y - start.y)
            )
            areaHighlightPreviewView?.frame = rect

        case .ended:
            guard let start = areaHighlightStartPoint else { return }
            let dragRect = CGRect(
                x: min(start.x, location.x),
                y: min(start.y, location.y),
                width: abs(location.x - start.x),
                height: abs(location.y - start.y)
            )
            areaHighlightStartPoint = nil
            areaHighlightPreviewView?.isHidden = true

            guard dragRect.width >= 10, dragRect.height >= 8 else { return }
            commitAreaHighlight(dragRectInPDFView: dragRect, in: pdfView)

        case .cancelled, .failed:
            areaHighlightStartPoint = nil
            areaHighlightPreviewView?.isHidden = true

        default:
            break
        }
    }

    private func ensureAreaHighlightPreview(in pdfView: PDFDocumentView) -> UIView {
        if let existing = areaHighlightPreviewView, existing.superview === pdfView {
            return existing
        }
        areaHighlightPreviewView?.removeFromSuperview()
        let preview = UIView()
        preview.isUserInteractionEnabled = false
        preview.backgroundColor = HighlightColor.yellow.uiColor.withAlphaComponent(0.32)
        preview.layer.borderColor = HighlightColor.yellow.uiColor.cgColor
        preview.layer.borderWidth = 1.5
        preview.layer.cornerRadius = 4
        preview.isHidden = true
        pdfView.addSubview(preview)
        areaHighlightPreviewView = preview
        return preview
    }

    private func commitAreaHighlight(dragRectInPDFView: CGRect, in pdfView: PDFDocumentView) {
        let center = CGPoint(x: dragRectInPDFView.midX, y: dragRectInPDFView.midY)
        guard let document = pdfView.document,
              let page = pdfView.page(for: center, nearest: true) else { return }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return }

        let pageNumber = pageIndex + 1
        let pageBounds = pdfView.convert(dragRectInPDFView, to: page).intersection(page.bounds(for: .mediaBox))
        guard pageBounds.width >= 4, pageBounds.height >= 4 else { return }

        let highlightRect = PDFHighlightRect(page: pageNumber, rect: pageBounds)
        let sourceRectInSelf = pdfView.convert(dragRectInPDFView, to: view)
        let baseLocator = navigator.currentLocation ?? Locator(
            href: publication.readingOrder.first?.url().removingFragment() ?? AnyURL(string: "document.pdf")!,
            mediaType: .pdf
        )

        // First try fast native PDF text inside the drawn rect; if empty (scanned PDF), run local Vision OCR.
        let nativeText = page.selection(for: pageBounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        regionTask = Task { @MainActor [weak self] in
            let resolvedText: String
            if !nativeText.isEmpty {
                resolvedText = nativeText
            } else if let ocrText = await PDFRegionOCR.recognizeText(in: pageBounds, on: page) {
                resolvedText = ocrText
            } else {
                resolvedText = String(format: NSLocalizedString("pdf_area_highlight_fallback_format", comment: ""), pageNumber)
            }

            let locator = PDFHighlightGeometry.enrichedLocator(
                base: baseLocator,
                rects: [highlightRect],
                selectedText: resolvedText,
                pageCount: document.pageCount
            )
            guard !Task.isCancelled, let self, self.isAreaHighlightMode,
                  self.navigator.pdfView === pdfView, pdfView.document === document,
                  pdfView.window != nil else { return }
            // Release the drag gesture so tapping a saved mark can edit it immediately.
            self.isAreaHighlightMode = false
            self.updateAreaHighlightInteractionState()
            self.navigationItem.rightBarButtonItems = self.makeNavigationBarButtons()
            self.regionSelection = (locator, resolvedText, sourceRectInSelf)
            self.selectionMenuPresenter.present(frame: dragRectInPDFView)
        }
    }

    // MARK: - PDF Annotation Rendering

    private func renderPDFHighlights() {
        guard let pdfView = navigator.pdfView, let document = pdfView.document else { return }
        removeManagedAnnotations(in: document, matching: { $0.hasPrefix(PDFHighlightGeometry.highlightTagPrefix) })

        for highlight in latestHighlights {
            guard let id = highlight.id else { continue }
            var rects = PDFHighlightGeometry.decode(from: highlight.locator)
            if rects.isEmpty {
                rects = PDFHighlightGeometry.fallbackRects(for: highlight.locator, in: document)
            }
            let tag = PDFHighlightGeometry.annotationTag(for: id)
            let tint = PDFThemeOverlayStyle.annotationColor(for: highlight.color.uiColor, alpha: 0.38, preset: currentPaperPreset)
            for rect in rects {
                guard rect.page > 0, rect.page <= document.pageCount,
                      let page = document.page(at: rect.page - 1) else { continue }
                let annotation = PDFAnnotation(bounds: rect.cgRect, forType: .highlight, withProperties: nil)
                annotation.color = tint
                annotation.userName = tag
                page.addAnnotation(annotation)
            }
        }
        pdfView.setNeedsDisplay()
    }

    private func renderPDFTransientHighlight(locator: Locator?, tag: String, color: UIColor) {
        guard let pdfView = navigator.pdfView, let document = pdfView.document else { return }
        removeManagedAnnotations(in: document, matching: { $0 == tag })

        if let locator {
            let rects = PDFHighlightGeometry.fallbackRects(for: locator, in: document)
            for rect in rects {
                guard rect.page > 0, rect.page <= document.pageCount,
                      let page = document.page(at: rect.page - 1) else { continue }
                let annotation = PDFAnnotation(bounds: rect.cgRect, forType: .highlight, withProperties: nil)
                annotation.color = color
                annotation.userName = tag
                page.addAnnotation(annotation)
            }
        }
        pdfView.setNeedsDisplay()
    }

    private func removeManagedAnnotations(in document: PDFKit.PDFDocument, matching predicate: (String) -> Bool) {
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                if let tag = annotation.userName, predicate(tag) {
                    page.removeAnnotation(annotation)
                }
            }
        }
    }

    // MARK: - Selection Capture & Actions

    private func captureCurrentSelection() -> (locator: Locator, text: String, sourceRect: CGRect)? {
        if let regionSelection { return regionSelection }
        guard let selection = navigator.currentSelection else { return nil }
        let rawText = selection.locator.text.sanitized().highlight ?? selection.locator.text.highlight ?? ""
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pdfView = navigator.pdfView
        let rects: [PDFHighlightRect]
        if let pdfSelection = pdfView?.currentSelection, let document = pdfView?.document {
            rects = PDFHighlightGeometry.extractRects(from: pdfSelection, in: document)
        } else {
            rects = []
        }

        let enriched = PDFHighlightGeometry.enrichedLocator(
            base: selection.locator,
            rects: rects,
            selectedText: trimmed,
            pageCount: pdfView?.document?.pageCount
        )
        let sourceRect: CGRect
        if let frame = selection.frame, let pdfView {
            sourceRect = pdfView.convert(frame, to: view)
        } else {
            sourceRect = selection.frame ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        return (enriched, trimmed, sourceRect)
    }

    func highlightSelection() {
        guard let captured = captureCurrentSelection() else { return }
        selectionMenuPresenter.dismiss()
        presentColorPicker(for: captured.locator, quotedText: captured.text, sourceRect: captured.sourceRect)
    }

    func addNoteToSelection() {
        guard let captured = captureCurrentSelection() else { return }
        selectionMenuPresenter.dismiss()
        let highlight = Highlight(bookId: bookId, locator: captured.locator, color: .yellow)
        saveHighlight(highlight) { [weak self] highlightID in
            self?.navigator.clearSelection()
            self?.presentHighlightNoteEditor(for: highlightID, quotedText: captured.text)
        }
    }

    func copySelection() async {
        guard let text = regionSelection?.text ?? navigator.currentSelection?.locator.text.highlight else { return }
        guard await publication.rights.copy(text: text) else {
            moduleDelegate?.presentError(UserError(NavigatorError.copyForbidden), from: self)
            return
        }
        UIPasteboard.general.string = text
        navigator.clearSelection()
    }

    func shareCurrentSelection() {
        guard let text = regionSelection?.text ?? navigator.currentSelection?.locator.text.highlight else { return }
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let presenter = activity.popoverPresentationController {
            presenter.sourceView = view
            presenter.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            presenter.permittedArrowDirections = []
        }
        present(activity, animated: true)
    }

    func presentQuotePostcardForSelection() {
        guard let captured = captureCurrentSelection() else { return }
        selectionMenuPresenter.dismiss()
        navigator.clearSelection()
        let authors = publication.metadata.authors.map(\.name).joined(separator: ", ")
        presentQuotePostcard(QuotePostcardPayload(
            quote: captured.text,
            bookTitle: publication.metadata.title ?? "PagePilot",
            author: authors.isEmpty ? nil : authors,
            chapterTitle: captured.locator.title ?? navigator.currentLocation?.title
        ))
    }

    func presentIntelligenceForSelection() {
        guard ReadingIntelligenceEngine.shared.isFeatureAvailable,
              let captured = captureCurrentSelection() else { return }
        selectionMenuPresenter.dismiss()
        navigator.clearSelection()
        presentReadingIntelligence(task: .explainSelection(
            text: captured.text,
            bookTitle: publication.metadata.title ?? "PagePilot",
            chapterTitle: captured.locator.title ?? navigator.currentLocation?.title
        ))
    }

    func performLookupAction() {
        guard let captured = captureCurrentSelection() else { return }
        selectionMenuPresenter.dismiss()
        let reference = UIReferenceLibraryViewController(term: captured.text)
        reference.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular ? .formSheet : .pageSheet
        present(reference, animated: true)
    }

    func performTranslateAction() {
        guard let captured = captureCurrentSelection() else { return }
        selectionMenuPresenter.dismiss()
        if regionSelection == nil, let pdfView = navigator.pdfView {
            for name in ["_translate:", "translate:"] {
                let selector = NSSelectorFromString(name)
                if pdfView.responds(to: selector) {
                    pdfView.perform(selector, with: nil)
                    return
                }
            }
        }
        if ReadingIntelligenceEngine.shared.isFeatureAvailable && !publication.isProtected {
            navigator.clearSelection()
            presentReadingIntelligence(task: .translateSelection(
                text: captured.text,
                targetLanguage: AppAppearancePreferences.language,
                bookTitle: publication.metadata.title ?? "PagePilot"
            ))
        }
    }

    // MARK: - Tap Existing Highlight

    private func hitTestHighlight(at pointInPDFView: CGPoint, in pdfView: PDFView) -> (Highlight, CGRect)? {
        guard let page = pdfView.page(for: pointInPDFView, nearest: false) else { return nil }
        let pointInPage = pdfView.convert(pointInPDFView, to: page)
        for annotation in page.annotations.reversed() {
            guard let id = PDFHighlightGeometry.highlightID(from: annotation.userName),
                  annotation.bounds.insetBy(dx: -4, dy: -4).contains(pointInPage),
                  let highlight = latestHighlights.first(where: { $0.id == id }) else {
                continue
            }
            let rectInPDFView = pdfView.convert(annotation.bounds, from: page)
            let rectInSelf = pdfView.convert(rectInPDFView, to: view)
            return (highlight, rectInSelf)
        }
        return nil
    }

    @objc private func handleHighlightTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended,
              let pdfView = navigator.pdfView,
              pdfView.currentSelection == nil else { return }
        let point = gesture.location(in: pdfView)
        guard let (highlight, sourceRect) = hitTestHighlight(at: point, in: pdfView) else { return }
        presentHighlightContextMenu(for: highlight, sourceRect: sourceRect)
    }

    private func attachPDFObservers(to pdfView: PDFDocumentView) {
        if let previous = observedPDFView {
            if let tap = highlightTapRecognizer { previous.removeGestureRecognizer(tap) }
            if let pan = areaHighlightPanRecognizer { previous.removeGestureRecognizer(pan) }
        }
        pdfObserverTokens.forEach { NotificationCenter.default.removeObserver($0) }
        pdfObserverTokens.removeAll()
        observedPDFView = pdfView

        selectionMenuPresenter.attach(to: pdfView, handler: self)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleHighlightTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.delegate = self
        pdfView.addGestureRecognizer(tap)
        highlightTapRecognizer = tap

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleAreaHighlightPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = isAreaHighlightMode
        pan.delegate = self
        pdfView.addGestureRecognizer(pan)
        areaHighlightPanRecognizer = pan

        applyPDFPaperTheme(currentPaperPreset)
        updateAreaHighlightInteractionState()
        wrapPDFViewInSafeAreaLock(pdfView)
        disableAutomaticContentInsetAdjustment(in: pdfView)
        stabilizePDFChromeInsets()

        let docToken = NotificationCenter.default.addObserver(
            forName: .PDFViewDocumentChanged,
            object: pdfView,
            queue: .main
        ) { [weak self, weak pdfView] _ in
            Task { @MainActor [weak self, weak pdfView] in
                guard let self else { return }
                if let pdfView { self.disableAutomaticContentInsetAdjustment(in: pdfView) }
                self.renderPDFHighlights()
                self.applySearchResultHighlight(locator: self.activeSearchLocator)
                self.applyTTSUtteranceHighlight(locator: self.activeTTSLocator)
            }
        }
        let pageToken = NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged,
            object: pdfView,
            queue: .main
        ) { [weak self, weak pdfView] _ in
            Task { @MainActor [weak self, weak pdfView] in
                if let pdfView { self?.disableAutomaticContentInsetAdjustment(in: pdfView) }
            }
        }
        let visiblePagesToken = NotificationCenter.default.addObserver(
            forName: .PDFViewVisiblePagesChanged,
            object: pdfView,
            queue: .main
        ) { [weak self, weak pdfView] _ in
            Task { @MainActor [weak self, weak pdfView] in
                if let pdfView { self?.disableAutomaticContentInsetAdjustment(in: pdfView) }
            }
        }
        let selToken = NotificationCenter.default.addObserver(
            forName: .PDFViewSelectionChanged,
            object: pdfView,
            queue: .main
        ) { [weak self, weak pdfView] _ in
            Task { @MainActor [weak self, weak pdfView] in
                if pdfView?.currentSelection == nil, self?.regionSelection == nil {
                    self?.selectionMenuPresenter.dismiss()
                }
            }
        }
        let displayModeToken = NotificationCenter.default.addObserver(
            forName: .PDFViewDisplayModeChanged,
            object: pdfView,
            queue: .main
        ) { [weak self, weak pdfView] _ in
            Task { @MainActor [weak self, weak pdfView] in
                guard let self else { return }
                if let pdfView { self.disableAutomaticContentInsetAdjustment(in: pdfView) }
                self.applyPDFPaperTheme(self.currentPaperPreset)
            }
        }
        pdfObserverTokens = [docToken, pageToken, visiblePagesToken, selToken, displayModeToken]

        if pdfView.document != nil {
            renderPDFHighlights()
            applySearchResultHighlight(locator: activeSearchLocator)
            applyTTSUtteranceHighlight(locator: activeTTSLocator)
        }
    }
}

extension PDFViewController: ReaderTextSelectionMenuHandler {
    var selectionPublication: Publication { publication }
}

extension PDFViewController: PDFNavigatorDelegate {
    func navigator(_ navigator: PDFNavigatorViewController, setupPDFView view: PDFDocumentView) {
        attachPDFObservers(to: view)
    }

    func navigator(_ navigator: SelectableNavigator, shouldShowMenuForSelection selection: Selection) -> Bool {
        guard !isAreaHighlightMode else { return false }
        let text = selection.locator.text.highlight?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            selectionMenuPresenter.dismiss()
            return false
        }
        regionTask?.cancel()
        regionSelection = nil
        selectionMenuPresenter.present(selection: selection)
        return false
    }
}

extension PDFViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === areaHighlightPanRecognizer {
            return isAreaHighlightMode
        }
        guard gestureRecognizer === highlightTapRecognizer,
              !isAreaHighlightMode,
              let pdfView = navigator.pdfView,
              pdfView.currentSelection == nil else {
            return false
        }
        let point = touch.location(in: pdfView)
        return hitTestHighlight(at: point, in: pdfView) != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}
