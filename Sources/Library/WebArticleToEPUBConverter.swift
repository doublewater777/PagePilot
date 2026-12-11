//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CryptoKit
import Foundation
import SwiftSoup
import UIKit

/// Represents the cleaned content extracted from a web page before EPUB packaging.
struct ExtractedWebArticle: Equatable {
    struct ImageReference: Equatable {
        /// Placeholder attribute value written into `bodyXHTML`, e.g. `"images/img_001.jpg"`.
        let localHref: String
        let remoteURL: URL
        let altText: String
    }

    let title: String
    let author: String?
    let siteName: String?
    let language: String
    let sourceURL: URL
    let coverImageURL: URL?
    let bodyXHTML: String
    let plainTextWordCount: Int
    let imageReferences: [ImageReference]
}

struct WebArticleConversionResult {
    let epubURL: URL
    let title: String
    let author: String?
    let sourceHost: String?
    let wordCount: Int
    let embeddedImageCount: Int
}

enum WebArticleImportProgress: Equatable {
    case fetchingPage
    case extractingContent
    case downloadingImages
    case packagingEPUB
}

/// Fetches web articles (WeChat Official Accounts, Substack, blogs, news, essays)
/// or converts pasted long-form text into clean, offline-readable EPUB 3 books.
enum WebArticleToEPUBConverter {

    static let deepLinkScheme = "pagepilot"
    static let deepLinkImportHost = "import-web"
    static let maxHTMLBytes = 8 * 1024 * 1024
    static let maxEmbeddedImages = 16
    static let maxSingleImageBytes = 2 * 1024 * 1024
    static let maxTotalImageBytes = 12 * 1024 * 1024
    static let minimumExtractedCharacters = 40

