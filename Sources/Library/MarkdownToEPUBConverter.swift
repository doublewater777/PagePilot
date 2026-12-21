//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import Ink
import SwiftSoup

/// Converts a Markdown (.md / .markdown) file into a minimal EPUB 3 package.
final class MarkdownToEPUBConverter {

    /// Soft ceiling for Markdown sources (50 MiB). Checked via attributes first.
    static let maxMarkdownBytes: Int64 = 50 * 1024 * 1024

    enum ConversionError: LocalizedError, Equatable {
        case unsupportedExtension
        case cannotReadFile
        case invalidUTF8
        case fileTooLarge
        case sanitizationFailed
        case epubCreationFailed(String)
        case invalidOutputURL

        var errorDescription: String? {
            switch self {
            case .unsupportedExtension: return "markdown_error_unsupported_extension".localized
            case .cannotReadFile: return "markdown_error_cannot_read".localized
            case .invalidUTF8: return "markdown_error_encoding".localized
            case .fileTooLarge: return "markdown_error_file_too_large".localized
            case .sanitizationFailed: return "markdown_error_sanitization".localized
            case .epubCreationFailed(let detail): return "markdown_error_conversion".localized(detail)
            case .invalidOutputURL: return "markdown_error_invalid_output".localized
            }
        }
    }

    // MARK: - Public

