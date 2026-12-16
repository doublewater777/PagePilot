//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CoreText
import ReadiumNavigator
import ReadiumShared
import SwiftUI

/// Song, Kai and round type belong to iOS, but an app has to ask Apple for them first, and web pages never see them.
/// So each becomes a file of its own with the characters books use, and the pages of the reader load that file.
@MainActor
final class BookFonts: ObservableObject {
    static let shared = BookFonts()

    /// Regular and bold. None on the Mac, where web pages find these fonts by themselves.
    nonisolated static let faces: [FontFamily: [String]] = PagePilotReaderHost.isMac ? [:] : [
        .songti: ["STSongti-SC-Regular", "STSongti-SC-Bold"],
        .kaiti: ["STKaitiSC-Regular", "STKaitiSC-Bold"],
        .yuanti: ["STYuanti-SC-Regular", "STYuanti-SC-Bold"],
    ]

    @Published private(set) var arriving: Set<FontFamily> = []
    private var inFlightTasks: [FontFamily: Task<Void, Error>] = [:]

    func needsDownload(_ family: FontFamily?) -> Bool {
        let faces = family.flatMap { Self.faces[$0] } ?? []
        return faces.contains { !FileManager.default.fileExists(atPath: Self.file($0).path) }
    }

    /// A page asks for the file only when its text is set in this font.
    nonisolated static func pageFaces(_ family: FontFamily) -> [CSSFontFace] {
        zip(faces[family] ?? [], [CSSStandardFontWeight.normal, .bold]).compactMap { face, weight in
            FileURL(url: file(face)).map { CSSFontFace(file: $0, style: .normal, weight: .standard(weight)) }
        }
    }

