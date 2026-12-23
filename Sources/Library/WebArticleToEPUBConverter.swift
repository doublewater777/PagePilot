//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import SwiftSoup
import UIKit

/// Cleaned content extracted from a web page before EPUB packaging.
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
    case fetchingPage, extractingContent, downloadingImages, packagingEPUB
}

/// Fetches web articles or converts pasted long-form text into offline EPUB 3 books.
enum WebArticleToEPUBConverter {

    static let deepLinkScheme = "pagepilot"
    static let deepLinkImportHost = "import-web"
    static let maxHTMLBytes = 8 * 1024 * 1024
    static let maxEmbeddedImages = 16
    static let maxSingleImageBytes = 2 * 1024 * 1024
    static let maxTotalImageBytes = 12 * 1024 * 1024
    static let minimumExtractedCharacters = 40

    private static let safariUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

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
            case .invalidURL: return "web_import_error_invalid_url".localized
            case .networkFailed(let detail): return "web_import_error_network".localized(detail)
            case .unsupportedStatusCode(let code): return "web_import_error_http_status".localized(code)
            case .unreadableContent, .emptyArticle: return "web_import_error_extract_failed".localized
            case .emptyPastedText: return "web_import_error_empty_text".localized
            case .packagingFailed(let detail): return "web_import_error_packaging".localized(detail)
            }
        }
    }

    // MARK: - URL Normalization & Deep Links

    static func normalizeWebURL(_ rawInput: String) -> URL? {
        guard let trimmed = rawInput.trimmedNonEmpty else { return nil }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in detector.matches(in: trimmed, options: [], range: range) {
                if let url = match.url, isSupportedWebURL(url) { return canonicalizeURL(url) }
            }
        }
        if !trimmed.contains(" "), !trimmed.contains("\n"), !trimmed.contains("://"), trimmed.contains("."),
           let withScheme = URL(string: "https://\(trimmed)"), isSupportedWebURL(withScheme) {
            return canonicalizeURL(withScheme)
        }
        return nil
    }

    static func parseDeepLink(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == deepLinkScheme,
              url.host?.lowercased() == deepLinkImportHost,
              let rawTarget = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value else {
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

    enum AppDeepLink: Equatable {
        case importWeb(URL), importInbox(batchID: String?), tab(MainAppTab), continueReading, settings, unhandledAppScheme
    }

    static func parseAppDeepLink(_ url: URL) -> AppDeepLink? {
        guard url.scheme?.lowercased() == deepLinkScheme else { return nil }
        if let webURL = parseDeepLink(url) { return .importWeb(webURL) }
        let host = (url.host ?? "").lowercased()
        let target = host.isEmpty ? (url.pathComponents.first(where: { $0 != "/" })?.lowercased() ?? "") : host
        switch target {
        case ShareInboxStore.importInboxHost:
            let batchID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "batch" })?.value
                .flatMap(ShareInboxStore.sanitizeBatchID)
            return .importInbox(batchID: batchID)
        case "", "desk", "home", "books", "study": return .tab(.desk)
        case "library", "public-library", "catalog": return .tab(.publicLibrary)
        case "remote", "pageturn", "page-turn", "watch": return .tab(.remote)
        case "journal", "stats", "notes", "imprints": return .tab(.journal)
        case "continue", "continue-reading", "resume", "read": return .continueReading
        case "settings", "me": return .settings
        default: return .unhandledAppScheme
        }
    }

    static func stableIdentifier(for url: URL) -> String {
        "urn:pagepilot:web:\(MinimalEPUBPackager.sha256Hex(Data(canonicalizeURL(url).absoluteString.utf8)))"
    }

    static func stableIdentifier(forPastedText title: String, content: String) -> String {
        "urn:pagepilot:note-book:\(MinimalEPUBPackager.sha256Hex(Data("\(title)\n---\n\(content)".utf8)))"
    }

    private static func isSupportedWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.trimmedNonEmpty, host.contains(".") else { return false }
        return true
    }

    private static func resolveWebURL(_ raw: String?, relativeTo baseURL: URL, rejectDataURI: Bool = false) -> URL? {
        guard let trimmed = raw?.trimmedNonEmpty, !(rejectDataURI && trimmed.hasPrefix("data:")) else { return nil }
        let normalized = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
        guard let resolved = URL(string: normalized, relativeTo: baseURL)?.absoluteURL, isSupportedWebURL(resolved) else {
            return nil
        }
        return resolved
    }

    private static func canonicalizeURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.fragment = nil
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

    // MARK: - End-to-End Conversion

    static func convert(
        url rawURL: URL,
        session: URLSession = .shared,
        onProgress: (@MainActor (WebArticleImportProgress) -> Void)? = nil
    ) async throws -> WebArticleConversionResult {
        guard isSupportedWebURL(rawURL) else { throw ConversionError.invalidURL }
        await onProgress?(.fetchingPage)
        let (html, resolvedURL) = try await fetchHTML(from: canonicalizeURL(rawURL), session: session)

        await onProgress?(.extractingContent)
        let extracted = try extractArticle(fromHTML: html, baseURL: resolvedURL)

        await onProgress?(.downloadingImages)
        let downloadedImages = await downloadImages(references: extracted.imageReferences, referer: resolvedURL, session: session)
        let resolvedBody = stripUnfetchedImages(in: extracted.bodyXHTML, keptHrefs: Set(downloadedImages.map(\.href)))

        var coverData: Data?
        if let coverURL = extracted.coverImageURL {
            coverData = await downloadImageAsJPEG(from: coverURL, referer: resolvedURL, session: session).flatMap(normalizedCoverJPEG)
        }
        if coverData == nil, let first = downloadedImages.first {
            coverData = normalizedCoverJPEG(from: first.data)
        }
        if coverData == nil {
            coverData = renderTypographicCoverJPEG(title: extracted.title, subtitle: extracted.author ?? extracted.siteName ?? resolvedURL.host ?? "Web Article")
        }

        await onProgress?(.packagingEPUB)
        let chapterHTML = composeArticleChapterHTML(
            title: extracted.title, author: extracted.author, siteName: extracted.siteName,
            sourceURL: resolvedURL, bodyXHTML: resolvedBody
        )
        let creator = [extracted.author, extracted.siteName].compactMap { $0?.trimmedNonEmpty }.first ?? resolvedURL.host
        let epubURL = try await packageEPUB(
            title: extracted.title, language: extracted.language, bodyHTML: chapterHTML,
            identifier: stableIdentifier(for: resolvedURL), coverData: coverData, author: creator, resources: downloadedImages
        )
        return WebArticleConversionResult(
            epubURL: epubURL, title: extracted.title, author: creator, sourceHost: resolvedURL.host,
            wordCount: extracted.plainTextWordCount, embeddedImageCount: downloadedImages.count
        )
    }

    static func convertPastedText(
        title rawTitle: String?,
        content rawContent: String,
        sourceNote: String? = nil
    ) async throws -> WebArticleConversionResult {
        guard let content = rawContent
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmedNonEmpty else {
            throw ConversionError.emptyPastedText
        }

        let resolvedTitle = deriveTitleForPastedText(explicitTitle: rawTitle, content: content)
        let bodyHTML = (try? MarkdownToEPUBConverter.renderAndSanitize(content)) ?? content
            .components(separatedBy: "\n\n")
            .compactMap(\.trimmedNonEmpty)
            .map { "<p>\($0.xmlEscaped.replacingOccurrences(of: "\n", with: "<br/>"))</p>" }
            .joined(separator: "\n")

        let author = sourceNote?.trimmedNonEmpty
        let coverData = renderTypographicCoverJPEG(title: resolvedTitle, subtitle: author ?? "PagePilot")
        let metaLine = author.map { "\n<p class=\"article-meta\">\($0.xmlEscaped)</p>" } ?? ""
        let fullHTML = "<h1>\(resolvedTitle.xmlEscaped)</h1>\(metaLine)\n\(bodyHTML)"

        let epubURL = try await packageEPUB(
            title: resolvedTitle, language: detectLanguage(from: content), bodyHTML: fullHTML,
            identifier: stableIdentifier(forPastedText: resolvedTitle, content: content),
            coverData: coverData, author: author, resources: []
        )
        return WebArticleConversionResult(
            epubURL: epubURL, title: resolvedTitle, author: author, sourceHost: nil,
            wordCount: countContentUnits(in: content), embeddedImageCount: 0
        )
    }

    private static func packageEPUB(
        title: String, language: String, bodyHTML: String, identifier: String,
        coverData: Data?, author: String?, resources: [MinimalEPUBPackager.EmbeddedResource]
    ) async throws -> URL {
        do {
            return try await MinimalEPUBPackager.package(
                title: title, language: language, chapters: [.init(title: title, bodyHTML: bodyHTML)],
                identifier: identifier, coverJPEGData: coverData, author: author, embeddedResources: resources
            )
        } catch {
            throw ConversionError.packagingFailed(error.localizedDescription)
        }
    }

    // MARK: - HTML Extraction

    static func extractArticle(fromHTML html: String, baseURL: URL) throws -> ExtractedWebArticle {
        let document: Document
        do { document = try SwiftSoup.parse(html, baseURL.absoluteString) } catch { throw ConversionError.unreadableContent }

        let siteName = extractSiteName(from: document, baseURL: baseURL)
        let jsonLD = extractJSONLDMetadata(from: document)
        let title = extractTitle(from: document, jsonLDTitle: jsonLD.title, siteName: siteName, baseURL: baseURL)
        let author = extractAuthor(from: document, jsonLDAuthor: jsonLD.author)
        let coverImageURL = extractMetaImageURL(from: document, baseURL: baseURL)

        try? document.select("script, style, noscript, iframe, svg, canvas, form, button, input, select, textarea").remove()
        guard let contentRoot = locateContentRoot(in: document) else { throw ConversionError.emptyArticle }

        let workingRoot = (contentRoot.copy() as? Element) ?? contentRoot
        pruneNoise(inside: workingRoot)
        stripLeadingDuplicateHeading(matching: title, inside: workingRoot)

        var imageRefs: [ExtractedWebArticle.ImageReference] = []
        var seenImages: [URL: String] = [:]
        let sanitizedBody = workingRoot.getChildNodes()
            .map { serializeNode($0, baseURL: baseURL, imageReferences: &imageRefs, seenImages: &seenImages) }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let plainText = (try? SwiftSoup.parseBodyFragment(sanitizedBody).text())?.trimmedNonEmpty ?? ""
        guard plainText.count >= minimumExtractedCharacters else { throw ConversionError.emptyArticle }

        return ExtractedWebArticle(
            title: title, author: author, siteName: siteName,
            language: extractLanguage(from: document, fallbackText: plainText),
            sourceURL: baseURL, coverImageURL: coverImageURL, bodyXHTML: sanitizedBody,
            plainTextWordCount: countContentUnits(in: plainText), imageReferences: imageRefs
        )
    }

    // MARK: - Metadata Extraction

    private static func extractJSONLDMetadata(from doc: Document) -> (title: String?, author: String?) {
        guard let scripts = try? doc.select("script[type='application/ld+json']").array() else { return (nil, nil) }
        var foundTitle: String?
        var foundAuthor: String?

        func inspect(_ object: Any) {
            if let array = object as? [Any] { array.forEach(inspect); return }
            guard let dict = object as? [String: Any] else { return }
            if let graph = dict["@graph"] { inspect(graph) }
            if foundTitle == nil, let headline = (dict["headline"] as? String)?.trimmedNonEmpty { foundTitle = headline }
            if foundAuthor == nil, let authorObj = dict["author"] { foundAuthor = extractJSONLDAuthorName(authorObj) }
        }

        for script in scripts {
            guard let data = script.data().trimmedNonEmpty?.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            inspect(json)
            if foundTitle != nil && foundAuthor != nil { break }
        }
        return (foundTitle, foundAuthor)
    }

    private static func extractJSONLDAuthorName(_ value: Any) -> String? {
        if let str = value as? String { return str.trimmedNonEmpty }
        if let dict = value as? [String: Any] { return (dict["name"] as? String)?.trimmedNonEmpty }
        if let array = value as? [Any] {
            let names = array.compactMap(extractJSONLDAuthorName)
            return names.isEmpty ? nil : names.prefix(3).joined(separator: ", ")
        }
        return nil
    }

    private static func firstAttr(_ selector: String, attr: String = "content", in doc: Document) -> String? {
        (try? doc.select(selector).first()?.attr(attr))?.trimmedNonEmpty
    }

    private static func firstText(_ selector: String, in doc: Document) -> String? {
        (try? doc.select(selector).first()?.text())?.trimmedNonEmpty
    }

    private static func extractTitle(from doc: Document, jsonLDTitle: String?, siteName: String?, baseURL: URL) -> String {
        let candidates: [String?] = [
            firstAttr("meta[property=og:title]", in: doc),
            firstAttr("meta[name=twitter:title]", in: doc),
            jsonLDTitle,
            firstText("#activity-name", in: doc),
            firstText("#firstHeading", in: doc),
            firstText("article h1", in: doc),
            firstText("main h1", in: doc),
            firstText("h1", in: doc),
            (try? doc.title())?.trimmedNonEmpty,
        ]
        for case let raw? in candidates {
            if let cleaned = cleanTitleSuffix(raw, siteName: siteName).trimmedNonEmpty { return cleaned }
        }
        return baseURL.host ?? "Web Article"
    }

    private static func cleanTitleSuffix(_ title: String, siteName: String?) -> String {
        guard let siteName, !siteName.isEmpty else { return title }
        for sep in [" - ", " | ", " — ", " · ", " _ "] {
            let suffix = sep + siteName
            if title.hasSuffix(suffix), title.count > suffix.count + 4 {
                return String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return title
    }

    private static func extractAuthor(from doc: Document, jsonLDAuthor: String?) -> String? {
        let candidates: [String?] = [
            firstText("#js_name", in: doc),
            jsonLDAuthor,
            firstAttr("meta[name=author]", in: doc),
            firstAttr("meta[property=article:author]", in: doc),
            firstText("[rel=author]", in: doc),
            firstText(".author-name, .byline-name, [data-testid='authorName']", in: doc),
        ]
        return candidates.compactMap { $0?.trimmedNonEmpty }.first {
            !$0.hasPrefix("http://") && !$0.hasPrefix("https://") && $0.count <= 80
        }
    }

    private static func extractSiteName(from doc: Document, baseURL: URL) -> String? {
        firstAttr("meta[property=og:site_name]", in: doc)
            ?? baseURL.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
    }

    private static func extractMetaImageURL(from doc: Document, baseURL: URL) -> URL? {
        ["meta[property=og:image]", "meta[name=twitter:image]", "meta[property=og:image:secure_url]"]
            .compactMap { resolveWebURL(firstAttr($0, in: doc), relativeTo: baseURL) }
            .first
    }

    private static func extractLanguage(from doc: Document, fallbackText: String) -> String {
        if let htmlLang = firstAttr("html", attr: "lang", in: doc)?.lowercased() {
            if htmlLang.hasPrefix("zh") { return "zh-Hans" }
            if let primary = htmlLang.split(separator: "-").first { return String(primary) }
        }
        return detectLanguage(from: fallbackText)
    }

    // MARK: - Content Root Scoring & Noise Removal

    private static let highPrioritySelectors = [
        "#js_content", ".rich_media_content", "#mw-content-text .mw-parser-output", ".body.markup",
        "article .available-content", ".gh-content", "[itemprop=articleBody]",
        "article .post-content", "article .entry-content", "article .article-content", "article .article-body",
        "article", "main .markdown-body", ".markdown-body",
        ".post-content", ".article-content", ".article-body", ".story-body", ".entry-content", "main", "[role=main]",
    ]

    private static let noisySelectors = [
        "nav", "header", "footer", "aside", ".comments", "#comments", ".comment-list",
        ".related-posts", ".recommended", ".share-buttons", ".social-share",
        ".advertisement", ".ad-container", ".newsletter-signup", ".subscribe-widget",
        ".subscription-widget-wrap", ".paywall", ".captioned-button-wrap",
        ".toc-sidebar", ".breadcrumb", ".breadcrumbs",
        ".mw-editsection", ".navbox", ".vertical-navbox", ".sistersitebox", ".mw-jump-link",
        ".ambox", ".metadata", ".catlinks", ".reflist", ".mw-references-wrap",
        ".infobox", ".hatnote", ".shortdescription",
    ]

    private static func locateContentRoot(in doc: Document) -> Element? {
        for selector in highPrioritySelectors {
            guard let matches = try? doc.select(selector).array() else { continue }
            let best = matches
                .map { ($0, (try? $0.text().trimmingCharacters(in: .whitespacesAndNewlines).count) ?? 0) }
                .max(by: { $0.1 < $1.1 })
            if let best, best.1 >= minimumExtractedCharacters { return best.0 }
        }
        guard let body = doc.body() else { return nil }
        let best = (try? body.select("div, section").array())?
            .map { ($0, contentScore(for: $0)) }
            .max(by: { $0.1 < $1.1 })
        return (best?.1 ?? 0) >= 40 ? best?.0 : body
    }

    private static func contentScore(for element: Element) -> Double {
        let classAndID = (((try? element.className()) ?? "") + " " + element.id()).lowercased()
        let negativeHints = ["nav", "menu", "sidebar", "footer", "header", "comment", "related", "recommend", "share", "social", "cookie", "banner", "popup", "modal", "advert", "promo"]
        if negativeHints.contains(where: classAndID.contains) { return -100 }
        guard let paragraphs = try? element.select("p").array(), !paragraphs.isEmpty else { return 0 }

        var textLength = 0
        var punctuationCount = 0
        for p in paragraphs {
            let text = (try? p.text().trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
            guard text.count >= 20 else { continue }
            textLength += text.count
            punctuationCount += text.filter { "，。！？；,.!?;".contains($0) }.count
        }
        guard textLength >= minimumExtractedCharacters else { return 0 }

        let linkLen = (try? element.select("a").array().reduce(0) { $0 + ((try? $1.text().count) ?? 0) }) ?? 0
        let linkDensity = Double(linkLen) / Double(max(1, textLength))
        guard linkDensity <= 0.45 else { return 0 }

        let positiveHints = ["article", "content", "post", "entry", "story", "body", "essay", "prose", "reader"]
        let bonus = positiveHints.contains(where: classAndID.contains) ? 1.35 : 1.0
        return (Double(textLength) + Double(punctuationCount) * 8.0) * (1.0 - linkDensity) * bonus
    }

    private static func pruneNoise(inside root: Element) {
        for selector in noisySelectors { try? root.select(selector).remove() }
    }

    private static func stripLeadingDuplicateHeading(matching title: String, inside root: Element) {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedTitle.isEmpty,
              let firstHeading = try? root.select("h1, h2").first(),
              let headingText = try? firstHeading.text().trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              headingText == normalizedTitle else { return }
        try? firstHeading.remove()
    }

    // MARK: - XHTML Sanitization & Image Collection

    private static let allowedTags: Set<String> = [
        "p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "ul", "ol", "li",
        "pre", "code", "em", "strong", "b", "i", "u", "s", "del", "sub", "sup",
        "a", "br", "hr", "img", "figure", "figcaption",
        "table", "thead", "tbody", "tfoot", "tr", "th", "td", "div", "section", "span",
    ]
    private static let blockChildTags: Set<String> = [
        "p", "div", "section", "h1", "h2", "h3", "h4", "h5", "h6",
        "ul", "ol", "blockquote", "pre", "table", "figure", "img",
    ]
    private static let inlineTags: Set<String> = ["em", "strong", "b", "i", "u", "s", "del", "sub", "sup", "code"]
    private static let droppedTags: Set<String> = ["script", "style", "noscript", "iframe", "svg"]

    private static func serializeNode(
        _ node: Node,
        baseURL: URL,
        imageReferences: inout [ExtractedWebArticle.ImageReference],
        seenImages: inout [URL: String]
    ) -> String {
        if let textNode = node as? TextNode { return textNode.getWholeText().xmlEscaped }
        guard let el = node as? Element else { return "" }

        let tag = el.tagName().lowercased()
        if droppedTags.contains(tag) { return "" }
        if tag == "br" || tag == "hr" { return "<\(tag)/>" }

        if tag == "img" {
            guard let imgURL = resolveImageURL(for: el, baseURL: baseURL) else { return "" }
            let alt = ((try? el.attr("alt")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let localHref: String
            if let existing = seenImages[imgURL] {
                localHref = existing
            } else {
                guard imageReferences.count < maxEmbeddedImages else { return "" }
                localHref = String(format: "images/img_%03d.jpg", imageReferences.count + 1)
                imageReferences.append(.init(localHref: localHref, remoteURL: imgURL, altText: alt))
                seenImages[imgURL] = localHref
            }
            return "<img src=\"\(localHref.xmlEscaped)\" alt=\"\(alt.xmlEscaped)\"/>"
        }

        let inner = el.getChildNodes()
            .map { serializeNode($0, baseURL: baseURL, imageReferences: &imageReferences, seenImages: &seenImages) }
            .joined()
        guard let trimmedInner = inner.trimmedNonEmpty else { return "" }
        guard allowedTags.contains(tag) else { return inner }

        if tag == "a" {
            if let resolved = resolveWebURL(try? el.attr("href"), relativeTo: baseURL) {
                return "<a href=\"\(resolved.absoluteString.xmlEscaped)\">\(inner)</a>"
            }
            return inner
        }
        if tag == "div" || tag == "section" || tag == "span" {
            let hasBlockChild = el.children().array().contains { blockChildTags.contains($0.tagName().lowercased()) }
            return (tag == "span" || hasBlockChild) ? inner : "<p>\(trimmedInner)</p>\n"
        }
        return inlineTags.contains(tag) ? "<\(tag)>\(inner)</\(tag)>" : "<\(tag)>\(inner)</\(tag)>\n"
    }

    private static func resolveImageURL(for element: Element, baseURL: URL) -> URL? {
        for attr in ["data-src", "data-original", "data-lazy-src", "data-actualsrc"] {
            if let resolved = resolveWebURL(try? element.attr(attr), relativeTo: baseURL, rejectDataURI: true) { return resolved }
        }
        for attr in ["data-srcset", "srcset"] {
            if let raw = (try? element.attr(attr))?.trimmedNonEmpty,
               let best = pickBestURLFromSrcset(raw, baseURL: baseURL) { return best }
        }
        return resolveWebURL(try? element.attr("src"), relativeTo: baseURL, rejectDataURI: true)
    }

    /// Picks a crisp candidate from an HTML `srcset` (prefers smallest >= 800w, else largest).
    static func pickBestURLFromSrcset(_ srcset: String, baseURL: URL) -> URL? {
        let candidates: [(url: URL, width: Int)] = srcset.split(separator: ",").compactMap { entry in
            let parts = entry.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace)
            guard let rawURL = parts.first,
                  let resolved = resolveWebURL(String(rawURL), relativeTo: baseURL, rejectDataURI: true) else { return nil }
            var width = 800
            if parts.count >= 2 {
                let desc = String(parts[1]).lowercased()
                if desc.hasSuffix("w"), let w = Int(desc.dropLast()) { width = w }
                else if desc.hasSuffix("x"), let mult = Double(desc.dropLast()) { width = Int(mult * 600) }
            }
            return (resolved, width)
        }.sorted { $0.width < $1.width }
        return candidates.first(where: { $0.width >= 800 })?.url ?? candidates.last?.url
    }

    private static func stripUnfetchedImages(in xhtml: String, keptHrefs: Set<String>) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<img\s+src="([^"]+)"[^>]*/?>"#) else { return xhtml }
        let ns = xhtml as NSString
        var result = xhtml
        for match in regex.matches(in: xhtml, range: NSRange(location: 0, length: ns.length)).reversed() where match.numberOfRanges >= 2 {
            if !keptHrefs.contains(ns.substring(with: match.range(at: 1))), let range = Range(match.range, in: result) {
                result.removeSubrange(range)
            }
        }
        return result
    }

    private static func composeArticleChapterHTML(
        title: String, author: String?, siteName: String?, sourceURL: URL, bodyXHTML: String
    ) -> String {
        var uniqueMeta: [String] = []
        for item in [author, siteName].compactMap({ $0?.trimmedNonEmpty })
        where !uniqueMeta.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
            uniqueMeta.append(item)
        }
        var parts = ["<h1>\(title.xmlEscaped)</h1>"]
        if !uniqueMeta.isEmpty {
            parts.append("<p class=\"article-meta\">\(uniqueMeta.joined(separator: " · ").xmlEscaped)</p>")
        }
        parts.append(bodyXHTML)
        let escapedURL = sourceURL.absoluteString.xmlEscaped
        parts.append("<hr/><p class=\"article-source\"><a href=\"\(escapedURL)\">\(escapedURL)</a></p>")
        return parts.joined(separator: "\n")
    }

    // MARK: - Networking & Image Processing

    static func acceptLanguageHeader(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        let langs = preferredLanguages.prefix(3).filter { !$0.isEmpty }
        guard !langs.isEmpty else { return "en-US,en;q=0.9" }
        var parts = langs.enumerated().map { idx, lang in
            idx == 0 ? lang : String(format: "%@;q=%.1f", lang, max(0.5, 1.0 - Double(idx) * 0.1))
        }
        if !langs.contains(where: { $0.lowercased().hasPrefix("en") }) { parts.append("en;q=0.5") }
        return parts.joined(separator: ",")
    }

    private static func fetchHTML(from url: URL, session: URLSession) async throws -> (String, URL) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue(acceptLanguageHeader(), forHTTPHeaderField: "Accept-Language")

        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw ConversionError.networkFailed(error.localizedDescription) }

        guard let http = response as? HTTPURLResponse else { throw ConversionError.unreadableContent }
        guard (200..<300).contains(http.statusCode) else { throw ConversionError.unsupportedStatusCode(http.statusCode) }
        guard data.count <= maxHTMLBytes else { throw ConversionError.unreadableContent }

        let resolvedURL = http.url ?? url
        for encoding in [String.Encoding.utf8, MinimalEPUBPackager.cfEncoding(.GB_18030_2000), .isoLatin1] {
            if let decoded = String(data: data, encoding: encoding) { return (decoded, resolvedURL) }
        }
        throw ConversionError.unreadableContent
    }

    private static func downloadImages(
        references: [ExtractedWebArticle.ImageReference], referer: URL, session: URLSession
    ) async -> [MinimalEPUBPackager.EmbeddedResource] {
        var results: [MinimalEPUBPackager.EmbeddedResource] = []
        var totalBytes = 0
        for ref in references {
            guard totalBytes < maxTotalImageBytes else { break }
            if let jpeg = await downloadImageAsJPEG(from: ref.remoteURL, referer: referer, session: session),
               jpeg.count <= maxSingleImageBytes, totalBytes + jpeg.count <= maxTotalImageBytes {
                totalBytes += jpeg.count
                results.append(.init(href: ref.localHref, mediaType: "image/jpeg", data: jpeg))
            }
        }
        return results
    }

    private static func downloadImageAsJPEG(from url: URL, referer: URL, session: URLSession) async -> Data? {
        guard isSupportedWebURL(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        if url.host?.lowercased() == referer.host?.lowercased() {
            var clean = URLComponents(url: referer, resolvingAgainstBaseURL: false)
            clean?.query = nil
            clean?.fragment = nil
            request.setValue(clean?.url?.absoluteString ?? referer.absoluteString, forHTTPHeaderField: "Referer")
        } else if let scheme = referer.scheme, let host = referer.host {
            request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
        }
        request.setValue(safariUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= maxSingleImageBytes,
              let image = UIImage(data: data), image.size.width >= 48, image.size.height >= 48 else {
            return nil
        }
        return resizeIfNeeded(image, maxDimension: 1200).jpegData(compressionQuality: 0.82)
    }

    private static func normalizedCoverJPEG(from data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width >= 120, image.size.height >= 120 else { return nil }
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

    static func renderTypographicCoverJPEG(title: String, subtitle: String) -> Data? {
        let size = CGSize(width: 600, height: 840)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let colors = [
                UIColor(red: 0.11, green: 0.18, blue: 0.30, alpha: 1).cgColor,
                UIColor(red: 0.08, green: 0.33, blue: 0.38, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            UIColor.white.withAlphaComponent(0.14).setFill()
            ctx.cgContext.fill(CGRect(x: 34, y: 0, width: 2, height: size.height))

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 8
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 40, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.75),
            ]
            let drawOpts: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            (title as NSString).draw(with: CGRect(x: 64, y: 120, width: size.width - 116, height: 460), options: drawOpts, attributes: titleAttrs, context: nil)
            (subtitle as NSString).draw(with: CGRect(x: 64, y: size.height - 130, width: size.width - 116, height: 60), options: drawOpts, attributes: subAttrs, context: nil)
        }
        return image.jpegData(compressionQuality: 0.88)
    }

    // MARK: - Language & Text Helpers

    private static func deriveTitleForPastedText(explicitTitle: String?, content: String) -> String {
        if let explicit = explicitTitle?.trimmedNonEmpty { return explicit }
        for line in content.components(separatedBy: .newlines) {
            if let cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression).trimmedNonEmpty {
                return cleaned.count > 48 ? String(cleaned.prefix(48)) + "…" : cleaned
            }
        }
        return "web_import_default_pasted_title".localized
    }

    private static func cjkScalarCount(in text: String) -> Int {
        text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
    }

    private static func detectLanguage(from text: String) -> String {
        cjkScalarCount(in: text) > 15 ? "zh-Hans" : "en"
    }

    private static func countContentUnits(in text: String) -> Int {
        let cjk = cjkScalarCount(in: text)
        return cjk > 20 ? cjk : text.split { $0.isWhitespace || $0.isNewline }.count
    }
}
