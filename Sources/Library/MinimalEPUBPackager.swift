//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CryptoKit
import Foundation
import ReadiumShared
import ReadiumZIPFoundation

/// Builds a minimal EPUB 3 package from pre-rendered XHTML chapter bodies.
/// Shared by TXT, Markdown, and Web Article converters.
enum MinimalEPUBPackager {

    struct Chapter {
        let title: String
        /// Safe XHTML fragment for the chapter body (not re-escaped).
        let bodyHTML: String
    }

    struct EmbeddedResource {
        /// Relative path inside `OEBPS/`, e.g. `"images/img_001.jpg"`.
        let href: String
        let mediaType: String
        let data: Data
    }

    enum PackagerError: Error {
        case epubCreationFailed(Error)

        var underlyingError: Error {
            switch self { case .epubCreationFailed(let error): return error }
        }
    }

    /// Creates a temporary `.epub` and returns its file URL.
    static func package(
        title: String,
        language: String,
        chapters: [Chapter],
        identifier: String? = nil,
        coverJPEGData: Data? = nil,
        author: String? = nil,
        embeddedResources: [EmbeddedResource] = []
    ) async throws -> URL {
        let fm = FileManager.default
        let epubDir = Paths.makeTemporaryURL().url
        defer { try? fm.removeItem(at: epubDir) }

        let metaInf = epubDir.appendingPathComponent("META-INF")
        let oebps = epubDir.appendingPathComponent("OEBPS")
        try fm.createDirectory(at: metaInf, withIntermediateDirectories: true)
        try fm.createDirectory(at: oebps, withIntermediateDirectories: true)

        try "application/epub+zip".write(to: epubDir.appendingPathComponent("mimetype"), atomically: true, encoding: .utf8)
        try containerXML.write(to: metaInf.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)

        if let coverJPEGData {
            try coverJPEGData.write(to: oebps.appendingPathComponent("cover.jpg"), options: .atomic)
        }
        for resource in embeddedResources {
            let dest = oebps.appendingPathComponent(resource.href)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try resource.data.write(to: dest, options: .atomic)
        }

        let opf = buildOPF(
            title: title, language: language, chapters: chapters,
            identifier: identifier, hasCover: coverJPEGData != nil,
            author: author, embeddedResources: embeddedResources
        )
        try opf.write(to: oebps.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        try buildTOC(title: title, chapters: chapters).write(to: oebps.appendingPathComponent("toc.xhtml"), atomically: true, encoding: .utf8)
        try styleCSS.write(to: oebps.appendingPathComponent("style.css"), atomically: true, encoding: .utf8)

        for (index, chapter) in chapters.enumerated() {
            let filename = "chapter\(String(format: "%03d", index + 1)).xhtml"
            try buildChapterXHTML(chapter: chapter).write(to: oebps.appendingPathComponent(filename), atomically: true, encoding: .utf8)
        }

        let epubURL = epubDir.appendingPathExtension("epub")
        do {
            try await zipDirectory(at: epubDir, to: epubURL)
        } catch {
            try? fm.removeItem(at: epubURL)
            throw error
        }
        return epubURL
    }

    // MARK: - Shared Converter Utilities

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func cfEncoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    // MARK: - Templates

    private static let containerXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
      <rootfiles>
        <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
      </rootfiles>
    </container>
    """

    /// Builds the package OPF document. Internal for unit tests.
    static func buildOPF(
        title: String,
        language: String,
        chapters: [Chapter],
        identifier: String? = nil,
        hasCover: Bool = false,
        author: String? = nil,
        embeddedResources: [EmbeddedResource] = []
    ) -> String {
        let resolvedID = identifier?.isEmpty == false ? identifier! : "urn:uuid:\(UUID().uuidString)"
        let resolvedAuthor = author?.trimmedNonEmpty ?? "Unknown"

        var manifest = [
            #"<item id="toc" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,
            #"<item id="style" href="style.css" media-type="text/css"/>"#,
        ]
        if hasCover {
            manifest.append(#"<item id="cover-image" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>"#)
        }
        for (i, res) in embeddedResources.enumerated() {
            let id = String(format: "res%03d", i + 1)
            manifest.append(#"<item id="\#(id)" href="\#(res.href.xmlEscaped)" media-type="\#(res.mediaType.xmlEscaped)"/>"#)
        }

        var spine: [String] = []
        for i in chapters.indices {
            let id = String(format: "chapter%03d", i + 1)
            manifest.append(#"<item id="\#(id)" href="\#(id).xhtml" media-type="application/xhtml+xml"/>"#)
            spine.append(#"<itemref idref="\#(id)"/>"#)
        }

        let coverMeta = hasCover ? "\n        <meta name=\"cover\" content=\"cover-image\"/>" : ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">\(resolvedID.xmlEscaped)</dc:identifier>
            <dc:title>\(title.xmlEscaped)</dc:title>
            <dc:language>\(language.xmlEscaped)</dc:language>
            <dc:creator>\(resolvedAuthor.xmlEscaped)</dc:creator>
            <meta property="dcterms:modified">1970-01-01T00:00:00Z</meta>\(coverMeta)
          </metadata>
          <manifest>
            \(manifest.joined(separator: "\n    "))
          </manifest>
          <spine>
            \(spine.joined(separator: "\n    "))
          </spine>
        </package>
        """
    }

