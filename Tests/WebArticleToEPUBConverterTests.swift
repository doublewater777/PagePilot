//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumZIPFoundation
import XCTest
@testable import PagePilot

final class WebArticleToEPUBConverterTests: XCTestCase {

    // MARK: - URL Normalization & Deep Links

    func testNormalizeExtractsURLFromWeChatStyleShareMessage() {
        let raw = "这篇文章写得太好了 https://mp.weixin.qq.com/s/AbCdEf123?utm_source=wechat&from=singlemessage 快来看看"
        let url = WebArticleToEPUBConverter.normalizeWebURL(raw)
        XCTAssertEqual(url?.absoluteString, "https://mp.weixin.qq.com/s/AbCdEf123")
    }

    func testNormalizeAddsHTTPSForBareDomain() {
        let url = WebArticleToEPUBConverter.normalizeWebURL("paulgraham.com/read.html")
        XCTAssertEqual(url?.absoluteString, "https://paulgraham.com/read.html")
    }

    func testNormalizeRejectsNonHTTPAndGarbage() {
        XCTAssertNil(WebArticleToEPUBConverter.normalizeWebURL("javascript:alert(1)"))
        XCTAssertNil(WebArticleToEPUBConverter.normalizeWebURL("file:///etc/passwd"))
        XCTAssertNil(WebArticleToEPUBConverter.normalizeWebURL("just some plain text without url"))
    }

    func testDeepLinkRoundTrip() throws {
        let target = try XCTUnwrap(URL(string: "https://example.com/posts/hello-world"))
        let deepLink = try XCTUnwrap(WebArticleToEPUBConverter.makeDeepLink(for: target))
        XCTAssertEqual(deepLink.scheme, "pagepilot")
        XCTAssertEqual(deepLink.host, "import-web")
        XCTAssertEqual(WebArticleToEPUBConverter.parseDeepLink(deepLink), target)
    }

    func testStableIdentifierIgnoresTrackingParamsAndFragments() throws {
        let clean = try XCTUnwrap(URL(string: "https://example.com/article?id=42"))
        let tracked = try XCTUnwrap(URL(string: "https://example.com/article?id=42&utm_campaign=x&spm=abc#section2"))
        XCTAssertEqual(
            WebArticleToEPUBConverter.stableIdentifier(for: clean),
            WebArticleToEPUBConverter.stableIdentifier(for: tracked)
        )
    }

    // MARK: - HTML Extraction

