//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared
import UIKit

enum OnboardingSamplePublication {
    static let identifier = "urn:pagepilot:onboarding-sample:v1"
    static let initialSeedDoneKey = "pagepilot.sampleBook.initialSeedDone"
    static let migratedV3Key = "pagepilot.sampleBook.migratedV3"
    static let hasSeenOnboardingKey = "hasSeenOnboarding"

    static let legacySampleTitles: Set<String> = [
        "PagePilot 样书", "PagePilot Sample", "PagePilot-Beispiel", "Muestra de PagePilot", "Exemple PagePilot",
    ]

    static func isSampleBook(_ book: Book) -> Bool { isSampleBook(identifier: book.identifier) }
    static func isSampleBook(identifier: String?) -> Bool { identifier == Self.identifier }
    static func hasRealUserBook(in books: [Book]) -> Bool { books.contains { !isSampleBook($0) } }
    static func userBookCount(in books: [Book]) -> Int { books.filter { !isSampleBook($0) }.count }
    static var currentLocalizedTitle: String { localized("onboarding_sample_title", fallback: "A Quiet Beginning") }
    static var chapterCount: Int { chapterDefinitions.count }

    static func isLegacySampleTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || legacySampleTitles.contains(trimmed)
    }

    static func seedInitialSampleBookIfNeeded(
        books: BookRepository,
        defaults: UserDefaults = .standard,
        lastReadIds: [Int64] = LastReadBooks.orderedIds,
        importSample: (URL) async throws -> Void
    ) async {
        guard !defaults.bool(forKey: initialSeedDoneKey) else { return }
        if defaults.bool(forKey: hasSeenOnboardingKey) || !lastReadIds.isEmpty {
            defaults.set(true, forKey: initialSeedDoneKey)
            return
        }
        do {
            if try await books.count() > 0 {
                defaults.set(true, forKey: initialSeedDoneKey)
                return
            }
            let url = try await makeURL()
            defer { try? FileManager.default.removeItem(at: url) }
            try await importSample(url)
            defaults.set(true, forKey: initialSeedDoneKey)
            defaults.set(true, forKey: migratedV3Key)
        } catch {
            print("OnboardingSamplePublication: failed to pre-seed initial sample book: \(error)")
        }
    }

    static func migrateLegacySampleBookIfNeeded(
        books: BookRepository,
        documentsDirectory: FileURL = Paths.documents,
        coversDirectory: FileURL = Paths.covers,
        defaults: UserDefaults = .standard
    ) async {
        guard !defaults.bool(forKey: migratedV3Key) else { return }
        let fm = FileManager.default
        do {
            guard let existing = try await books.getByIdentifier(identifier), let bookId = existing.id else {
                defaults.set(true, forKey: migratedV3Key)
                return
            }
            let generatedURL = try await makeURL()
            defer { try? fm.removeItem(at: generatedURL) }

            let resolvedTitle = isLegacySampleTitle(existing.title) ? currentLocalizedTitle : existing.title
            try fm.createDirectory(at: documentsDirectory.url, withIntermediateDirectories: true)
            let sanitized = resolvedTitle.sanitizedPathComponent
            let destination = documentsDirectory.appendingUniquePathComponent("\(sanitized.isEmpty ? "sample" : sanitized).epub")
            try fm.copyItem(at: generatedURL, to: destination.url)
            let relativeURL = documentsDirectory.relativize(destination)?.string
                ?? RelativeURL(path: destination.lastPathSegment)?.string
                ?? "sample.epub"

            var resolvedCoverPath = existing.coverPath
            var newlyCreatedCoverURL: URL?
            let hasReachableCover = existing.coverPath.map {
                !$0.isEmpty && fm.fileExists(atPath: coversDirectory.appendingPath($0, isDirectory: false).url.path)
            } ?? false
            if !hasReachableCover, let coverPNG = UIImage(named: "SampleBookCover")?.pngData() {
                try? fm.createDirectory(at: coversDirectory.url, withIntermediateDirectories: true)
                let coverDest = coversDirectory.appendingUniquePathComponent()
                if (try? coverPNG.write(to: coverDest.url, options: .atomic)) != nil {
                    resolvedCoverPath = coverDest.lastPathSegment
                    newlyCreatedCoverURL = coverDest.url
                }
            }

            let oldFileURL: URL? = AnyURL(string: existing.url).flatMap {
                switch $0 {
                case let .absolute(abs): return abs.fileURL?.url
                case let .relative(rel): return documentsDirectory.resolve(rel)?.fileURL?.url
                }
            }

            do {
                try await books.updateMigratedSampleBook(id: bookId, title: resolvedTitle, url: relativeURL, coverPath: resolvedCoverPath)
            } catch {
                try? fm.removeItem(at: destination.url)
                if let newlyCreatedCoverURL { try? fm.removeItem(at: newlyCreatedCoverURL) }
                throw error
            }

            if let oldFileURL {
                let docsRoot = documentsDirectory.url.resolvingSymlinksInPath().standardizedFileURL.path
                let oldStd = oldFileURL.resolvingSymlinksInPath().standardizedFileURL
                let newStd = destination.url.resolvingSymlinksInPath().standardizedFileURL
                if oldStd != newStd, oldStd.path.hasPrefix(docsRoot + "/") { try? fm.removeItem(at: oldFileURL) }
            }
            defaults.set(true, forKey: migratedV3Key)
        } catch {
            print("OnboardingSamplePublication: failed to migrate legacy sample book: \(error)")
        }
    }

    private static let chapterDefinitions = [
        ("onboarding_sample_chapter1_title", "A Quiet Beginning", "onboarding_sample_chapter1_body", """
        The room was quiet enough to hear the soft turn of a page. Morning light rested on the table, and the next paragraph waited without asking for attention.

        Reading often begins this simply. One line leads to another, and the world outside keeps its pace while a book gives you a little room to breathe.
        """),
        ("onboarding_sample_chapter2_title", "The Next Page", "onboarding_sample_chapter2_body", """
        A good reading rhythm is easy to recognize. Your eyes reach the final sentence, your attention leans ahead, and the next page arrives almost before you think about it.

        That is the idea behind PagePilot. Read on iPhone or iPad and, when it helps, use Apple Watch as a small remote from your wrist.
        """),
        ("onboarding_sample_chapter3_title", "A Few Minutes More", "onboarding_sample_chapter3_body", """
        A few pages can be enough to leave the room for a moment. The important part is continuity: the text remains available whenever you have a spare minute.

        Your publications live in your bookshelf, your reading position follows the book, and the reader is ready whenever you return. When you are ready, bring in a publication from Files, Wi-Fi transfer, or an OPDS catalog.
        """),
        ("onboarding_sample_chapter4_title", "Your Library", "onboarding_sample_chapter4_body", """
        The best sample is eventually the book you actually want to read. It might be a novel, a long article, a draft, or a reference document you return to often.

        Import one when it is convenient. Until then, this short publication is a safe place to explore the reader and try a Watch page turn.
        """),
    ]

    private static func localized(_ key: String, fallback: String) -> String {
        NSLocalizedString(key, tableName: "Onboarding", value: fallback, comment: "Onboarding sample publication copy")
    }

    static func chapterTitle(at index: Int) -> String? {
        guard chapterDefinitions.indices.contains(index) else { return nil }
        let chapter = chapterDefinitions[index]
        return localized(chapter.0, fallback: chapter.1)
    }

    static func makeURL() async throws -> URL {
        let chapters = try chapterDefinitions.map { titleKey, titleFallback, bodyKey, bodyFallback in
            let title = localized(titleKey, fallback: titleFallback)
            let markdown = "# \(title)\n\n\(localized(bodyKey, fallback: bodyFallback))"
            return MinimalEPUBPackager.Chapter(title: title, bodyHTML: try MarkdownToEPUBConverter.renderAndSanitize(markdown))
        }
        return try await MinimalEPUBPackager.package(
            title: currentLocalizedTitle,
            language: AppAppearancePreferences.language.rawValue,
            chapters: chapters,
            identifier: identifier,
            coverJPEGData: UIImage(named: "SampleBookCover")?.jpegData(compressionQuality: 0.90)
        )
    }
}