    private static func buildTOC(title: String, chapters: [Chapter]) -> String {
        let navItems = chapters.enumerated().map { index, chapter in
            let href = String(format: "chapter%03d.xhtml", index + 1)
            return "        <li><a href=\"\(href)\">\(chapter.title.xmlEscaped)</a></li>"
        }.joined(separator: "\n")

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>\(title.xmlEscaped)</title></head>
        <body>
          <nav epub:type="toc">
            <h1>\(title.xmlEscaped)</h1>
            <ol>
        \(navItems)
            </ol>
          </nav>
        </body>
        </html>
        """
    }

    private static func buildChapterXHTML(chapter: Chapter) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head>
          <title>\(chapter.title.xmlEscaped)</title>
          <link rel="stylesheet" type="text/css" href="style.css"/>
        </head>
        <body><div class="chapter-content">\(chapter.bodyHTML)</div></body>
        </html>
        """
    }

    private static let styleCSS = """
    body { font-family: -apple-system, "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", sans-serif; line-height: 1.8; padding: 1em; }
    h1, h2, h3, h4, h5, h6 { margin: 1em 0 0.5em; line-height: 1.3; }
    h1 { font-size: 1.4em; text-align: center; }
    h2 { font-size: 1.25em; }
    h3 { font-size: 1.1em; }
    p { text-indent: 2em; margin: 0.5em 0; }
    .chapter-content { text-align: justify; }
    ul, ol { margin: 0.5em 0; padding-left: 1.5em; }
    li { margin: 0.25em 0; }
    blockquote { margin: 0.75em 0; padding-left: 1em; border-left: 3px solid #ccc; color: #555; }
    pre { font-family: ui-monospace, Menlo, monospace; font-size: 0.9em; background: #f5f5f5; padding: 0.75em; overflow-x: auto; white-space: pre-wrap; }
    code { font-family: ui-monospace, Menlo, monospace; font-size: 0.9em; }
    table { border-collapse: collapse; width: 100%; margin: 0.75em 0; }
    th, td { border: 1px solid #ddd; padding: 0.4em 0.6em; }
    hr { border: none; border-top: 1px solid #ccc; margin: 1.5em 0; }
    a { color: #007aff; }
    img { max-width: 100%; height: auto; display: block; margin: 1em auto; border-radius: 6px; }
    figure { margin: 1em 0; text-align: center; }
    figcaption { font-size: 0.85em; color: #666; margin-top: 0.4em; }
    .article-meta { font-size: 0.88em; color: #666; text-align: center; text-indent: 0; margin: 0.3em 0 1.4em; }
    .article-source { font-size: 0.85em; color: #666; text-indent: 0; margin-top: 2em; word-break: break-all; }
    """

    // MARK: - ZIP

    /// Packs `sourceURL` contents at the ZIP root; stores `mimetype` first uncompressed per EPUB OCF.
    private static func zipDirectory(at sourceURL: URL, to destinationURL: URL) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        do {
            let archive = try await Archive(url: destinationURL, accessMode: .create)
            try await archive.addEntry(with: "mimetype", relativeTo: sourceURL, compressionMethod: .none)

            let keys: Set<URLResourceKey> = [.isRegularFileKey]
            guard let enumerator = fm.enumerator(at: sourceURL, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else {
                throw PackagerError.epubCreationFailed(
                    NSError(domain: "MinimalEPUBPackager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not enumerate EPUB staging directory"])
                )
            }

            let basePath = sourceURL.standardizedFileURL.path + "/"
            var relativePaths: [String] = []
            while let fileURL = enumerator.nextObject() as? URL {
                guard (try fileURL.resourceValues(forKeys: keys)).isRegularFile == true else { continue }
                let full = fileURL.standardizedFileURL.path
                let relative = full.hasPrefix(basePath) ? String(full.dropFirst(basePath.count)) : fileURL.lastPathComponent
                if relative != "mimetype", !relative.isEmpty {
                    relativePaths.append(relative)
                }
            }

            for path in relativePaths.sorted() {
                try await archive.addEntry(with: path, relativeTo: sourceURL, compressionMethod: .deflate)
            }
        } catch let error as PackagerError {
            throw error
        } catch {
            throw PackagerError.epubCreationFailed(error)
        }
    }
}

// MARK: - String Helpers

extension String {
    var xmlEscaped: String {
        replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
