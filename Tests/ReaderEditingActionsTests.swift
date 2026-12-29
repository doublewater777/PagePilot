import PDFKit
import ReadiumNavigator
import ReadiumShared
import UIKit
import XCTest
@testable import PagePilot

final class ReaderEditingActionsTests: XCTestCase {
    @MainActor
    func testChapterTitlesHideRawPathsAndPreserveRealHeadings() {
        let path = "OEBPS/chapter002.xhtml"
        for title in [nil, " ", path, "chapter002.xhtml"] as [String?] {
            let link = Link(href: path, title: title)
            XCTAssertEqual(OutlineTableView.chapterTitle(for: link, index: 1, identifier: nil),
                           String(format: NSLocalizedString("txt_chapter_number", comment: ""), 2))
            XCTAssertEqual(OutlineTableView.chapterTitle(for: link, index: 1, identifier: OnboardingSamplePublication.identifier),
                           NSLocalizedString("onboarding_sample_chapter2_title", tableName: "Onboarding", comment: ""))
        }
        XCTAssertEqual(OutlineTableView.chapterTitle(for: Link(href: path + "#part", title: "序章"), index: 0, identifier: nil), "序章")
    }

    func testPostcardOmitsDuplicateChapterAndPlaceholderAuthor() {
        let card = QuotePostcardPayload(quote: "摘录", bookTitle: "安静的开始", author: " Unknown ", chapterTitle: "安静的开始 ")
        XCTAssertNil(card.author)
        XCTAssertNil(card.chapterTitle)
    }

    func testSavedHighlightPostcardUsesOnlySelectionAndPreservesSource() throws {
        let locator = Locator(href: AnyURL(string: "a.pdf")!, mediaType: .pdf, title: "Chapter",
                              text: .init(after: "after", before: "before", highlight: "quote"))
        var highlight = Highlight(id: .init(rawValue: 1), bookId: .init(rawValue: 1), locator: locator, color: .yellow, note: "Note")
        let card = try XCTUnwrap(QuotePostcardPayload(highlight: highlight, bookTitle: "Book", author: "Author"))
        XCTAssertEqual(card.quote, "quote")
        XCTAssertEqual(card.note, "Note")
        XCTAssertEqual(card.chapterTitle, "Chapter")
        XCTAssertEqual(card.date, highlight.created)
        highlight.locator = Locator(href: locator.href, mediaType: .pdf, text: .init(highlight: "  "))
        XCTAssertNil(QuotePostcardPayload(highlight: highlight, bookTitle: "Book", author: nil))
    }

    @MainActor
    func testFullHighlightEditorFitsCompactPopover() {
        let menu = HighlightContextMenu(colors: [.yellow, .green, .blue, .red],
                                        showsNoteButton: true, showsCopyButton: true,
                                        showsPostcardButton: true, showsIntelligenceButton: true)
        XCTAssertLessThanOrEqual(menu.preferredSize.width, 280)
        XCTAssertGreaterThanOrEqual(menu.preferredSize.height, 2 * 34 + 20)
    }

