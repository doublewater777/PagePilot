import PDFKit
import ReadiumNavigator
import ReadiumShared
import UIKit
import XCTest
@testable import PagePilot

final class ReaderEditingActionsTests: XCTestCase {
    func testEPUBConfigurationUsesNativeActionsOnly() {
        let actions = ReaderEditingActions.epubConfiguration

        XCTAssertEqual(actions.count, 4)
        XCTAssertEqual(actions, [.copy, .share, .lookup, .translate])
    }

    func testPDFConfigurationUsesNativeActionsOnly() {
        let actions = ReaderEditingActions.pdfConfiguration

        XCTAssertEqual(actions.count, 4)
        XCTAssertEqual(actions, [.copy, .share, .lookup, .translate])
    }

    func testPDFHighlightGeometryRoundTripsThroughLocatorJSON() throws {
        let base = Locator(
            href: AnyURL(string: "book.pdf")!,
            mediaType: .pdf,
            locations: .init(fragments: ["page=1"], position: 1)
        )
        let rects = [
            PDFHighlightRect(page: 3, rect: CGRect(x: 42.126, y: 510.784, width: 220.5, height: 18.25)),
            PDFHighlightRect(page: 3, rect: CGRect(x: 42.0, y: 490.0, width: 140.0, height: 18.0)),
        ]

        let enriched = PDFHighlightGeometry.enrichedLocator(
            base: base,
            rects: rects,
            selectedText: "  Hello PDF highlight  ",
            pageCount: 10
        )

        let data = try JSONEncoder().encode(enriched)
        let decoded = try JSONDecoder().decode(Locator.self, from: data)

        XCTAssertEqual(decoded.text.highlight, "Hello PDF highlight")
        XCTAssertEqual(decoded.locations.position, 3)
        XCTAssertEqual(decoded.locations.fragments, ["page=3"])
        XCTAssertEqual(decoded.locations.totalProgression ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(PDFHighlightGeometry.resolvedPageNumber(for: decoded), 3)

        let decodedRects = PDFHighlightGeometry.decode(from: decoded)
        XCTAssertEqual(decodedRects.count, 2)
        XCTAssertEqual(decodedRects[0], PDFHighlightRect(page: 3, x: 42.13, y: 510.78, width: 220.5, height: 18.25))
        XCTAssertEqual(decodedRects[1], PDFHighlightRect(page: 3, x: 42.0, y: 490.0, width: 140.0, height: 18.0))
    }

    func testPDFHighlightAnnotationTagRoundTrip() {
        let id = Highlight.Id(rawValue: 98765)
        let tag = PDFHighlightGeometry.annotationTag(for: id)

        XCTAssertEqual(PDFHighlightGeometry.highlightID(from: tag), id)
        XCTAssertNil(PDFHighlightGeometry.highlightID(from: PDFHighlightGeometry.searchAnnotationTag))
        XCTAssertNil(PDFHighlightGeometry.highlightID(from: PDFHighlightGeometry.ttsAnnotationTag))
        XCTAssertNil(PDFHighlightGeometry.highlightID(from: "unrelated"))
        XCTAssertNil(PDFHighlightGeometry.highlightID(from: nil))
    }

    func testPDFHighlightGeometryExtractsAndFallsBackOnRealPDFDocument() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 320, height: 480))
        let pdfData = renderer.pdfData { context in
            context.beginPage()
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 16)]
            NSString(string: "Page one introduction text.").draw(at: CGPoint(x: 24, y: 40), withAttributes: attrs)

            context.beginPage()
            NSString(string: "PagePilot highlights PDF sentences cleanly.").draw(at: CGPoint(x: 24, y: 40), withAttributes: attrs)
        }
        let document = try XCTUnwrap(PDFKit.PDFDocument(data: pdfData))
        XCTAssertEqual(document.pageCount, 2)

        let matches = document.findString("highlights PDF", withOptions: [.caseInsensitive])
        let firstMatch = try XCTUnwrap(matches.first)
        let extracted = PDFHighlightGeometry.extractRects(from: firstMatch, in: document)
        XCTAssertFalse(extracted.isEmpty)
        XCTAssertTrue(extracted.allSatisfy { $0.page == 2 && $0.width > 10 && $0.height > 5 })

        let legacyLocator = Locator(
            href: AnyURL(string: "book.pdf")!,
            mediaType: .pdf,
            locations: .init(fragments: ["page=2"], position: 2),
            text: .init(highlight: "highlights PDF")
        )
        let fallback = PDFHighlightGeometry.fallbackRects(for: legacyLocator, in: document)
        XCTAssertFalse(fallback.isEmpty)
        XCTAssertTrue(fallback.allSatisfy { $0.page == 2 })
    }

    func testPDFThemeOverlayStylesMatchEyeCarePresets() {
        let morning = PDFThemeOverlayStyle.resolve(for: .morningPaper)
        XCTAssertNil(morning.compositingFilter)
        XCTAssertFalse(morning.chromeAppearance.isDarkSurface)

        let sepia = PDFThemeOverlayStyle.resolve(for: .sepia)
        XCTAssertEqual(sepia.compositingFilter, "multiplyBlendMode")
        XCTAssertFalse(sepia.chromeAppearance.isDarkSurface)

        let eink = PDFThemeOverlayStyle.resolve(for: .eink)
        XCTAssertEqual(eink.compositingFilter, "multiplyBlendMode")
        XCTAssertFalse(eink.chromeAppearance.isDarkSurface)

        let dark = PDFThemeOverlayStyle.resolve(for: .midnightInk)
        XCTAssertEqual(dark.compositingFilter, "differenceBlendMode")
        XCTAssertTrue(dark.chromeAppearance.isDarkSurface)
    }

    func testOutlineActiveTOCIndexMatchesPDFPageRangeInsteadOfLastItem() {
        let pdfItems: [(level: Int, link: ReadiumShared.Link)] = [
            (0, Link(href: "manual.pdf#page=1", title: "Chapter 1")),
            (0, Link(href: "manual.pdf#page=10", title: "Chapter 2")),
            (1, Link(href: "manual.pdf#page=15", title: "Section 2.1")),
            (0, Link(href: "manual.pdf#page=25", title: "Chapter 3")),
        ]

        let page14 = Locator(
            href: AnyURL(string: "manual.pdf")!,
            mediaType: .pdf,
            locations: .init(fragments: ["page=14"], position: 14)
        )
        XCTAssertEqual(OutlineTableView.activeTOCIndex(in: pdfItems, currentLocator: page14), 1)

        let page18 = Locator(
            href: AnyURL(string: "manual.pdf")!,
            mediaType: .pdf,
            locations: .init(fragments: ["page=18"], position: 18)
        )
        XCTAssertEqual(OutlineTableView.activeTOCIndex(in: pdfItems, currentLocator: page18), 2)

        let page25 = Locator(
            href: AnyURL(string: "manual.pdf")!,
            mediaType: .pdf,
            locations: .init(fragments: ["page=25"], position: 25)
        )
        XCTAssertEqual(OutlineTableView.activeTOCIndex(in: pdfItems, currentLocator: page25), 3)

        // EPUB regression check: still matches normalized href cleanly.
        let epubItems: [(level: Int, link: ReadiumShared.Link)] = [
            (0, Link(href: "ch1.xhtml", title: "One")),
            (0, Link(href: "ch2.xhtml#top", title: "Two")),
        ]
        let epubLoc = Locator(href: AnyURL(string: "ch2.xhtml")!, mediaType: .xhtml)
        XCTAssertEqual(OutlineTableView.activeTOCIndex(in: epubItems, currentLocator: epubLoc), 1)
    }

    func testJournalMarkdownFormatterAndTempExport() throws {
        let loc1 = Locator(href: AnyURL(string: "a.pdf")!, mediaType: .pdf, title: "Ch 1", text: .init(highlight: "First quote"))
        let loc2 = Locator(href: AnyURL(string: "b.epub")!, mediaType: .xhtml, title: "Ch 2", text: .init(highlight: "Second quote"))
        let h1 = Highlight(id: .init(rawValue: 1), bookId: .init(rawValue: 1), locator: loc1, color: .yellow, note: "My note")
        let h2 = Highlight(id: .init(rawValue: 2), bookId: .init(rawValue: 2), locator: loc2, color: .green)

        let md = BookHighlightsMarkdownFormatter.formatJournal(grouped: [
            (title: "Book A", authors: "Author A", highlights: [h1]),
            (title: "Book B", authors: nil, highlights: [h2]),
        ])

        XCTAssertTrue(md.contains("# Book A"))
        XCTAssertTrue(md.contains("_Author A_"))
        XCTAssertTrue(md.contains("> First quote"))
        XCTAssertTrue(md.contains("My note"))
        XCTAssertTrue(md.contains("---"))
        XCTAssertTrue(md.contains("# Book B"))
        XCTAssertTrue(md.contains("> Second quote"))

        XCTAssertEqual(BookHighlightsMarkdownFormatter.sanitizedFilename("A/B:C?"), "A-B-C-")
        let exportedURL = try XCTUnwrap(BookHighlightsMarkdownFormatter.exportTemporaryMarkdownFile(content: md, suggestedName: "Book/A"))
        defer { try? FileManager.default.removeItem(at: exportedURL) }
        XCTAssertEqual(exportedURL.pathExtension, "md")
        XCTAssertEqual(try String(contentsOf: exportedURL, encoding: .utf8), md)
    }

    func testScannedPDFRegionVisionOCRRecognizesRasterizedText() async throws {
        // Render text into a bitmap image first, then embed the bitmap in a PDF so the PDF has NO text layer (simulating a scanned PDF).
        let pageRect = CGRect(x: 0, y: 0, width: 420, height: 180)
        let imgRenderer = UIGraphicsImageRenderer(size: pageRect.size)
        let rasterImage = imgRenderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(pageRect)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 32),
                .foregroundColor: UIColor.black,
            ]
            NSString(string: "PAGEPILOT OCR TEST").draw(at: CGPoint(x: 24, y: 64), withAttributes: attrs)
        }

        let pdfRenderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let scannedPDFData = pdfRenderer.pdfData { ctx in
            ctx.beginPage()
            rasterImage.draw(in: pageRect)
        }
        let document = try XCTUnwrap(PDFKit.PDFDocument(data: scannedPDFData))
        let page = try XCTUnwrap(document.page(at: 0))

        // Prove the simulated scanned PDF has zero native text layer!
        XCTAssertTrue((page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // Vision on-device OCR should extract the rasterized text from the cropped region.
        let recognized = await PDFRegionOCR.recognizeText(in: pageRect, on: page)
        XCTAssertNotNil(recognized)
        XCTAssertTrue(recognized?.uppercased().contains("PAGEPILOT") == true, "Got OCR text: \(recognized ?? "nil")")
    }
}
