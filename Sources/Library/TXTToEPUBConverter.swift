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

// MARK: - MOBI / AZW3 / PRC to EPUB Converter

/// Pure-Swift DRM-free MOBI / AZW / AZW3 / PRC parser & EPUB 3 converter.
/// Parses PalmDB records, decompresses PalmDOC (LZ77) & uncompressed streams,
/// extracts MOBI/EXTH metadata, strips Kindle markup, splits chapters, and packages via `MinimalEPUBPackager`.
final class MOBIToEPUBConverter {
    static let supportedExtensions: Set<String> = ["mobi", "azw", "azw3", "prc"]

    static func isMOBIFileExtension(_ ext: String) -> Bool {
        supportedExtensions.contains(ext.lowercased())
    }

    enum ConversionError: LocalizedError, UserErrorConvertible {
        case invalidHeader
        case drmProtected
        case unsupportedCompression(UInt16)
        case emptyContent
        case fileTooLarge
        case invalidOutputURL
        case epubCreationFailed(Error)

        var errorDescription: String? {
            switch self {
            case .invalidHeader:
                return NSLocalizedString("mobi_error_invalid", comment: "")
            case .drmProtected:
                return NSLocalizedString("mobi_error_drm", comment: "")
            case .unsupportedCompression:
                return NSLocalizedString("mobi_error_compression", comment: "")
            case .emptyContent:
                return NSLocalizedString("mobi_error_empty", comment: "")
            case .fileTooLarge:
                return NSLocalizedString("mobi_error_invalid", comment: "")
            case .invalidOutputURL:
                return NSLocalizedString("txt_error_invalid_output", comment: "")
            case .epubCreationFailed(let err):
                return err.localizedDescription
            }
        }

        func userError() -> UserError {
            UserError(cause: self) { errorDescription ?? NSLocalizedString("mobi_error_invalid", comment: "") }
        }
    }

    private static let maxFileBytes = 50 * 1024 * 1024

    static func contentIdentifier(for sourceURL: URL) throws -> String {
        if let size = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > maxFileBytes {
            throw ConversionError.fileTooLarge
        }
        return "urn:pagepilot:mobi:\(MinimalEPUBPackager.sha256Hex(try Data(contentsOf: sourceURL)))"
    }

    static func convert(from sourceURL: URL, identifier: String? = nil) async throws -> URL {
        if let size = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > maxFileBytes {
            throw ConversionError.fileTooLarge
        }
        let data = try Data(contentsOf: sourceURL)
        let parsed = try parseMOBI(data: data, fallbackTitle: sourceURL.deletingPathExtension().lastPathComponent)
        let resolvedID = identifier ?? "urn:pagepilot:mobi:\(MinimalEPUBPackager.sha256Hex(data))"

        let chapters = splitHTMLOrTextIntoChapters(raw: parsed.rawText, fallbackTitle: parsed.title).map {
            MinimalEPUBPackager.Chapter(
                title: $0.title,
                bodyHTML: buildChapterHTML(title: $0.title, paragraphs: $0.paragraphs)
            )
        }

        do {
            return try await MinimalEPUBPackager.package(
                title: parsed.title,
                language: parsed.language,
                chapters: chapters,
                identifier: resolvedID,
                author: parsed.author
            )
        } catch let error as MinimalEPUBPackager.PackagerError {
            throw ConversionError.epubCreationFailed(error.underlyingError)
        } catch {
            throw ConversionError.epubCreationFailed(error)
        }
    }

    // MARK: - PalmDB & MOBI Binary Parsing

    struct ParsedMOBI {
        let title: String
        let author: String?
        let language: String
        let rawText: String
    }