    @MainActor
    func testPostcardExportGrowsForLongQuotes() throws {
        XCTAssertNotNil(UIImage(named: "PagePilotAppIcon"))
        func render(_ text: String) throws -> CGSize {
            let card = QuotePostcardView(payload: QuotePostcardPayload(quote: text, bookTitle: "PagePilot"))
            let image = try XCTUnwrap(card.renderImage()?.cgImage)
            return CGSize(width: image.width, height: image.height)
        }
        let short = try render("Short excerpt")
        let long = try render(String(repeating: "Longer excerpt with multiple lines. ", count: 28))
        XCTAssertEqual(short.width, 1080)
        XCTAssertLessThan(short.height, short.width)
        XCTAssertEqual(long.width, short.width)
        XCTAssertGreaterThan(long.height, short.height)
    }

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
        XCTAssertEqual(morning.compositingFilter, "multiplyBlendMode")
        XCTAssertEqual(morning.tintColor, ReaderPaperPreset.morningPaper.uiBackgroundColor)
        XCTAssertFalse(morning.chromeAppearance.isDarkSurface)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let morningCanvasInDark = morning.canvasBackgroundColor.resolvedColor(with: darkTraits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(morningCanvasInDark.getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertGreaterThan((r + g + b) / 3, 0.95, "Paper PDF canvas base must stay bright white so multiplyBlendMode renders uniform warm paper in Light & Dark Mode")

        // Verify Midnight highlight color pre-compensation keeps yellow warm instead of inverting to blue/purple
        let midnightYellow = PDFThemeOverlayStyle.annotationColor(for: HighlightColor.yellow.uiColor, alpha: 0.38, preset: .midnightInk)
        var mr: CGFloat = 0, mg: CGFloat = 0, mb: CGFloat = 0, ma: CGFloat = 0
        XCTAssertTrue(midnightYellow.getRed(&mr, green: &mg, blue: &mb, alpha: &ma))
        XCTAssertGreaterThan(mb, mr, "Pre-compensated yellow under differenceBlendMode must have higher blue channel so post-difference output stays warm amber")

        let sepia = PDFThemeOverlayStyle.resolve(for: .sepia)
        XCTAssertEqual(sepia.compositingFilter, "multiplyBlendMode")
        XCTAssertFalse(sepia.chromeAppearance.isDarkSurface)

        let eink = PDFThemeOverlayStyle.resolve(for: .eink)
        XCTAssertEqual(eink.compositingFilter, "multiplyBlendMode")
        XCTAssertFalse(eink.chromeAppearance.isDarkSurface)

        let dark = PDFThemeOverlayStyle.resolve(for: .midnightInk)
        XCTAssertEqual(dark.compositingFilter, "differenceBlendMode")
        XCTAssertTrue(dark.chromeAppearance.isDarkSurface)

        let savedKey = PDFPaperThemeStore.userDefaultsKey
        let previous = UserDefaults.standard.string(forKey: savedKey)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: savedKey) }
            else { UserDefaults.standard.removeObject(forKey: savedKey) }
        }
        UserDefaults.standard.removeObject(forKey: savedKey)
        XCTAssertEqual(PDFPaperThemeStore.resolved(for: .dark), .midnightInk)
        XCTAssertEqual(PDFPaperThemeStore.resolved(for: .light), .morningPaper)
    }

    func testPDFAndEPUBFourPresetThemeSyncBidirectionallyAndPreserveTypography() async throws {
        let savedKey = PDFPaperThemeStore.userDefaultsKey
        let previousPDF = UserDefaults.standard.string(forKey: savedKey)
        let epubStore = UserDefaultsUserPreferencesStore<EPUBPreferences>()
        let sentinel = Book.Id(rawValue: 0)
        let previousEPUB = try await epubStore.preferences(for: sentinel)
        defer {
            if let previousPDF { UserDefaults.standard.set(previousPDF, forKey: savedKey) }
            else { UserDefaults.standard.removeObject(forKey: savedKey) }
            Task { try? await epubStore.savePreferences(previousEPUB, of: sentinel) }
        }

        // Seed custom EPUB typography alongside an initial theme
        var seed = EPUBPreferences.empty
        seed.fontSize = 1.25
        ReaderPaperPreset.morningPaper.apply(to: &seed)
        try await epubStore.savePreferences(seed, of: sentinel)

        // Switching PDF to Sepia syncs to shared EPUB without clobbering fontSize
        await PDFPaperThemeStore.syncPresetToSharedEPUB(.sepia)
        let syncedEPUB = try await epubStore.preferences(for: sentinel)
        XCTAssertEqual(syncedEPUB.fontSize, 1.25)
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: syncedEPUB, systemStyle: .light), .sepia)

        // Resetting clears both PDF and shared EPUB theme back to system-following while keeping fontSize
        await PDFPaperThemeStore.clearSharedEPUBTheme()
        let resetEPUB = try await epubStore.preferences(for: sentinel)
        XCTAssertEqual(resetEPUB.fontSize, 1.25)
        XCTAssertNil(resetEPUB.theme)
        XCTAssertNil(resetEPUB.backgroundColor)
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: resetEPUB, systemStyle: .dark), .midnightInk)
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

    func testPowerUserNotesExportFormats() throws {
        let loc1 = Locator(
            href: AnyURL(string: "ch1.xhtml")!,
            mediaType: .xhtml,
            title: "Chapter 1",
            locations: .init(totalProgression: 0.42, position: 12),
            text: .init(highlight: "Simplicity, \"simplicity\", simplicity!")
        )
        let loc2 = Locator(
            href: AnyURL(string: "ch1.xhtml")!,
            mediaType: .xhtml,
            title: "Chapter 1",
            locations: .init(totalProgression: 0.55),
            text: .init(highlight: "Second quote in same chapter")
        )
        let h1 = Highlight(id: .init(rawValue: 1), bookId: .init(rawValue: 1), locator: loc1, color: .yellow, note: "Line 1\nLine 2")
        let h2 = Highlight(id: .init(rawValue: 2), bookId: .init(rawValue: 1), locator: loc2, color: .blue)
        let groups: [(title: String, authors: String?, highlights: [Highlight])] = [
            (title: "Walden", authors: "Henry David Thoreau", highlights: [h1, h2]),
        ]

        // 1. Obsidian Markdown: YAML frontmatter + deduplicated chapter heading
        let obsidian = BookHighlightsMarkdownFormatter.formatJournal(grouped: groups, includeFrontmatter: true)
        XCTAssertTrue(obsidian.hasPrefix("---\ntitle: \"Walden\"\nauthor: \"Henry David Thoreau\""))
        XCTAssertTrue(obsidian.contains("source: PagePilot"))
        XCTAssertTrue(obsidian.contains("p. 12"))
        XCTAssertTrue(obsidian.contains("55%"))
        XCTAssertEqual(obsidian.components(separatedBy: "## Chapter 1").count - 1, 1)

        // 2. Readwise / Excel CSV: UTF-8 BOM + RFC 4180 quote/newline escaping
        let csv = BookHighlightsMarkdownFormatter.formatCSV(grouped: groups)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}Highlight,Title,Author,Chapter,Note,Location,Color,Date\n"))
        XCTAssertTrue(csv.contains("\"Simplicity, \"\"simplicity\"\", simplicity!\""))
        XCTAssertTrue(csv.contains("\"Line 1\nLine 2\""))
        XCTAssertTrue(csv.contains(",p. 12,yellow,"))

        // 3. Structured JSON backup: valid JSON with full metadata
        let json = BookHighlightsMarkdownFormatter.formatJSON(grouped: groups)
        let jsonData = try XCTUnwrap(json.data(using: .utf8))
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(decoded["app"] as? String, "PagePilot")
        XCTAssertEqual(decoded["totalBooks"] as? Int, 1)
        XCTAssertEqual(decoded["totalHighlights"] as? Int, 2)

        // 4. Temp file export extensions
        let csvURL = try XCTUnwrap(BookHighlightsMarkdownFormatter.exportTemporaryFile(content: csv, suggestedName: "Walden", format: .csv))
        let jsonURL = try XCTUnwrap(BookHighlightsMarkdownFormatter.exportTemporaryFile(content: json, suggestedName: "Walden", format: .json))
        defer {
            try? FileManager.default.removeItem(at: csvURL)
            try? FileManager.default.removeItem(at: jsonURL)
        }
        XCTAssertEqual(csvURL.pathExtension, "csv")
        XCTAssertEqual(jsonURL.pathExtension, "json")
    }

    func testCustomTTSClientNormalizationAndPayloads() throws {
        // 1. Base URL auto-appends /audio/speech; full URL stays intact
        XCTAssertEqual(
            CustomAPITTSClient.normalizedSpeechURL(from: "https://api.openai.com/v1")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
        XCTAssertEqual(
            CustomAPITTSClient.normalizedSpeechURL(from: "https://api.openai.com/v1/audio/speech/")?.absoluteString,
            "https://api.openai.com/v1/audio/speech"
        )
        XCTAssertEqual(
            CustomAPITTSClient.normalizedSpeechURL(from: "http://127.0.0.1:8880/v1/audio/speech")?.absoluteString,
            "http://127.0.0.1:8880/v1/audio/speech"
        )

        // 2. OpenAI request payload + Bearer header
        let openAIConfig = CustomTTSConfiguration(
            preset: .openai,
            endpoint: "https://api.openai.com/v1",
            model: "gpt-4o-mini-tts",
            voice: "nova",
            speed: 1.25,
            apiKey: "sk-test-123"
        )
        let req = try CustomAPITTSClient.buildRequest(text: "Hello PagePilot", config: openAIConfig)
        XCTAssertEqual(req.url?.absoluteString, "https://api.openai.com/v1/audio/speech")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-123")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "gpt-4o-mini-tts")
        XCTAssertEqual(body["voice"] as? String, "nova")
        XCTAssertEqual(body["input"] as? String, "Hello PagePilot")
        XCTAssertEqual(body["speed"] as? Double, 1.25)

        // 3. Built-in multi-provider requests (Azure, Volcengine, Google, ElevenLabs, MiniMax, Deepgram)
        let azureConfig = CustomTTSConfiguration(
            preset: .azure,
            endpoint: CustomTTSProviderPreset.azure.defaultEndpoint,
            model: CustomTTSProviderPreset.azure.defaultModel,
            voice: "zh-CN-XiaoxiaoNeural",
            speed: 1.2,
            apiKey: "az-test-key",
            azureRegion: "eastasia"
        )
        let azReq = try CustomAPITTSClient.buildRequest(text: "你好 <PagePilot>", config: azureConfig)
        XCTAssertEqual(azReq.url?.absoluteString, "https://eastasia.tts.speech.microsoft.com/cognitiveservices/v1")
        XCTAssertEqual(azReq.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key"), "az-test-key")
        let azSSML = String(data: try XCTUnwrap(azReq.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(azSSML.contains("zh-CN-XiaoxiaoNeural"))
        XCTAssertTrue(azSSML.contains("&lt;PagePilot&gt;"))

        let volcConfig = CustomTTSConfiguration(
            preset: .volcengine,
            endpoint: CustomTTSProviderPreset.volcengine.defaultEndpoint,
            model: CustomTTSProviderPreset.volcengine.defaultModel,
            voice: "BV700_V2_streaming",
            speed: 1.0,
            apiKey: "volc-token",
            volcAppID: "123456"
        )
        let volcReq = try CustomAPITTSClient.buildRequest(text: "你好", config: volcConfig)
        XCTAssertEqual(volcReq.value(forHTTPHeaderField: "Authorization"), "Bearer;volc-token")
        let fakeVolcResp = Data(#"{"code":3000,"data":"SUQz"}"#.utf8)
        XCTAssertEqual(try CustomAPITTSClient.decodeVolcengineAudio(from: fakeVolcResp), Data("ID3".utf8))

        let googleConfig = CustomTTSConfiguration(
            preset: .google,
            endpoint: CustomTTSProviderPreset.google.defaultEndpoint,
            model: CustomTTSProviderPreset.google.defaultModel,
            voice: "cmn-CN-Wavenet-A",
            speed: 1.0,
            apiKey: "goog-key"
        )
        let googReq = try CustomAPITTSClient.buildRequest(text: "你好", config: googleConfig)
        XCTAssertTrue(googReq.url?.absoluteString.contains("key=goog-key") == true)
        let fakeGoogResp = Data(#"{"audioContent":"SUQz"}"#.utf8)
        XCTAssertEqual(try CustomAPITTSClient.decodeGoogleAudio(from: fakeGoogResp), Data("ID3".utf8))

        let elevenConfig = CustomTTSConfiguration(
            preset: .elevenLabs,
            endpoint: CustomTTSProviderPreset.elevenLabs.defaultEndpoint,
            model: CustomTTSProviderPreset.elevenLabs.defaultModel,
            voice: "21m00Tcm4TlvDq8ikWAM",
            speed: 1.0,
            apiKey: "el-test-key"
        )
        let elevenReq = try CustomAPITTSClient.buildRequest(text: "Hello", config: elevenConfig)
        XCTAssertEqual(elevenReq.url?.absoluteString, "https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM")
        XCTAssertEqual(elevenReq.value(forHTTPHeaderField: "xi-api-key"), "el-test-key")

        let miniMaxConfig = CustomTTSConfiguration(
            preset: .minimax,
            endpoint: CustomTTSProviderPreset.minimax.defaultEndpoint,
            model: CustomTTSProviderPreset.minimax.defaultModel,
            voice: "audiobook_male_1",
            speed: 1.1,
            apiKey: "mm-test-key"
        )
        let miniMaxReq = try CustomAPITTSClient.buildRequest(text: "你好", config: miniMaxConfig)
        XCTAssertEqual(miniMaxReq.url?.absoluteString, "https://api.minimax.chat/v1/t2a_v2")
        let fakeMiniMaxResp = Data(#"{"data":{"audio":"494433"},"base_resp":{"status_code":0}}"#.utf8)
        XCTAssertEqual(try CustomAPITTSClient.decodeMiniMaxAudio(from: fakeMiniMaxResp), Data([0x49, 0x44, 0x33]))

        let deepgramConfig = CustomTTSConfiguration(
            preset: .deepgram,
            endpoint: CustomTTSProviderPreset.deepgram.defaultEndpoint,
            model: CustomTTSProviderPreset.deepgram.defaultModel,
            voice: "aura-2-thalia-en",
            speed: 1.0,
            apiKey: "dg-test-key"
        )
        let dgReq = try CustomAPITTSClient.buildRequest(text: "Hi", config: deepgramConfig)
        XCTAssertEqual(dgReq.value(forHTTPHeaderField: "Authorization"), "Token dg-test-key")

        // 4. Missing key is not ready and throws missingAPIKey
        var missingKeyConfig = openAIConfig
        missingKeyConfig.apiKey = ""
        XCTAssertFalse(missingKeyConfig.isReady)
        XCTAssertThrowsError(try CustomAPITTSClient.buildRequest(text: "Test", config: missingKeyConfig))
    }

    func testExternalReaderBLEHIDPresetsAndReports() {
        // HID keyboard report map begins with Generic Desktop / Keyboard collection
        XCTAssertEqual(ExternalReaderDevicePreset.hidKeyboardReportMap.prefix(4), Data([0x05, 0x01, 0x09, 0x06]))
        XCTAssertEqual(ExternalReaderDevicePreset.emptyKeyboardReport, Data(repeating: 0x00, count: 8))

        // Kobo / Kindle use PageDown (0x4E) / PageUp (0x4B); Boox / Presentation use Right (0x4F) / Left (0x50)
        XCTAssertEqual(ExternalReaderDevicePreset.keyboardReport(usage: ExternalReaderDevicePreset.kindle.nextKeyUsage), Data([0, 0, 0x4E, 0, 0, 0, 0, 0]))
        XCTAssertEqual(ExternalReaderDevicePreset.keyboardReport(usage: ExternalReaderDevicePreset.kobo.previousKeyUsage), Data([0, 0, 0x4B, 0, 0, 0, 0, 0]))
        XCTAssertEqual(ExternalReaderDevicePreset.keyboardReport(usage: ExternalReaderDevicePreset.boox.nextKeyUsage), Data([0, 0, 0x4F, 0, 0, 0, 0, 0]))
        XCTAssertEqual(ExternalReaderDevicePreset.keyboardReport(usage: ExternalReaderDevicePreset.presentation.previousKeyUsage), Data([0, 0, 0x50, 0, 0, 0, 0, 0]))
    }

    func testCancelSurveySubmissionFormattingAndRetentionRouting() throws {
        let priceSubmission = CancelSurveySubmission(
            reason: .priceTooHigh,
            dissatisfactions: [.watchSleepOrDisconnect, .pdfExperience],
            dissatisfactionNote: "Watch dims too fast",
            wishFeatures: [.betterPricing, .notesSyncPKM],
            wishNote: "Obsidian sync",
            productID: "com.panyang.PagePilot.pro.yearly",
            isInTrial: true,
            readingSeconds: 3600,
            bookCount: 4
        )
        XCTAssertTrue(priceSubmission.prefersRetentionOffer)
        let msg = priceSubmission.formattedMessage
        XCTAssertTrue(msg.hasPrefix("[CancelSurvey]"))
        XCTAssertTrue(msg.contains("60min, 4 books"))
        XCTAssertTrue(msg.contains("priceTooHigh"))
        XCTAssertTrue(msg.contains("watchSleepOrDisconnect, pdfExperience"))
        XCTAssertTrue(msg.contains("Watch dims too fast"))
        XCTAssertTrue(msg.contains("betterPricing, notesSyncPKM"))
        XCTAssertTrue(msg.contains("Obsidian sync"))
        XCTAssertNoThrow(try FeedbackPayloadBuilder().build(message: msg))

        let bugSubmission = CancelSurveySubmission(
            reason: .remoteNotSmooth,
            dissatisfactions: [.icloudSync],
            dissatisfactionNote: "",
            wishFeatures: [.strongerPDF],
            wishNote: "",
            productID: "com.panyang.PagePilot.pro.monthly",
            isInTrial: false,
            readingSeconds: 600,
            bookCount: 1
        )
        XCTAssertFalse(bugSubmission.prefersRetentionOffer)
        XCTAssertEqual(CancelSurveyReason.allCases.count, 4)
        XCTAssertEqual(CancelSurveyDissatisfaction.allCases.count, 4)
        XCTAssertEqual(CancelSurveyWishFeature.allCases.count, 4)
    }

    func testMOBIParserAndKnowledgeSyncHelpers() throws {
        // 1. Synthetic uncompressed MOBI PalmDB with 2 records
        var pdb = Data(repeating: 0, count: 78 + 2 * 8)
        // Record count = 2 at offset 76
        pdb[76] = 0; pdb[77] = 2
        let rec0Offset: UInt32 = UInt32(78 + 16)
        var rec0 = Data(repeating: 0, count: 16)
        // compression = 1 (none), textRecordCount = 1, encryption = 0
        rec0[0] = 0; rec0[1] = 1
        rec0[8] = 0; rec0[9] = 1
        let rec1Offset: UInt32 = rec0Offset + UInt32(rec0.count)
        let htmlText = "<html><body><h1>Chapter 1</h1><p>Hello MOBI world.</p><h1>Chapter 2</h1><p>Second chapter.</p></body></html>"
        let rec1 = Data(htmlText.utf8)

        func writeBE32(_ v: UInt32, at offset: Int) {
            pdb[offset] = UInt8((v >> 24) & 0xFF)
            pdb[offset + 1] = UInt8((v >> 16) & 0xFF)
            pdb[offset + 2] = UInt8((v >> 8) & 0xFF)
            pdb[offset + 3] = UInt8(v & 0xFF)
        }
        writeBE32(rec0Offset, at: 78)
        writeBE32(rec1Offset, at: 86)
        pdb.append(rec0)
        pdb.append(rec1)

        let parsed = try MOBIToEPUBConverter.parseMOBI(data: pdb, fallbackTitle: "TestBook")
        XCTAssertEqual(parsed.title, "TestBook")
        XCTAssertTrue(parsed.rawText.contains("Hello MOBI world."))
        XCTAssertTrue(MOBIToEPUBConverter.isMOBIFileExtension("azw3"))
        XCTAssertTrue(MOBIToEPUBConverter.isMOBIFileExtension("MOBI"))

        // 2. PalmDOC LZ77 decompression test ("abcabc")
        // 'a','b','c' literal + back-reference distance=3, length=3 -> 0x8000 | (3 << 3) | 0 = 0x8018
        let compressed = Data([0x61, 0x62, 0x63, 0x80, 0x18])
        XCTAssertEqual(String(data: MOBIToEPUBConverter.decompressPalmDOC(compressed), encoding: .utf8), "abcabc")

        // 3. Notion Database ID extraction from URL & dashed UUID
        XCTAssertEqual(
            NotionNotesSyncService.extractDatabaseID(from: "https://www.notion.so/workspace/a8aec43384f447ed84390e8e42c2e089?v=1234"),
            "a8aec43384f447ed84390e8e42c2e089"
        )
        XCTAssertEqual(
            NotionNotesSyncService.extractDatabaseID(from: "a8aec433-84f4-47ed-8439-0e8e42c2e089"),
            "a8aec43384f447ed84390e8e42c2e089"
        )

        // 4. Calibre OPDS URL normalization
        XCTAssertEqual(CalibreServerHelper.normalizedOPDSURL(from: "192.168.1.10:8080"), "http://192.168.1.10:8080/opds")
        XCTAssertEqual(CalibreServerHelper.normalizedOPDSURL(from: "http://192.168.1.10:8080/opds/"), "http://192.168.1.10:8080/opds")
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
