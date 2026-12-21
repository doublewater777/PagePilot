//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared

/// Converts a plain text (.txt) file into a minimal EPUB 3 package with
/// encoding detection, CJK/English chapter splitting, and content-derived IDs.
final class TXTToEPUBConverter {

    enum ConversionError: LocalizedError {
        case cannotReadFile
        case cannotDetectEncoding
        case epubCreationFailed(Error)
        case invalidOutputURL

        var errorDescription: String? {
            switch self {
            case .cannotReadFile: return "txt_error_cannot_read".localized
            case .cannotDetectEncoding: return "txt_error_encoding".localized
            case .epubCreationFailed(let error): return "txt_error_conversion".localized(error.localizedDescription)
            case .invalidOutputURL: return "txt_error_invalid_output".localized
            }
        }
    }

    /// Stable publication identifier for a TXT source, derived from raw file bytes.
    static func contentIdentifier(for sourceURL: URL) throws -> String {
        "urn:pagepilot:txt:\(MinimalEPUBPackager.sha256Hex(try Data(contentsOf: sourceURL)))"
    }

    /// Converts the TXT file at `sourceURL` into a temporary `.epub`.
    static func convert(from sourceURL: URL, identifier: String? = nil) async throws -> URL {
        let data = try Data(contentsOf: sourceURL)
        guard !data.isEmpty else { throw ConversionError.cannotReadFile }

        let text = try decodeText(data: data, url: sourceURL)
        let title = sourceURL.deletingPathExtension().lastPathComponent
        let chapters = splitIntoChapters(text: text, fallbackTitle: title).map {
            MinimalEPUBPackager.Chapter(title: $0.title, bodyHTML: plainTextBodyHTML(title: $0.title, content: $0.content))
        }
        let resolvedID = identifier ?? "urn:pagepilot:txt:\(MinimalEPUBPackager.sha256Hex(data))"

        do {
            return try await MinimalEPUBPackager.package(
                title: title, language: "zh", chapters: chapters, identifier: resolvedID
            )
        } catch let error as MinimalEPUBPackager.PackagerError {
            throw ConversionError.epubCreationFailed(error.underlyingError)
        } catch {
            throw ConversionError.epubCreationFailed(error)
        }
    }

    // MARK: - Encoding Detection

    private static let candidateEncodings: [String.Encoding] = [
        .utf8,
        MinimalEPUBPackager.cfEncoding(.GB_18030_2000),
        MinimalEPUBPackager.cfEncoding(.GB_2312_80),
        MinimalEPUBPackager.cfEncoding(.big5),
        .unicode, .utf16LittleEndian, .utf16BigEndian, .isoLatin1, .windowsCP1252,
    ]

    private static func decodeText(data: Data, url: URL) throws -> String {
        for encoding in candidateEncodings {
            if let text = String(data: data, encoding: encoding), !text.isEmpty { return text }
        }
        var usedEncoding: String.Encoding = .utf8
        if let text = try? String(contentsOf: url, usedEncoding: &usedEncoding) { return text }
        throw ConversionError.cannotDetectEncoding
    }

    // MARK: - Chapter Splitting

    private static let chapterPatterns: [NSRegularExpression] = [
        #"^第[零一二三四五六七八九十百千万\d]+[章节回卷集部篇].*"#,
        #"^[章节卷集]\s*[零一二三四五六七八九十百千万\d].*"#,
        #"^[Cc][Hh][Aa][Pp][Tt][Ee][Rr]\s+[\dIVXLCDMivxlcdm]+.*"#,
        #"^\d{1,4}[.、：:]\s*.+"#,
        #"^[=\-]{4,}\s*$"#,
        #"^(Vol\.|Volume|Book|Part)\s+[\dIVXLCDMivxlcdm]+.*"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: .anchorsMatchLines) }

    private static func splitIntoChapters(text: String, fallbackTitle: String) -> [(title: String, content: String)] {
        let lines = text.components(separatedBy: .newlines)
        var boundaries: [(index: Int, title: String)] = []

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed.count <= 100 else { continue }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if chapterPatterns.contains(where: { $0.firstMatch(in: trimmed, range: range) != nil }) {
                boundaries.append((index, trimmed))
            }
        }

        guard boundaries.count >= 2 else {
            return splitBySize(lines: lines, fallbackTitle: fallbackTitle)
        }

        var chapters: [(title: String, content: String)] = []
        if boundaries[0].index > 0,
           let preamble = lines[0..<boundaries[0].index].joined(separator: "\n").trimmedNonEmpty {
            chapters.append(("txt_chapter_preface".localized, preamble))
        }

        for i in boundaries.indices {
            let start = boundaries[i].index + 1
            let end = i + 1 < boundaries.count ? boundaries[i + 1].index : lines.count
            let content = lines[start..<end].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !content.isEmpty || i == 0 {
                chapters.append((boundaries[i].title, content))
            }
        }
        return chapters.isEmpty ? [(fallbackTitle, text)] : chapters
    }

    private static func splitBySize(lines: [String], fallbackTitle: String, chunkSize: Int = 5000) -> [(title: String, content: String)] {
        let fullText = lines.joined(separator: "\n")
        guard fullText.count > chunkSize else { return [(fallbackTitle, fullText)] }

        var chapters: [(title: String, content: String)] = []
        var buffer = ""
        for line in lines {
            buffer += line + "\n"
            if buffer.count >= chunkSize {
                chapters.append(("txt_chapter_number".localized(chapters.count + 1), buffer.trimmingCharacters(in: .whitespacesAndNewlines)))
                buffer = ""
            }
        }
        if let remaining = buffer.trimmedNonEmpty {
            chapters.append(("txt_chapter_number".localized(chapters.count + 1), remaining))
        }
        return chapters
    }

    private static func plainTextBodyHTML(title: String, content: String) -> String {
        let paragraphs = content
            .components(separatedBy: .newlines)
            .compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.isEmpty ? nil : "<p>\(trimmed.xmlEscaped)</p>"
            }
            .joined(separator: "\n    ")
        return "<h1>\(title.xmlEscaped)</h1>\n    \(paragraphs)"
    }
}