    func testExtractsWeChatOfficialAccountArticleAndLazyImages() throws {
        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta property="og:title" content="为什么越安静越容易读完一本书" />
          <meta property="og:image" content="https://mmbiz.qpic.cn/cover.jpg" />
          <title>为什么越安静越容易读完一本书</title>
        </head>
        <body>
          <h1 id="activity-name">为什么越安静越容易读完一本书</h1>
          <a id="js_name">领航阅读笔记</a>
          <div id="js_content" class="rich_media_content">
            <p>很多时候，我们并不是不喜欢阅读，而是打开手机时被各种消息和推荐流不断打断。</p>
            <p>当你把一篇长文转换成一本干净的离线电子书，世界会立刻安静下来，阅读节奏自然回来。</p>
            <img data-src="https://mmbiz.qpic.cn/photo1.jpg" alt="书桌晨光" />
            <script>alert('bad')</script>
          </div>
          <footer>相关推荐</footer>
        </body>
        </html>
        """
        let baseURL = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/test123"))
        let extracted = try WebArticleToEPUBConverter.extractArticle(fromHTML: html, baseURL: baseURL)

        XCTAssertEqual(extracted.title, "为什么越安静越容易读完一本书")
        XCTAssertEqual(extracted.author, "领航阅读笔记")
        XCTAssertEqual(extracted.language, "zh-Hans")
        XCTAssertEqual(extracted.coverImageURL?.absoluteString, "https://mmbiz.qpic.cn/cover.jpg")
        XCTAssertTrue(extracted.bodyXHTML.contains("阅读节奏自然回来"))
        XCTAssertFalse(extracted.bodyXHTML.contains("alert("))
        XCTAssertFalse(extracted.bodyXHTML.contains("相关推荐"))
        XCTAssertEqual(extracted.imageReferences.count, 1)
        XCTAssertEqual(extracted.imageReferences.first?.remoteURL.absoluteString, "https://mmbiz.qpic.cn/photo1.jpg")
        XCTAssertEqual(extracted.imageReferences.first?.localHref, "images/img_001.jpg")
        XCTAssertTrue(extracted.bodyXHTML.contains("src=\"images/img_001.jpg\""))
    }

    func testExtractsGenericBlogAndStripsNavAndComments() throws {
        let html = """
        <html lang="en">
        <head>
          <title>Deep Reading Habits - Example Blog</title>
          <meta property="og:site_name" content="Example Blog" />
          <meta name="author" content="Jane Doe" />
        </head>
        <body>
          <nav><a href="/">Home</a> <a href="/about">About</a></nav>
          <article>
            <h1>Deep Reading Habits</h1>
            <p>Reading long-form essays without distractions lets complex ideas settle and connect across chapters.</p>
            <blockquote>A quiet page gives your thoughts room to breathe and stay focused.</blockquote>
            <div class="comments">Spam comment should be removed.</div>
          </article>
        </body>
        </html>
        """
        let baseURL = try XCTUnwrap(URL(string: "https://example.com/posts/deep-reading"))
        let extracted = try WebArticleToEPUBConverter.extractArticle(fromHTML: html, baseURL: baseURL)

        XCTAssertEqual(extracted.title, "Deep Reading Habits")
        XCTAssertEqual(extracted.author, "Jane Doe")
        XCTAssertEqual(extracted.siteName, "Example Blog")
        XCTAssertEqual(extracted.language, "en")
        XCTAssertTrue(extracted.bodyXHTML.contains("complex ideas settle"))
        XCTAssertTrue(extracted.bodyXHTML.contains("<blockquote>"))
        XCTAssertFalse(extracted.bodyXHTML.contains("<h1>Deep Reading Habits</h1>"))
        XCTAssertFalse(extracted.bodyXHTML.contains("Spam comment"))
        XCTAssertFalse(extracted.bodyXHTML.contains("Home"))
    }

    func testExtractsSubstackAndMediumStyleJSONLDAndSrcsetImages() throws {
        let html = """
        <html lang="en">
        <head>
          <script type="application/ld+json">
          {"@context":"https://schema.org","@type":"NewsArticle","headline":"Why Great Writing Scales","author":{"@type":"Person","name":"Ben Thompson"}}
          </script>
          <meta property="og:site_name" content="Stratechery" />
        </head>
        <body>
          <article>
            <div class="available-content">
              <div class="body markup">
                <p>Aggregation theory changed how digital media distributes long-form analysis across platforms.</p>
                <p>Readers increasingly prefer calm, distraction-free spaces over algorithmic feeds.</p>
                <img src="https://cdn.example.com/thumb-200.jpg" srcset="https://cdn.example.com/img-400.jpg 400w, https://cdn.example.com/img-1024.jpg 1024w, https://cdn.example.com/img-2400.jpg 2400w" alt="Diagram" />
                <div class="subscription-widget-wrap">Subscribe now for $10/month</div>
              </div>
            </div>
          </article>
        </body>
        </html>
        """
        let baseURL = try XCTUnwrap(URL(string: "https://example.substack.com/p/why-great-writing-scales"))
        let extracted = try WebArticleToEPUBConverter.extractArticle(fromHTML: html, baseURL: baseURL)

        XCTAssertEqual(extracted.title, "Why Great Writing Scales")
        XCTAssertEqual(extracted.author, "Ben Thompson")
        XCTAssertEqual(extracted.siteName, "Stratechery")
        XCTAssertTrue(extracted.bodyXHTML.contains("Aggregation theory"))
        XCTAssertFalse(extracted.bodyXHTML.contains("Subscribe now"))
        XCTAssertEqual(extracted.imageReferences.first?.remoteURL.absoluteString, "https://cdn.example.com/img-1024.jpg")
    }

    func testExtractsWikipediaArticleAndStripsBoilerplate() throws {
        let html = """
        <html lang="en">
        <head><title>E-book - Wikipedia</title></head>
        <body>
          <h1 id="firstHeading">E-book</h1>
          <div id="mw-content-text">
            <div class="mw-parser-output">
              <table class="infobox"><tr><td>Infobox noise</td></tr></table>
              <p>An ebook is a book publication made available in electronic form, consisting of text, images, or both, readable on the flat-panel display of computers or other electronic devices.</p>
              <h2>History<span class="mw-editsection">[edit]</span></h2>
              <p>Project Gutenberg began digitizing public domain books in 1971 and shaped open digital reading.</p>
              <div class="navbox">Navigation box links</div>
            </div>
          </div>
        </body>
        </html>
        """
        let baseURL = try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/E-book"))
        let extracted = try WebArticleToEPUBConverter.extractArticle(fromHTML: html, baseURL: baseURL)

        XCTAssertEqual(extracted.title, "E-book")
        XCTAssertEqual(extracted.language, "en")
        XCTAssertTrue(extracted.bodyXHTML.contains("Project Gutenberg"))
        XCTAssertFalse(extracted.bodyXHTML.contains("</b>\n"))
        XCTAssertFalse(extracted.bodyXHTML.contains("</strong>\n"))
        XCTAssertFalse(extracted.bodyXHTML.contains("[edit]"))
        XCTAssertFalse(extracted.bodyXHTML.contains("Infobox noise"))
        XCTAssertFalse(extracted.bodyXHTML.contains("Navigation box links"))
    }

    func testAcceptLanguageHeaderFollowsDeviceLocale() {
        XCTAssertEqual(
            WebArticleToEPUBConverter.acceptLanguageHeader(preferredLanguages: ["en-US", "de-DE"]),
            "en-US,de-DE;q=0.9"
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.acceptLanguageHeader(preferredLanguages: ["fr-FR"]),
            "fr-FR,en;q=0.5"
        )
    }

    func testEmptyPageThrowsEmptyArticleError() throws {
        let html = "<html><body><nav>Menu</nav><div>Hi</div></body></html>"
        let baseURL = try XCTUnwrap(URL(string: "https://example.com/empty"))
        XCTAssertThrowsError(try WebArticleToEPUBConverter.extractArticle(fromHTML: html, baseURL: baseURL)) { error in
            XCTAssertEqual(error as? WebArticleToEPUBConverter.ConversionError, .emptyArticle)
        }
    }

    // MARK: - Pasted Text & EPUB Packaging

    func testConvertPastedTextCreatesValidEPUBWithCoverAndAuthor() async throws {
        let content = """
        # 我的睡前长文笔记

        这是一段足够长的测试正文，用来验证粘贴长文能够被干净地转换成一本标准的 EPUB 3 电子书。

        第二段同样保留了清晰的段落结构，并且会自动生成极简排版封面。
        """
        let result = try await WebArticleToEPUBConverter.convertPastedText(
            title: nil,
            content: content,
            sourceNote: "PagePilot Clips"
        )
        defer { try? FileManager.default.removeItem(at: result.epubURL) }

        XCTAssertEqual(result.title, "我的睡前长文笔记")
        XCTAssertEqual(result.author, "PagePilot Clips")
        XCTAssertGreaterThan(result.wordCount, 20)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.epubURL.path))

        let archive = try await Archive(url: result.epubURL, accessMode: .read)
        let entryPaths = try await archive.entries().map(\.path)
        XCTAssertTrue(entryPaths.contains("mimetype"))
        XCTAssertTrue(entryPaths.contains("OEBPS/content.opf"))
        XCTAssertTrue(entryPaths.contains("OEBPS/cover.jpg"))
        XCTAssertTrue(entryPaths.contains("OEBPS/chapter001.xhtml"))
    }

    func testMinimalEPUBPackagerIncludesCustomAuthorAndEmbeddedResourcesInOPF() {
        let opf = MinimalEPUBPackager.buildOPF(
            title: "Offline Essay",
            language: "en",
            chapters: [.init(title: "Offline Essay", bodyHTML: "<p>Hello</p>")],
            identifier: "urn:pagepilot:web:test",
            hasCover: true,
            author: "Paul Graham",
            embeddedResources: [
                .init(href: "images/img_001.jpg", mediaType: "image/jpeg", data: Data([0xFF, 0xD8])),
            ]
        )

        XCTAssertTrue(opf.contains("<dc:creator>Paul Graham</dc:creator>"))
        XCTAssertTrue(opf.contains("href=\"images/img_001.jpg\""))
        XCTAssertTrue(opf.contains("media-type=\"image/jpeg\""))
        XCTAssertTrue(opf.contains("href=\"cover.jpg\""))
    }

    func testWebImportLocalizationKeysExistInAllSupportedLocales() throws {
        let keys = [
            "desk_sample_only_import_web",
            "desk_clipboard_web_title",
            "desk_clipboard_web_action",
            "web_import_nav_title",
            "web_import_headline",
            "web_import_mode_url",
            "web_import_mode_text",
            "web_import_submit_button",
            "web_import_switch_to_paste",
            "intent_save_web_article_title",
        ]
        for lang in ["en", "zh-Hans", "de", "es", "fr"] {
            let bundleURL = try XCTUnwrap(Bundle.main.url(forResource: lang, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: bundleURL))
            for key in keys {
                let localized = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(localized, key, "Missing \(key) in \(lang)")
                XCTAssertFalse(localized.isEmpty, "Empty \(key) in \(lang)")
            }
        }
    }

    func testParseAppDeepLinkRoutesAppSchemeWithoutFallingThroughToFileImport() {
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://desk")!),
            .tab(.desk)
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://remote")!),
            .tab(.remote)
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://journal")!),
            .tab(.journal)
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://library")!),
            .tab(.publicLibrary)
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://settings")!),
            .settings
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://continue")!),
            .continueReading
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://resume")!),
            .continueReading
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://import-web?url=https%3A%2F%2Fexample.com%2Fpost")!),
            .importWeb(URL(string: "https://example.com/post")!)
        )
        XCTAssertEqual(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(string: "pagepilot://future-event-route")!),
            .unhandledAppScheme
        )
        XCTAssertNil(
            WebArticleToEPUBConverter.parseAppDeepLink(URL(fileURLWithPath: "/tmp/book.epub"))
        )
    }
}