    static func parseMOBI(data: Data, fallbackTitle: String) throws -> ParsedMOBI {
        guard data.count >= 78 else { throw ConversionError.invalidHeader }
        let recordCount = Int(readUInt16BE(data, at: 76))
        guard recordCount >= 2, data.count >= 78 + recordCount * 8 else {
            throw ConversionError.invalidHeader
        }

        var offsets: [Int] = []
        offsets.reserveCapacity(recordCount + 1)
        for i in 0..<recordCount {
            offsets.append(Int(readUInt32BE(data, at: 78 + i * 8)))
        }
        offsets.append(data.count)

        let rec0Start = offsets[0]
        let rec0End = min(offsets[1], data.count)
        guard rec0Start < rec0End, rec0End - rec0Start >= 16 else {
            throw ConversionError.invalidHeader
        }
        let rec0 = data.subdata(in: rec0Start..<rec0End)

        let compression = readUInt16BE(rec0, at: 0)
        let textRecordCount = Int(readUInt16BE(rec0, at: 8))
        let encryption = readUInt16BE(rec0, at: 12)

        if encryption != 0 {
            throw ConversionError.drmProtected
        }
        guard compression == 1 || compression == 2 else {
            throw ConversionError.unsupportedCompression(compression)
        }

        var title = fallbackTitle
        var author: String? = nil
        var encoding: String.Encoding = .utf8
        var extraDataFlags: UInt32 = 0

        if rec0.count >= 132, String(data: rec0.subdata(in: 16..<20), encoding: .ascii) == "MOBI" {
            let textEncodingCode = readUInt32BE(rec0, at: 28)
            encoding = (textEncodingCode == 1252) ? .windowsCP1252 : .utf8

            let fullNameOffset = Int(readUInt32BE(rec0, at: 84))
            let fullNameLength = Int(readUInt32BE(rec0, at: 88))
            if fullNameOffset > 0, fullNameLength > 0, fullNameOffset + fullNameLength <= rec0.count {
                if let name = String(data: rec0.subdata(in: fullNameOffset..<(fullNameOffset + fullNameLength)), encoding: encoding)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    title = name
                }
            }

            let headerLength = Int(readUInt32BE(rec0, at: 20))
            if headerLength >= 228, rec0.count >= 244 {
                extraDataFlags = readUInt32BE(rec0, at: 240)
            }

            let exthFlags = readUInt32BE(rec0, at: 128)
            if (exthFlags & 0x40) != 0 {
                let exthStart = 16 + headerLength
                if exthStart + 12 <= rec0.count,
                   String(data: rec0.subdata(in: exthStart..<(exthStart + 4)), encoding: .ascii) == "EXTH" {
                    let exthCount = Int(readUInt32BE(rec0, at: exthStart + 8))
                    var cursor = exthStart + 12
                    for _ in 0..<min(exthCount, 128) {
                        guard cursor + 8 <= rec0.count else { break }
                        let recType = readUInt32BE(rec0, at: cursor)
                        let recLen = Int(readUInt32BE(rec0, at: cursor + 4))
                        guard recLen >= 8, cursor + recLen <= rec0.count else { break }
                        let valueData = rec0.subdata(in: (cursor + 8)..<(cursor + recLen))
                        if recType == 100, let a = String(data: valueData, encoding: encoding)?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
                            author = a
                        } else if recType == 503, let t = String(data: valueData, encoding: encoding)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                            title = t
                        }
                        cursor += recLen
                    }
                }
            }
        }

        guard textRecordCount >= 1 else { throw ConversionError.emptyContent }
        var combined = Data()
        let maxTextIdx = min(textRecordCount, recordCount - 1)
        for idx in 1...maxTextIdx {
            let start = offsets[idx]
            let end = min(offsets[idx + 1], data.count)
            guard start < end else { continue }
            var slice = data.subdata(in: start..<end)
            if extraDataFlags != 0 {
                slice = trimTrailingExtraBytes(slice, flags: extraDataFlags)
            }
            if compression == 2 {
                combined.append(decompressPalmDOC(slice))
            } else {
                combined.append(slice)
            }
        }

        let decoded: String = {
            if let s = String(data: combined, encoding: encoding) { return s }
            if encoding == .utf8 {
                return String(decoding: combined, as: UTF8.self)
            }
            return String(data: combined, encoding: .utf8)
                ?? String(data: combined, encoding: .windowsCP1252)
                ?? ""
        }()
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ConversionError.emptyContent }

        let strippedSample = trimmed.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let hasCJK = strippedSample.unicodeScalars.prefix(2000).contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        return ParsedMOBI(title: title, author: author, language: hasCJK ? "zh" : "en", rawText: trimmed)
    }

    static func decompressPalmDOC(_ input: Data) -> Data {
        var out = Data()
        out.reserveCapacity(input.count * 2)
        let bytes = [UInt8](input)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            i += 1
            if b == 0 {
                out.append(0)
            } else if b >= 1 && b <= 8 {
                let count = min(Int(b), bytes.count - i)
                if count > 0 {
                    out.append(contentsOf: bytes[i..<(i + count)])
                    i += count
                }
            } else if b <= 0x7F {
                out.append(b)
            } else if b >= 0xC0 {
                out.append(0x20)
                out.append(b ^ 0x80)
            } else {
                guard i < bytes.count else { break }
                let b2 = bytes[i]
                i += 1
                let pair = (UInt16(b) << 8) | UInt16(b2)
                let distance = Int((pair >> 3) & 0x07FF)
                let length = Int(pair & 0x0007) + 3
                guard distance > 0, distance <= out.count else { continue }
                for _ in 0..<length {
                    let srcIdx = out.count - distance
                    if srcIdx >= 0 && srcIdx < out.count {
                        out.append(out[srcIdx])
                    }
                }
            }
        }
        return out
    }

    private static func trimTrailingExtraBytes(_ record: Data, flags: UInt32) -> Data {
        var end = record.count
        var f = flags >> 1
        while f != 0 && end > 0 {
            if (f & 1) != 0 {
                let size = readTrailingVarInt(record, end: end)
                if size > 0 && size <= end {
                    end -= size
                }
            }
            f >>= 1
        }
        if (flags & 1) != 0, end > 0 {
            let overlap = Int(record[end - 1] & 0x03) + 1
            if overlap <= end {
                end -= overlap
            }
        }
        return end < record.count ? record.subdata(in: 0..<end) : record
    }

    private static func readTrailingVarInt(_ data: Data, end: Int) -> Int {
        var value = 0
        var shift = 0
        var idx = end - 1
        while idx >= 0 && shift < 28 {
            let byte = Int(data[idx])
            value |= (byte & 0x7F) << shift
            if (byte & 0x80) != 0 { break }
            shift += 7
            idx -= 1
        }
        return value
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    // MARK: - Clean HTML Extraction & Chapter Splitting

    private static func stripHTMLToParagraphs(_ raw: String) -> [String] {
        var text = raw
        let blockTags = ["</p>", "<p[^>]*>", "<br\\s*/?>", "</div>", "</h1>", "</h2>", "</h3>", "</h4>", "<mbp:pagebreak\\s*/?>"]
        for pattern in blockTags {
            text = text.replacingOccurrences(of: pattern, with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")

        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func splitHTMLOrTextIntoChapters(raw: String, fallbackTitle: String) -> [(title: String, paragraphs: [String])] {
        let paragraphs = stripHTMLToParagraphs(raw)
        guard !paragraphs.isEmpty else { return [(fallbackTitle, [raw])] }

        let chapterRegexes: [NSRegularExpression] = [
            #"^第[零一二三四五六七八九十百千万\d]+[章节回卷集部篇].*"#,
            #"^[Cc][Hh][Aa][Pp][Tt][Ee][Rr]\s+[\dIVXLCDMivxlcdm]+.*"#,
            #"^(Part|Book|Volume)\s+[\dIVXLCDMivxlcdm]+.*"#,
        ].compactMap { try? NSRegularExpression(pattern: $0) }

        var boundaries: [(index: Int, title: String)] = []
        for (idx, para) in paragraphs.enumerated() where para.count <= 80 {
            let range = NSRange(para.startIndex..., in: para)
            if chapterRegexes.contains(where: { $0.firstMatch(in: para, range: range) != nil }) {
                boundaries.append((idx, para))
            }
        }

        if boundaries.count >= 2 {
            var chapters: [(title: String, paragraphs: [String])] = []
            if boundaries[0].index > 0 {
                chapters.append((fallbackTitle, Array(paragraphs[0..<boundaries[0].index])))
            }
            for i in boundaries.indices {
                let start = boundaries[i].index + 1
                let end = i + 1 < boundaries.count ? boundaries[i + 1].index : paragraphs.count
                let slice = start < end ? Array(paragraphs[start..<end]) : []
                chapters.append((boundaries[i].title, slice))
            }
            return chapters
        }

        let chunkSize = 40
        var chapters: [(title: String, paragraphs: [String])] = []
        var offset = 0
        var part = 1
        while offset < paragraphs.count {
            let end = min(offset + chunkSize, paragraphs.count)
            let label = paragraphs.count <= chunkSize ? fallbackTitle : "\(fallbackTitle) · \(part)"
            chapters.append((label, Array(paragraphs[offset..<end])))
            offset = end
            part += 1
        }
        return chapters
    }

    private static func buildChapterHTML(title: String, paragraphs: [String]) -> String {
        let body = paragraphs
            .map { "<p>\($0.xmlEscaped)</p>" }
            .joined(separator: "\n    ")
        return "<h1>\(title.xmlEscaped)</h1>\n    \(body)"
    }
}