    func specimen(_ family: FontFamily, size: CGFloat) -> Font? {
        guard let face = Self.faces[family]?.first,
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(Self.file(face) as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first else { return nil }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    func fetch(_ family: FontFamily) async throws {
        guard let faces = Self.faces[family], needsDownload(family) else { return }
        if let existingTask = inFlightTasks[family] {
            try await existingTask.value
            return
        }
        arriving.insert(family)
        let task = Task { @MainActor in
            defer {
                arriving.remove(family)
                inFlightTasks.removeValue(forKey: family)
            }
            try await Self.download(faces)
            try await Task.detached(priority: .userInitiated) {
                for face in faces {
                    let font = CTFontCreateWithName(face as CFString, 16, nil)
                    guard CTFontCopyPostScriptName(font) as String == face else { throw CocoaError(.fileNoSuchFile) }
                    var file = Self.file(face)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Self.pageCopy(of: font).write(to: file, options: .atomic)
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try file.setResourceValues(values)
                }
            }.value
        }
        inFlightTasks[family] = task
        try await task.value
    }

    private nonisolated static func file(_ face: String) -> URL {
        URL.applicationSupportDirectory.appending(path: "BookFonts/\(face).ttf")
    }

    private nonisolated static func download(_ faces: [String]) async throws {
        let descriptors = faces.map { CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: $0] as CFDictionary) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var isOver = false
            CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors as CFArray, nil) { state, info in
                guard !isOver else { return false }
                if state == .didFailWithError {
                    isOver = true
                    continuation.resume(throwing: (info as NSDictionary)[kCTFontDescriptorMatchingError] as? Error ?? URLError(.unknown))
                } else if state == .didFinish {
                    isOver = true
                    continuation.resume()
                }
                return !isOver
            }
        }
    }

    /// A TrueType font with the outlines of the characters books use, a quarter of the original. Glyphs keep their numbers.
    nonisolated static func pageCopy(of font: CTFont) throws -> Data {
        func table(_ tag: String) -> Data? {
            CTFontCopyTable(font, tag.utf8.reduce(0) { $0 << 8 | CTFontTableTag($1) }, []).map { Data($0 as Data) }
        }
        guard var head = table("head"), let loca = table("loca"), let glyf = table("glyf"), let post = table("post") else {
            throw CocoaError(.fileReadCorruptFile)
        }

        // Which character has which glyph
        var groups: [(first: UInt32, last: UInt32, glyph: UInt32)] = []
        var kept: Set<Int> = [0]
        for block: ClosedRange<UInt16> in [0x20...0x33FF, 0x4E00...0x9FFF, 0xFE10...0xFE6F, 0xFF00...0xFFEF] {
            let characters = Array(block)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
            for (character, glyph) in zip(characters, glyphs) where glyph != 0 {
                kept.insert(Int(glyph))
                let character = UInt32(character), glyph = UInt32(glyph)
                if let group = groups.last, group.last + 1 == character, group.glyph + character - group.first == glyph {
                    groups[groups.count - 1].last = character
                } else {
                    groups.append((character, character, glyph))
                }
            }
        }

        let hasLongOffsets = head.number16(50) == 1
        let count = loca.count / (hasLongOffsets ? 4 : 2) - 1
        func outline(_ glyph: Int) -> Data {
            let start = hasLongOffsets ? Int(loca.number32(glyph * 4)) : Int(loca.number16(glyph * 2)) * 2
            let end = hasLongOffsets ? Int(loca.number32(glyph * 4 + 4)) : Int(loca.number16(glyph * 2 + 2)) * 2
            return glyf.subdata(in: start..<max(start, end))
        }

        // Accented letters are put together from other glyphs.
        var unseen = Array(kept)
        while let glyph = unseen.popLast() {
            let data = outline(glyph)
            guard data.count > 10, Int16(bitPattern: data.number16(0)) < 0 else { continue }
            var at = 10, flags: UInt16 = 0
            repeat {
                flags = data.number16(at)
                let part = Int(data.number16(at + 2))
                if kept.insert(part).inserted { unseen.append(part) }
                at += 4 + (flags & 0x1 != 0 ? 4 : 2) + (flags & 0x8 != 0 ? 2 : flags & 0x40 != 0 ? 4 : flags & 0x80 != 0 ? 8 : 0)
            } while flags & 0x20 != 0
        }

        var outlines = Data(), offsets = Data()
        for glyph in 0..<count {
            offsets.add(UInt32(outlines.count))
            if kept.contains(glyph) {
                outlines.append(outline(glyph))
                outlines.append(Data(count: -outlines.count & 3))
            }
        }
        offsets.add(UInt32(outlines.count))

        var map = Data()
        map.add(UInt32(1)) // version 0, one table
        map.add(UInt32(3 << 16 | 10)) // Windows, all of Unicode
        map.add(UInt32(12))
        map.add(UInt32(12 << 16)) // format 12
        for value in [16 + groups.count * 12, 0, groups.count] { map.add(UInt32(value)) }
        for group in groups { [group.first, group.last, group.glyph].forEach { map.add($0) } }

        head.replaceSubrange(8..<12, with: Data(count: 4)) // the checksum of the whole file, filled in below
        head.replaceSubrange(50..<52, with: [0, 1])
        var tables = ["head": head, "loca": offsets, "glyf": outlines, "cmap": map]
        tables["post"] = Data([0, 3, 0, 0]) + post.subdata(in: 4..<32) // without the names of the glyphs
        for tag in ["hhea", "maxp", "hmtx", "OS/2", "name", "cvt ", "fpgm", "prep", "gasp", "vhea", "vmtx"] { tables[tag] = table(tag) }

        var file = Data(), body = Data()
        let power = tables.count.bitWidth - tables.count.leadingZeroBitCount - 1
        file.add(UInt32(0x10000))
        file.add(UInt32(tables.count << 16 | 16 << power))
        file.add(UInt32(power << 16 | (tables.count * 16 - 16 << power)))
        var headAt = 0
        for (tag, data) in tables.sorted(by: { $0.key < $1.key }) {
            let start = 12 + tables.count * 16 + body.count
            if tag == "head" { headAt = start }
            file.append(contentsOf: tag.utf8)
            [data.checksum, UInt32(start), UInt32(data.count)].forEach { file.add($0) }
            body.append(data)
            body.append(Data(count: -body.count & 3))
        }
        file.append(body)
        var adjustment = Data()
        adjustment.add(0xB1B0_AFBA &- file.checksum)
        file.replaceSubrange(headAt + 8..<headAt + 12, with: adjustment)
        return file
    }
}

/// Font files store their numbers with the large end first.
private extension Data {
    func number16(_ at: Int) -> UInt16 { UInt16(self[at]) << 8 | UInt16(self[at + 1]) }
    func number32(_ at: Int) -> UInt32 { UInt32(number16(at)) << 16 | UInt32(number16(at + 2)) }
    mutating func add(_ number: UInt32) { Swift.withUnsafeBytes(of: number.bigEndian) { append(contentsOf: $0) } }

    var checksum: UInt32 {
        (self + Data(count: -count & 3)).withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 4).reduce(0) {
                $0 &+ UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: $1, as: UInt32.self))
            }
        }
    }
}