    enum ConversionError: LocalizedError, Equatable {
        case invalidURL
        case networkFailed(String)
        case unsupportedStatusCode(Int)
        case unreadableContent
        case emptyArticle
        case emptyPastedText
        case packagingFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return NSLocalizedString("web_import_error_invalid_url", comment: "")
            case .networkFailed(let detail):
                return String(format: NSLocalizedString("web_import_error_network", comment: ""), detail)
            case .unsupportedStatusCode(let code):
                return String(format: NSLocalizedString("web_import_error_http_status", comment: ""), code)
            case .unreadableContent, .emptyArticle:
                return NSLocalizedString("web_import_error_extract_failed", comment: "")
            case .emptyPastedText:
                return NSLocalizedString("web_import_error_empty_text", comment: "")
            case .packagingFailed(let detail):
                return String(format: NSLocalizedString("web_import_error_packaging", comment: ""), detail)
            }
        }
    }

    // MARK: - URL Normalization & Deep Links

    /// Extracts and normalizes the first HTTP(S) URL from raw user input or share text
    /// (e.g. WeChat / Xiaohongshu / X share strings that wrap a URL in prose).
    static func normalizeWebURL(_ rawInput: String) -> URL? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Extract an explicit http(s) URL anywhere inside shared text.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in detector.matches(in: trimmed, options: [], range: range) {
                if let url = match.url, isSupportedWebURL(url) {
                    return canonicalizeURL(url)
                }
            }
        }

        // 2. Bare domain input without scheme (e.g. "paulgraham.com/read.html").
        if !trimmed.contains(" "),
           !trimmed.contains("\n"),
           !trimmed.contains("://"),
           trimmed.contains("."),
           let withScheme = URL(string: "https://\(trimmed)"),
           isSupportedWebURL(withScheme) {
            return canonicalizeURL(withScheme)
        }

        return nil
    }

    /// Parses `pagepilot://import-web?url=<encoded>` deep links into the target web URL.
    static func parseDeepLink(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == deepLinkScheme,
              url.host?.lowercased() == deepLinkImportHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let rawTarget = components.queryItems?.first(where: { $0.name == "url" })?.value else {
            return nil
        }
        return normalizeWebURL(rawTarget)
    }

    static func makeDeepLink(for webURL: URL) -> URL? {
        var components = URLComponents()
        components.scheme = deepLinkScheme
        components.host = deepLinkImportHost
        components.queryItems = [URLQueryItem(name: "url", value: webURL.absoluteString)]
        return components.url
    }

    static func stableIdentifier(for url: URL) -> String {
        let canonical = canonicalizeURL(url).absoluteString
        let digest = SHA256.hash(data: Data(canonical.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "urn:pagepilot:web:\(hex)"
    }

    static func stableIdentifier(forPastedText title: String, content: String) -> String {
        let digest = SHA256.hash(data: Data("\(title)\n---\n\(content)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "urn:pagepilot:note-book:\(hex)"
    }

    private static func isSupportedWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              host.contains(".") else {
            return false
        }
        return true
    }

    private static func canonicalizeURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.fragment = nil
        // Strip common tracking parameters so re-imports dedupe cleanly.
        if let items = components.queryItems, !items.isEmpty {
            let trackingPrefixes = ["utm_", "spm", "fbclid", "gclid", "from", "isappinstalled", "chksm"]
            let filtered = items.filter { item in
                let lower = item.name.lowercased()
                return !trackingPrefixes.contains { lower == $0 || lower.hasPrefix($0) }
            }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        return components.url ?? url
    }

    // MARK: - End-to-End Conversion (Web URL)

    static func convert(
        url rawURL: URL,
        session: URLSession = .shared,
        onProgress: (@MainActor (WebArticleImportProgress) -> Void)? = nil
    ) async throws -> WebArticleConversionResult {
        guard isSupportedWebURL(rawURL) else {
            throw ConversionError.invalidURL
        }
        let targetURL = canonicalizeURL(rawURL)

        await onProgress?(.fetchingPage)
        let (html, resolvedURL) = try await fetchHTML(from: targetURL, session: session)

        return try await packagePreFetchedHTML(
            html,
            resolvedURL: resolvedURL,
            fallbackTitle: nil,
            session: session,
            onProgress: onProgress
        )
    }

    private static let ephemeralImageSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    /// Converts already-rendered HTML pushed from a desktop browser tab (including pages
    /// behind login walls or JS-rendered views) directly into a clean offline EPUB 3 book.
    static func convertPreFetchedHTML(
        _ html: String,
        url rawURL: URL,
        fallbackTitle: String? = nil,
        session: URLSession? = nil,
        onProgress: (@MainActor (WebArticleImportProgress) -> Void)? = nil
    ) async throws -> WebArticleConversionResult {
        guard isSupportedWebURL(rawURL) else {
            throw ConversionError.invalidURL
        }
        let imageSession = session ?? ephemeralImageSession
        let trimmedHTML = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHTML.isEmpty else {
            return try await convert(url: rawURL, session: imageSession, onProgress: onProgress)
        }
        let targetURL = canonicalizeURL(rawURL)
        return try await packagePreFetchedHTML(
            trimmedHTML,
            resolvedURL: targetURL,
            fallbackTitle: fallbackTitle,
            session: imageSession,
            onProgress: onProgress
        )
    }

    private static func packagePreFetchedHTML(
        _ html: String,
        resolvedURL: URL,
        fallbackTitle: String?,
        session: URLSession,
        onProgress: (@MainActor (WebArticleImportProgress) -> Void)?
    ) async throws -> WebArticleConversionResult {
        await onProgress?(.extractingContent)
        let extracted = try extractArticle(fromHTML: html, baseURL: resolvedURL, fallbackTitle: fallbackTitle)
        let finalTitle = extracted.title

        await onProgress?(.downloadingImages)
        let downloadedImages = await downloadImages(
            references: extracted.imageReferences,
            referer: resolvedURL,
            session: session
        )

        let resolvedBody = stripUnfetchedImages(
            in: extracted.bodyXHTML,
            keptHrefs: Set(downloadedImages.map(\.href))
        )

        var coverData: Data?
        if let coverURL = extracted.coverImageURL {
            coverData = await downloadCoverJPEG(from: coverURL, referer: resolvedURL, session: session)
        }
        if coverData == nil, let firstEmbedded = downloadedImages.first {
            coverData = normalizedCoverJPEG(from: firstEmbedded.data)
        }
        if coverData == nil {
            coverData = renderTypographicCoverJPEG(
                title: finalTitle,
                subtitle: extracted.author ?? extracted.siteName ?? resolvedURL.host ?? "Web Article"
            )
        }

        await onProgress?(.packagingEPUB)
        let chapterHTML = composeArticleChapterHTML(
            title: finalTitle,
            author: extracted.author,
            siteName: extracted.siteName,
            sourceURL: resolvedURL,
            bodyXHTML: resolvedBody
        )
        let creator = [extracted.author, extracted.siteName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? resolvedURL.host

        let epubURL: URL
        do {
            epubURL = try await MinimalEPUBPackager.package(
                title: finalTitle,
                language: extracted.language,
                chapters: [.init(title: finalTitle, bodyHTML: chapterHTML)],
                identifier: stableIdentifier(for: resolvedURL),
                coverJPEGData: coverData,
                author: creator,
                embeddedResources: downloadedImages
            )
        } catch {
            throw ConversionError.packagingFailed(error.localizedDescription)
        }

        return WebArticleConversionResult(
            epubURL: epubURL,
            title: finalTitle,
            author: creator,
            sourceHost: resolvedURL.host,
            wordCount: extracted.plainTextWordCount,
            embeddedImageCount: downloadedImages.count
        )
    }

    // MARK: - End-to-End Conversion (Pasted Long Text / Markdown)

    static func convertPastedText(
        title rawTitle: String?,
        content rawContent: String,
        sourceNote: String? = nil
    ) async throws -> WebArticleConversionResult {
        let normalizedContent = rawContent
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedContent.isEmpty else {
            throw ConversionError.emptyPastedText
        }

        let resolvedTitle = deriveTitleForPastedText(explicitTitle: rawTitle, content: normalizedContent)
        let language = detectLanguage(from: normalizedContent)

        let bodyHTML: String
        do {
            bodyHTML = try MarkdownToEPUBConverter.renderAndSanitize(normalizedContent)
        } catch {
            // Fall back to safe paragraph wrapping if Markdown sanitization rejects edge syntax.
            bodyHTML = normalizedContent
                .components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { "<p>\($0.xmlEscaped.replacingOccurrences(of: "\n", with: "<br/>"))</p>" }
                .joined(separator: "\n")
        }

        let subtitle = sourceNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (subtitle?.isEmpty == false) ? subtitle : nil
        let coverData = renderTypographicCoverJPEG(
            title: resolvedTitle,
            subtitle: author ?? "PagePilot"
        )

        var headerParts = ["<h1>\(resolvedTitle.xmlEscaped)</h1>"]
        if let author {
            headerParts.append("<p class=\"article-meta\">\(author.xmlEscaped)</p>")
        }
        let fullHTML = headerParts.joined(separator: "\n") + "\n" + bodyHTML

        let epubURL: URL
        do {
            epubURL = try await MinimalEPUBPackager.package(
                title: resolvedTitle,
                language: language,
                chapters: [.init(title: resolvedTitle, bodyHTML: fullHTML)],
                identifier: stableIdentifier(forPastedText: resolvedTitle, content: normalizedContent),
                coverJPEGData: coverData,
                author: author
            )
        } catch {
            throw ConversionError.packagingFailed(error.localizedDescription)
        }

        return WebArticleConversionResult(
            epubURL: epubURL,
            title: resolvedTitle,
            author: author,
            sourceHost: nil,
            wordCount: countContentUnits(in: normalizedContent),
            embeddedImageCount: 0
        )
    }

    // MARK: - HTML Extraction (Pure & Unit-Testable)

    static func extractArticle(fromHTML html: String, baseURL: URL, fallbackTitle: String? = nil) throws -> ExtractedWebArticle {
        let document: Document
        do {
            document = try SwiftSoup.parse(html, baseURL.absoluteString)
        } catch {
            throw ConversionError.unreadableContent
        }

        let siteName = extractSiteName(from: document, baseURL: baseURL)
        let jsonLD = extractJSONLDMetadata(from: document)
        let title = extractTitle(
            from: document,
            jsonLDTitle: jsonLD.title,
            siteName: siteName,
            fallbackTitle: fallbackTitle,
            baseURL: baseURL
        )
        let author = extractAuthor(from: document, jsonLDAuthor: jsonLD.author)
        let coverImageURL = extractMetaImageURL(from: document, baseURL: baseURL)

        // Remove non-content elements globally before scoring/extraction.
        try? document.select("script, style, noscript, iframe, svg, canvas, form, button, input, select, textarea").remove()

        guard let contentRoot = locateContentRoot(in: document) else {
            throw ConversionError.emptyArticle
        }

        let workingRoot = (contentRoot.copy() as? Element) ?? contentRoot
        pruneNoise(inside: workingRoot)
        stripLeadingDuplicateHeading(matching: title, inside: workingRoot)

        var imageRefs: [ExtractedWebArticle.ImageReference] = []
        let sanitizedBody = try serializeSanitizedXHTML(
            element: workingRoot,
            baseURL: baseURL,
            imageReferences: &imageRefs
        )

        let plainText = (try? SwiftSoup.parseBodyFragment(sanitizedBody).text())?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard plainText.count >= minimumExtractedCharacters else {
            throw ConversionError.emptyArticle
        }

        let language = extractLanguage(from: document, fallbackText: plainText)
        return ExtractedWebArticle(
            title: title,
            author: author,
            siteName: siteName,
            language: language,
            sourceURL: baseURL,
            coverImageURL: coverImageURL,
            bodyXHTML: sanitizedBody,
            plainTextWordCount: countContentUnits(in: plainText),
            imageReferences: imageRefs
        )
    }

    // MARK: - Metadata Extraction

    private static func extractJSONLDMetadata(from doc: Document) -> (title: String?, author: String?) {
        guard let scripts = try? doc.select("script[type='application/ld+json']").array() else {
            return (nil, nil)
        }
        var foundTitle: String?
        var foundAuthor: String?

        func inspect(_ object: Any) {
            if let array = object as? [Any] {
                array.forEach(inspect)
                return
            }
            guard let dict = object as? [String: Any] else { return }
            if let graph = dict["@graph"] {
                inspect(graph)
            }
            if foundTitle == nil, let headline = dict["headline"] as? String {
                let trimmed = headline.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { foundTitle = trimmed }
            }
            if foundAuthor == nil, let authorObj = dict["author"] {
                foundAuthor = extractJSONLDAuthorName(authorObj)
            }
        }

        for script in scripts {
            let raw = script.data().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty,
                  let data = raw.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            inspect(json)
            if foundTitle != nil && foundAuthor != nil { break }
        }
        return (foundTitle, foundAuthor)
    }

    private static func extractJSONLDAuthorName(_ value: Any) -> String? {
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let dict = value as? [String: Any], let name = dict["name"] as? String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let array = value as? [Any] {
            let names = array.compactMap(extractJSONLDAuthorName)
            return names.isEmpty ? nil : names.prefix(3).joined(separator: ", ")
        }
        return nil
    }

    private static func extractTitle(
        from doc: Document,
        jsonLDTitle: String?,
        siteName: String?,
        fallbackTitle: String?,
        baseURL: URL
    ) -> String {
        let candidates: [String?] = [
            try? doc.select("meta[property=og:title]").first()?.attr("content"),
            try? doc.select("meta[name=twitter:title]").first()?.attr("content"),
            jsonLDTitle,
            try? doc.select("#activity-name").first()?.text(), // WeChat Official Accounts
            try? doc.select("#firstHeading").first()?.text(),  // Wikipedia
            try? doc.select("article h1").first()?.text(),
            try? doc.select("main h1").first()?.text(),
            try? doc.select("h1").first()?.text(),
            try? doc.title(),
            fallbackTitle,
        ]

        for raw in candidates {
            guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                continue
            }
            text = cleanTitleSuffix(text, siteName: siteName)
            if !text.isEmpty {
                return text
            }
        }
        return baseURL.host ?? "Web Article"
    }

    private static func cleanTitleSuffix(_ title: String, siteName: String?) -> String {
        let separators = [" - ", " | ", " — ", " · ", " _ "]
        if let siteName, !siteName.isEmpty {
            for sep in separators {
                let suffix = sep + siteName
                if title.hasSuffix(suffix) && title.count > suffix.count + 4 {
                    return String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return title
    }

    private static func extractAuthor(from doc: Document, jsonLDAuthor: String?) -> String? {
        let candidates: [String?] = [
            try? doc.select("#js_name").first()?.text(), // WeChat account name
            jsonLDAuthor,
            try? doc.select("meta[name=author]").first()?.attr("content"),
            try? doc.select("meta[property=article:author]").first()?.attr("content"),
            try? doc.select("[rel=author]").first()?.text(),
            try? doc.select(".author-name, .byline-name, [data-testid='authorName']").first()?.text(),
        ]
        for raw in candidates {
            if let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty,
               !text.hasPrefix("http://"),
               !text.hasPrefix("https://"),
               text.count <= 80 {
                return text
            }
        }
        return nil
    }

    private static func extractSiteName(from doc: Document, baseURL: URL) -> String? {
        if let ogSite = try? doc.select("meta[property=og:site_name]").first()?.attr("content")
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !ogSite.isEmpty {
            return ogSite
        }
        return baseURL.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
    }

    private static func extractMetaImageURL(from doc: Document, baseURL: URL) -> URL? {
        let selectors = [
            "meta[property=og:image]",
            "meta[name=twitter:image]",
            "meta[property=og:image:secure_url]",
        ]
        for selector in selectors {
            if let raw = try? doc.select(selector).first()?.attr("content")
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty,
               let resolved = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
               isSupportedWebURL(resolved) {
                return resolved
            }
        }
        return nil
    }

    private static func extractLanguage(from doc: Document, fallbackText: String) -> String {
        if let htmlLang = try? doc.select("html").first()?.attr("lang")
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !htmlLang.isEmpty {
            let normalized = htmlLang.lowercased()
            if normalized.hasPrefix("zh") { return "zh-Hans" }
            if let primary = normalized.split(separator: "-").first {
                return String(primary)
            }
        }
        return detectLanguage(from: fallbackText)
    }

    // MARK: - Content Root Scoring & Noise Removal

    private static func locateContentRoot(in doc: Document) -> Element? {
        // 1. High-confidence known article containers (WeChat, Substack, Medium, Ghost, Wikipedia, Schema.org news, blogs).
        let highPrioritySelectors = [
            "#js_content",
            ".rich_media_content",
            "#mw-content-text .mw-parser-output",
            ".body.markup",
            "article .available-content",
            ".gh-content",
            "[itemprop=articleBody]",
            "article .post-content",
            "article .entry-content",
            "article .article-content",
            "article .article-body",
            "article",
            "main .markdown-body",
            ".markdown-body",
            ".post-content",
            ".article-content",
            ".article-body",
            ".story-body",
            ".entry-content",
            "main",
            "[role=main]",
        ]
        for selector in highPrioritySelectors {
            if let matches = try? doc.select(selector) {
                var bestMatch: Element?
                var bestLength = 0
                for el in matches.array() {
                    let len = (try? el.text().trimmingCharacters(in: .whitespacesAndNewlines).count) ?? 0
                    if len > bestLength {
                        bestLength = len
                        bestMatch = el
                    }
                }
                if let bestMatch, bestLength >= minimumExtractedCharacters {
                    return bestMatch
                }
            }
        }

        // 2. Heuristic Readability-like paragraph density scoring over <div> / <section>.
        guard let body = doc.body() else { return nil }
        var bestElement: Element?
        var bestScore: Double = 0

        if let containers = try? body.select("div, section") {
            for candidate in containers.array() {
                let score = contentScore(for: candidate)
                if score > bestScore {
                    bestScore = score
                    bestElement = candidate
                }
            }
        }
        return bestScore >= 40 ? bestElement : body
    }

    private static func contentScore(for element: Element) -> Double {
        let classAndID = (((try? element.className()) ?? "") + " " + element.id()).lowercased()
        let negativeHints = ["nav", "menu", "sidebar", "footer", "header", "comment", "related", "recommend", "share", "social", "cookie", "banner", "popup", "modal", "advert", "promo"]
        if negativeHints.contains(where: { classAndID.contains($0) }) {
            return -100
        }

        guard let paragraphs = try? element.select("p").array(), !paragraphs.isEmpty else {
            return 0
        }

        var textLength = 0
        var punctuationCount = 0
        for p in paragraphs {
            let text = (try? p.text().trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
            guard text.count >= 20 else { continue }
            textLength += text.count
            punctuationCount += text.filter { "，。！？；,.!?;".contains($0) }.count
        }
        guard textLength >= minimumExtractedCharacters else { return 0 }

        let linkTextLength = (try? element.select("a").array()
            .reduce(0) { $0 + ((try? $1.text().count) ?? 0) }) ?? 0
        let linkDensity = Double(linkTextLength) / Double(max(1, textLength))
        if linkDensity > 0.45 {
            return 0
        }

        let positiveHints = ["article", "content", "post", "entry", "story", "body", "essay", "prose", "reader"]
        let bonus: Double = positiveHints.contains(where: { classAndID.contains($0) }) ? 1.35 : 1.0
        return (Double(textLength) + Double(punctuationCount) * 8.0) * (1.0 - linkDensity) * bonus
    }

    private static func pruneNoise(inside root: Element) {
        let noisySelectors = [
            "nav", "header", "footer", "aside",
            ".comments", "#comments", ".comment-list",
            ".related-posts", ".recommended", ".share-buttons", ".social-share",
            ".advertisement", ".ad-container", ".newsletter-signup", ".subscribe-widget",
            ".subscription-widget-wrap", ".paywall", ".captioned-button-wrap",
            ".toc-sidebar", ".breadcrumb", ".breadcrumbs",
            // Wikipedia boilerplate
            ".mw-editsection", ".navbox", ".vertical-navbox", ".sistersitebox",
            ".mw-jump-link", ".ambox", ".metadata", ".catlinks", ".reflist", ".mw-references-wrap",
            ".infobox", ".hatnote", ".shortdescription",
        ]
        for selector in noisySelectors {
            try? root.select(selector).remove()
        }
    }

    private static func stripLeadingDuplicateHeading(matching title: String, inside root: Element) {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedTitle.isEmpty,
              let firstHeading = try? root.select("h1, h2").first(),
              let headingText = try? firstHeading.text().trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              headingText == normalizedTitle else {
            return
        }
        try? firstHeading.remove()
    }

    // MARK: - XHTML Sanitization & Image Collection

    private static let allowedTags: Set<String> = [
        "p", "h1", "h2", "h3", "h4", "h5", "h6",
        "blockquote", "ul", "ol", "li",
        "pre", "code", "em", "strong", "b", "i", "u", "s", "del", "sub", "sup",
        "a", "br", "hr", "img",
        "figure", "figcaption",
        "table", "thead", "tbody", "tfoot", "tr", "th", "td",
        "div", "section", "span",
    ]

    private static func serializeSanitizedXHTML(
        element: Element,
        baseURL: URL,
        imageReferences: inout [ExtractedWebArticle.ImageReference]
    ) throws -> String {
        var seenImageURLs: [URL: String] = [:]
        var output = ""
        for node in element.getChildNodes() {
            output += serializeNode(node, baseURL: baseURL, imageReferences: &imageReferences, seenImages: &seenImageURLs)
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func serializeNode(
        _ node: Node,
        baseURL: URL,
        imageReferences: inout [ExtractedWebArticle.ImageReference],
        seenImages: inout [URL: String]
    ) -> String {
        if let textNode = node as? TextNode {
            let text = textNode.getWholeText()
            return text.xmlEscaped
        }
        guard let el = node as? Element else { return "" }

        let tag = el.tagName().lowercased()
        if tag == "script" || tag == "style" || tag == "noscript" || tag == "iframe" || tag == "svg" {
            return ""
        }

        if tag == "br" {
            return "<br/>"
        }
        if tag == "hr" {
            return "<hr/>"
        }
        if tag == "img" {
            guard let imgURL = resolveImageURL(for: el, baseURL: baseURL) else { return "" }
            let localHref: String
            if let existing = seenImages[imgURL] {
                localHref = existing
            } else {
                guard imageReferences.count < maxEmbeddedImages else { return "" }
                let idx = imageReferences.count + 1
                localHref = "images/img_\(String(format: "%03d", idx)).jpg"
                let alt = ((try? el.attr("alt")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                imageReferences.append(.init(localHref: localHref, remoteURL: imgURL, altText: alt))
                seenImages[imgURL] = localHref
            }
            let alt = ((try? el.attr("alt")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "<img src=\"\(localHref.xmlEscaped)\" alt=\"\(alt.xmlEscaped)\"/>"
        }

        var inner = ""
        for child in el.getChildNodes() {
            inner += serializeNode(child, baseURL: baseURL, imageReferences: &imageReferences, seenImages: &seenImages)
        }

        let trimmedInner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedInner.isEmpty {
            return ""
        }

        guard allowedTags.contains(tag) else {
            return inner
        }

        if tag == "a" {
            if let rawHref = try? el.attr("href").trimmingCharacters(in: .whitespacesAndNewlines),
               !rawHref.isEmpty,
               let resolved = URL(string: rawHref, relativeTo: baseURL)?.absoluteURL,
               isSupportedWebURL(resolved) {
                return "<a href=\"\(resolved.absoluteString.xmlEscaped)\">\(inner)</a>"
            }
            return inner
        }

        if tag == "div" || tag == "section" || tag == "span" {
            // Unwrap wrapper containers unless they directly hold loose text that needs paragraph framing.
            let hasBlockChild = el.children().array().contains { child in
                let childTag = child.tagName().lowercased()
                return ["p", "div", "section", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "blockquote", "pre", "table", "figure", "img"].contains(childTag)
            }
            if tag == "span" || hasBlockChild {
                return inner
            }
            return "<p>\(trimmedInner)</p>\n"
        }

        let isInlineTag: Bool = ["em", "strong", "b", "i", "u", "s", "del", "sub", "sup", "code"].contains(tag)
        return isInlineTag ? "<\(tag)>\(inner)</\(tag)>" : "<\(tag)>\(inner)</\(tag)>\n"
    }

    private static func resolveImageURL(for element: Element, baseURL: URL) -> URL? {
        // 1. Prefer lazy-load attributes (WeChat, Zhihu, blogs).
        let lazyAttrs = ["data-src", "data-original", "data-lazy-src", "data-actualsrc"]
        for attr in lazyAttrs {
            if let resolved = resolveSingleImageAttr(attr, on: element, baseURL: baseURL) {
                return resolved
            }
        }
        // 2. Prefer responsive srcset (Substack, Medium, Ghost, NYT, WordPress) to avoid tiny blurry thumbnails.
        for srcsetAttr in ["data-srcset", "srcset"] {
            if let raw = try? element.attr(srcsetAttr).trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty,
               let best = pickBestURLFromSrcset(raw, baseURL: baseURL) {
                return best
            }
        }
        // 3. Standard src fallback.
        return resolveSingleImageAttr("src", on: element, baseURL: baseURL)
    }

    private static func resolveSingleImageAttr(_ attr: String, on element: Element, baseURL: URL) -> URL? {
        guard let raw = try? element.attr(attr).trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.hasPrefix("data:") else {
            return nil
        }
        let normalized = raw.hasPrefix("//") ? "https:\(raw)" : raw
        guard let resolved = URL(string: normalized, relativeTo: baseURL)?.absoluteURL,
              isSupportedWebURL(resolved) else {
            return nil
        }
        return resolved
    }

    /// Picks a crisp, reasonably sized candidate from an HTML `srcset` (prefers 800-1400w).
    static func pickBestURLFromSrcset(_ srcset: String, baseURL: URL) -> URL? {
        let entries = srcset.split(separator: ",")
        var candidates: [(url: URL, width: Int)] = []
        for entry in entries {
            let parts = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isWhitespace)
            guard let rawURL = parts.first else { continue }
            let rawString = String(rawURL)
            guard !rawString.hasPrefix("data:") else { continue }
            let normalized = rawString.hasPrefix("//") ? "https:\(rawString)" : rawString
            guard let resolved = URL(string: normalized, relativeTo: baseURL)?.absoluteURL,
                  isSupportedWebURL(resolved) else { continue }

            var width = 800
            if parts.count >= 2 {
                let descriptor = String(parts[1]).lowercased()
                if descriptor.hasSuffix("w"), let w = Int(descriptor.dropLast()) {
                    width = w
                } else if descriptor.hasSuffix("x"), let mult = Double(descriptor.dropLast()) {
                    width = Int(mult * 600)
                }
            }
            candidates.append((resolved, width))
        }
        guard !candidates.isEmpty else { return nil }
        // Prefer the smallest candidate >= 800px (sharp without huge downloads), else the largest available.
        let sorted = candidates.sorted { $0.width < $1.width }
        return sorted.first(where: { $0.width >= 800 })?.url ?? sorted.last?.url
    }

    private static func stripUnfetchedImages(in xhtml: String, keptHrefs: Set<String>) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<img\s+src="([^"]+)"[^>]*/?>"#, options: []) else {
            return xhtml
        }
        let ns = xhtml as NSString
        let matches = regex.matches(in: xhtml, options: [], range: NSRange(location: 0, length: ns.length))
        var result = xhtml
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2 else { continue }
            let href = ns.substring(with: match.range(at: 1))
            if !keptHrefs.contains(href), let swiftRange = Range(match.range, in: result) {
                result.removeSubrange(swiftRange)
            }
        }
        return result
    }

    private static func composeArticleChapterHTML(
        title: String,
        author: String?,
        siteName: String?,
        sourceURL: URL,
        bodyXHTML: String
    ) -> String {
        let metaItems = [author, siteName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var uniqueMeta: [String] = []
        for item in metaItems where !uniqueMeta.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
            uniqueMeta.append(item)
        }

        var parts: [String] = ["<h1>\(title.xmlEscaped)</h1>"]
        if !uniqueMeta.isEmpty {
            parts.append("<p class=\"article-meta\">\(uniqueMeta.joined(separator: " · ").xmlEscaped)</p>")
        }
        parts.append(bodyXHTML)
        parts.append(
            "<hr/><p class=\"article-source\"><a href=\"\(sourceURL.absoluteString.xmlEscaped)\">\(sourceURL.absoluteString.xmlEscaped)</a></p>"
        )
        return parts.joined(separator: "\n")
    }

    // MARK: - Networking & Image Processing

    static func acceptLanguageHeader(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        let langs = preferredLanguages.prefix(3).filter { !$0.isEmpty }
        guard !langs.isEmpty else { return "en-US,en;q=0.9" }
        var parts: [String] = []
        for (idx, lang) in langs.enumerated() {
            if idx == 0 {
                parts.append(lang)
            } else {
                let q = max(0.5, 1.0 - Double(idx) * 0.1)
                parts.append(String(format: "%@;q=%.1f", lang, q))
            }
        }
        if !langs.contains(where: { $0.lowercased().hasPrefix("en") }) {
            parts.append("en;q=0.5")
        }
        return parts.joined(separator: ",")
    }

    private static func fetchHTML(from url: URL, session: URLSession) async throws -> (String, URL) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw ConversionError.networkFailed(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ConversionError.unreadableContent
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ConversionError.unsupportedStatusCode(http.statusCode)
        }
        guard data.count <= maxHTMLBytes else {
            throw ConversionError.unreadableContent
        }

        let resolvedURL = http.url ?? url
        if let utf8 = String(data: data, encoding: .utf8) {
            return (utf8, resolvedURL)
        }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        if let decoded = String(data: data, encoding: gb18030) {
            return (decoded, resolvedURL)
        }
        if let latin = String(data: data, encoding: .isoLatin1) {
            return (latin, resolvedURL)
        }
        throw ConversionError.unreadableContent
    }

    private static func downloadImages(
        references: [ExtractedWebArticle.ImageReference],
        referer: URL,
        session: URLSession
    ) async -> [MinimalEPUBPackager.EmbeddedResource] {
        guard !references.isEmpty else { return [] }

        var results: [MinimalEPUBPackager.EmbeddedResource] = []
        var totalBytes = 0

        for ref in references {
            guard totalBytes < maxTotalImageBytes else { break }
            if let jpegData = await downloadImageAsJPEG(from: ref.remoteURL, referer: referer, session: session),
               jpegData.count <= maxSingleImageBytes,
               totalBytes + jpegData.count <= maxTotalImageBytes {
                totalBytes += jpegData.count
                results.append(.init(href: ref.localHref, mediaType: "image/jpeg", data: jpegData))
            }
        }
        return results
    }

    private static func downloadCoverJPEG(from url: URL, referer: URL, session: URLSession) async -> Data? {
        guard let raw = await downloadImageAsJPEG(from: url, referer: referer, session: session) else {
            return nil
        }
        return normalizedCoverJPEG(from: raw)
    }

    private static func downloadImageAsJPEG(from url: URL, referer: URL, session: URLSession) async -> Data? {
        guard isSupportedWebURL(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        // Only send origin (scheme + host) on cross-origin image fetches to avoid leaking article query params.
        if url.host?.lowercased() == referer.host?.lowercased() {
            var clean = URLComponents(url: referer, resolvingAgainstBaseURL: false)
            clean?.query = nil
            clean?.fragment = nil
            request.setValue(clean?.url?.absoluteString ?? referer.absoluteString, forHTTPHeaderField: "Referer")
        } else if let scheme = referer.scheme, let host = referer.host {
            request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
        }
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count <= maxSingleImageBytes,
              let image = UIImage(data: data) else {
            return nil
        }
        // Skip tiny tracking pixels / UI icons.
        guard image.size.width >= 48, image.size.height >= 48 else {
            return nil
        }
        return resizeIfNeeded(image, maxDimension: 1200).jpegData(compressionQuality: 0.82)
    }

    private static func normalizedCoverJPEG(from data: Data) -> Data? {
        guard let image = UIImage(data: data),
              image.size.width >= 120,
              image.size.height >= 120 else {
            return nil
        }
        return resizeIfNeeded(image, maxDimension: 1000).jpegData(compressionQuality: 0.85)
    }

    private static func resizeIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let maxSide = max(image.size.width, image.size.height)
        guard maxSide > maxDimension, maxSide > 0 else { return image }
        let scale = maxDimension / maxSide
        let targetSize = CGSize(width: floor(image.size.width * scale), height: floor(image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    /// Generates a clean editorial typographic cover when an article or pasted text has no image.
    static func renderTypographicCoverJPEG(title: String, subtitle: String) -> Data? {
        let size = CGSize(width: 600, height: 840)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.11, green: 0.18, blue: 0.30, alpha: 1).cgColor,
                UIColor(red: 0.08, green: 0.33, blue: 0.38, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            // Subtle book spine accent line
            UIColor.white.withAlphaComponent(0.14).setFill()
            cg.fill(CGRect(x: 34, y: 0, width: 2, height: size.height))

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 8
            paragraph.alignment = .left

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 40, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            let titleRect = CGRect(x: 64, y: 120, width: size.width - 116, height: 460)
            (title as NSString).draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttrs, context: nil)

            let subtitleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.75),
            ]
            let subRect = CGRect(x: 64, y: size.height - 130, width: size.width - 116, height: 60)
            (subtitle as NSString).draw(with: subRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: subtitleAttrs, context: nil)
        }
        return image.jpegData(compressionQuality: 0.88)
    }

    // MARK: - Language & Text Helpers

    private static func deriveTitleForPastedText(explicitTitle: String?, content: String) -> String {
        if let explicit = explicitTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        for line in content.components(separatedBy: .newlines) {
            let cleaned = line
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression)
            if !cleaned.isEmpty {
                return cleaned.count > 48 ? String(cleaned.prefix(48)) + "…" : cleaned
            }
        }
        return NSLocalizedString("web_import_default_pasted_title", comment: "")
    }

    private static func detectLanguage(from text: String) -> String {
        let cjkCount = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        return cjkCount > 15 ? "zh-Hans" : "en"
    }

    private static func countContentUnits(in text: String) -> Int {
        let cjkCount = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        if cjkCount > 20 {
            return cjkCount
        }
        return text.split { $0.isWhitespace || $0.isNewline }.count
    }
}