    static func isMarkdownFileExtension(_ pathExtension: String) -> Bool {
        let ext = pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    static func contentIdentifier(for sourceURL: URL) throws -> String {
        "urn:pagepilot:md:\(MinimalEPUBPackager.sha256Hex(try readSource(at: sourceURL)))"
    }

    static func convert(from sourceURL: URL, identifier: String? = nil) async throws -> URL {
        guard isMarkdownFileExtension(sourceURL.pathExtension) else {
            throw ConversionError.unsupportedExtension
        }
        let data = try readSource(at: sourceURL)
        guard let markdown = String(data: data, encoding: .utf8) else {
            throw ConversionError.invalidUTF8
        }

        let title = deriveTitle(from: markdown, filename: sourceURL.deletingPathExtension().lastPathComponent)
        let bodyHTML = try renderAndSanitize(markdown)
        let resolvedID = identifier ?? "urn:pagepilot:md:\(MinimalEPUBPackager.sha256Hex(data))"

        do {
            return try await MinimalEPUBPackager.package(
                title: title,
                language: deriveLanguage(from: markdown),
                chapters: [.init(title: title, bodyHTML: bodyHTML)],
                identifier: resolvedID
            )
        } catch let error as MinimalEPUBPackager.PackagerError {
            throw ConversionError.epubCreationFailed(error.underlyingError.localizedDescription)
        } catch {
            throw ConversionError.epubCreationFailed(error.localizedDescription)
        }
    }

    private static func readSource(at sourceURL: URL) throws -> Data {
        if let size = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path))?[.size] as? NSNumber,
           size.int64Value > maxMarkdownBytes {
            throw ConversionError.fileTooLarge
        }
        let data: Data
        do { data = try Data(contentsOf: sourceURL) } catch { throw ConversionError.cannotReadFile }
        guard !data.isEmpty else { throw ConversionError.cannotReadFile }
        if data.count > maxMarkdownBytes { throw ConversionError.fileTooLarge }
        return data
    }

    // MARK: - Title & Language

    /// Title order: front matter `title` → first H1 → filename.
    static func deriveTitle(from markdown: String, filename: String) -> String {
        frontMatterFields(in: markdown)["title"]?.trimmedNonEmpty
            ?? firstH1(in: markdownBody(markdown))?.trimmedNonEmpty
            ?? filename
    }

    /// Language order: front matter `lang`, then `language`, then locale code, then `und`.
    static func deriveLanguage(
        from markdown: String,
        localeLanguageCode: String? = Locale.current.language.languageCode?.identifier
    ) -> String {
        let fields = frontMatterFields(in: markdown)
        let candidates = [fields["lang"], fields["language"], localeLanguageCode]
        return candidates.compactMap { $0.flatMap(normalizedLanguageTag) }.first ?? "und"
    }

    // MARK: - Render + Sanitize

    static func renderAndSanitize(_ markdown: String) throws -> String {
        try sanitizeHTML(MarkdownParser().html(from: markdownBody(markdown)))
    }

    /// Strips unsafe tags/attributes/schemes, replaces images with alt placeholders, emits XHTML.
    static func sanitizeHTML(_ html: String) throws -> String {
        do {
            let withPlaceholders = try replaceImagesWithPlaceholders(in: html)
            guard let cleaned = try clean(withPlaceholders, "", readingSafelist(), xhtmlOutputSettings) else {
                throw ConversionError.sanitizationFailed
            }
            return try scrubUnsafeAnchorHrefs(in: cleaned)
        } catch let error as ConversionError {
            throw error
        } catch {
            throw ConversionError.sanitizationFailed
        }
    }

    // MARK: - Front Matter & Headings

    private static let frontMatterTriggerKeys: Set<String> = ["title", "lang", "language"]

    static func frontMatterFields(in markdown: String) -> [String: String] {
        parseFrontMatter(markdown)?.fields ?? [:]
    }

    static func markdownBody(_ markdown: String) -> String {
        guard let parsed = parseFrontMatter(markdown) else { return markdown }
        return String(markdown[parsed.range.upperBound...])
    }

    private static func parseFrontMatter(_ markdown: String) -> (fields: [String: String], range: Range<String.Index>)? {
        guard markdown.hasPrefix("---") else { return nil }
        var cursor = markdown.index(markdown.startIndex, offsetBy: 3)
        guard cursor < markdown.endIndex else { return nil }
        if markdown[cursor] == "\r" { cursor = markdown.index(after: cursor) }
        guard cursor < markdown.endIndex, markdown[cursor] == "\n" else { return nil }
        cursor = markdown.index(after: cursor)

        guard let closeRange = markdown.range(of: #"\n---[ \t]*(\r?\n|$)"#, options: .regularExpression, range: cursor..<markdown.endIndex) else {
            return nil
        }
        let fields = parseSimpleYAMLFields(String(markdown[cursor..<closeRange.lowerBound]))
        guard fields.keys.contains(where: frontMatterTriggerKeys.contains) else { return nil }
        return (fields, markdown.startIndex..<closeRange.upperBound)
    }

    private static func parseSimpleYAMLFields(_ block: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in block.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty, key.range(of: #"^[A-Za-z_][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil else { continue }

            var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            fields[key] = value
        }
        return fields
    }

    /// First ATX (`# `) or Setext H1 outside fenced code blocks.
    static func firstH1(in markdown: String) -> String? {
        let lines = markdown.components(separatedBy: .newlines)
        var fenceMarker: Character?

        for index in lines.indices {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"), let marker = trimmed.first {
                if fenceMarker == nil { fenceMarker = marker }
                else if fenceMarker == marker { fenceMarker = nil }
                continue
            }
            guard fenceMarker == nil else { continue }

            if trimmed.hasPrefix("#") {
                let rest = trimmed.drop(while: { $0 == "#" })
                if trimmed.count - rest.count == 1, rest.first?.isWhitespace == true {
                    var title = String(rest).trimmingCharacters(in: .whitespaces)
                    if let close = title.range(of: #"\s+#+\s*$"#, options: .regularExpression) {
                        title = String(title[..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
                    }
                    if !title.isEmpty { return title }
                }
                continue
            }

            if !trimmed.isEmpty, index + 1 < lines.count,
               lines[index + 1].trimmingCharacters(in: .whitespaces).range(of: #"^={3,}\s*$"#, options: .regularExpression) != nil {
                return trimmed
            }
        }
        return nil
    }

    private static func normalizedLanguageTag(_ raw: String) -> String? {
        guard let trimmed = raw.trimmedNonEmpty,
              trimmed.range(of: #"^[A-Za-z]{1,8}(-[A-Za-z0-9]{1,8})*$"#, options: .regularExpression) != nil else {
            return nil
        }
        return trimmed
    }

    // MARK: - XHTML Sanitization Helpers

    private static var xhtmlOutputSettings: OutputSettings {
        OutputSettings().syntax(syntax: .xml).prettyPrint(pretty: false).escapeMode(.xhtml)
    }

    private static func replaceImagesWithPlaceholders(in html: String) throws -> String {
        let document = try SwiftSoup.parseBodyFragment(html)
        guard let body = document.body() else { return html }
        for img in try body.select("img").array() {
            let alt = (try? img.attr("alt"))?.trimmedNonEmpty
            try img.replaceWith(TextNode(alt.map { "[Image: \($0)]" } ?? "[Image]", nil))
        }
        return try body.html()
    }

    private static func scrubUnsafeAnchorHrefs(in html: String) throws -> String {
        let document = try SwiftSoup.parseBodyFragment(html)
        guard let body = document.body() else { return html }
        for anchor in try body.select("a").array() where anchor.hasAttr("href") {
            if !isAllowedHref(try anchor.attr("href")) {
                try anchor.removeAttr("href")
            }
        }
        document.outputSettings(xhtmlOutputSettings)
        return try body.html()
    }

    /// Allowed schemes only: http, https, mailto (case-insensitive; ignores whitespace/controls).
    static func isAllowedHref(_ href: String) -> Bool {
        let compacted = String(href.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && $0.value >= 0x20 && $0.value != 0x7F
        }.map(Character.init)).lowercased()
        return compacted.hasPrefix("http://") || compacted.hasPrefix("https://") || compacted.hasPrefix("mailto:")
    }

    private static func readingSafelist() -> Whitelist {
        let list = Whitelist.none()
        _ = try? list
            .addTags(
                "a", "b", "blockquote", "br", "caption", "cite", "code", "col", "colgroup",
                "dd", "del", "div", "dl", "dt", "em", "h1", "h2", "h3", "h4", "h5", "h6",
                "hr", "i", "li", "ol", "p", "pre", "q", "s", "small", "span", "strong",
                "sub", "sup", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "u", "ul"
            )
            .addAttributes("a", "href", "title")
            .addAttributes("th", "colspan", "rowspan", "scope", "align")
            .addAttributes("td", "colspan", "rowspan", "align")
            .addAttributes("col", "span")
            .addAttributes("colgroup", "span")
            .addProtocols("a", "href", "http", "https", "mailto")
        return list
    }
}
