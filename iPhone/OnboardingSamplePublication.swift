//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared
import UIKit

enum OnboardingSamplePublication {
    private struct ChapterSource {
        let title: String
        let markdown: String
    }

    static let identifier = "urn:pagepilot:onboarding-sample:v1"
    static let initialSeedDoneKey = "pagepilot.sampleBook.initialSeedDone"
    static let migratedV3Key = "pagepilot.sampleBook.migratedV3"
    static let hasSeenOnboardingKey = "hasSeenOnboarding"

    /// Legacy v2.0.3 localized titles across supported languages.
    static let legacySampleTitles: Set<String> = [
        "PagePilot 样书",
        "PagePilot Sample",
        "PagePilot-Beispiel",
        "Muestra de PagePilot",
        "Exemple PagePilot",
    ]

    static func isSampleBook(_ book: Book) -> Bool {
        isSampleBook(identifier: book.identifier)
    }

    static func isSampleBook(identifier: String?) -> Bool {
        identifier == Self.identifier
    }

    static func hasRealUserBook(in books: [Book]) -> Bool {
        books.contains { !isSampleBook($0) }
    }

    static func userBookCount(in books: [Book]) -> Int {
        books.filter { !isSampleBook($0) }.count
    }

    static var currentLocalizedTitle: String {
        localizedTitle
    }

    static func isLegacySampleTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || legacySampleTitles.contains(trimmed)
    }

    /// Idempotently pre-seeds the sample publication on genuine fresh installs so the
    /// Desk starts directly with the book standing on `DeskStand` instead of morphing
    /// from `DeskWelcome` after the first open.
    ///
    /// Existing `v2.0.3` users (`hasSeenOnboarding == true`), users with any existing
    /// library row, or users with non-empty `lastReadIds` are marked seeded without
    /// inserting anything so an existing user who deleted all books never gets a sample
    /// book re-inserted.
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
            let existingCount = try await books.count()
            if existingCount > 0 {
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

    /// One-time v3 upgrade migration for existing `v2.0.3` sample rows (`urn:pagepilot:onboarding-sample:v1`).
    /// Regenerates the EPUB with 3.0 compliant copy, replaces its managed file in `Documents/`,
    /// and updates legacy `"PagePilot 样书"` / `"PagePilot Sample"` titles to the localized 3.0 title
    /// while preserving `id`, `syncID`, `locator`, `progression`, `created`, `updatedAt`, bookmarks, and highlights.
    static func migrateLegacySampleBookIfNeeded(
        books: BookRepository,
        documentsDirectory: FileURL = Paths.documents,
        coversDirectory: FileURL = Paths.covers,
        defaults: UserDefaults = .standard
    ) async {
        guard !defaults.bool(forKey: migratedV3Key) else { return }

        do {
            guard let existing = try await books.getByIdentifier(identifier),
                  let bookId = existing.id else {
                defaults.set(true, forKey: migratedV3Key)
                return
            }

            let generatedURL = try await makeURL()
            defer { try? FileManager.default.removeItem(at: generatedURL) }

            let resolvedTitle = isLegacySampleTitle(existing.title) ? currentLocalizedTitle : existing.title

            try FileManager.default.createDirectory(at: documentsDirectory.url, withIntermediateDirectories: true)
            let sanitizedName = resolvedTitle.sanitizedPathComponent.isEmpty ? "sample" : resolvedTitle.sanitizedPathComponent
            let destination = documentsDirectory.appendingUniquePathComponent("\(sanitizedName).epub")
            try FileManager.default.copyItem(at: generatedURL, to: destination.url)
            let relativeURL = documentsDirectory.relativize(destination)?.string
                ?? RelativeURL(path: destination.lastPathSegment)?.string
                ?? "sample.epub"

            var resolvedCoverPath = existing.coverPath
            var newlyCreatedCoverURL: URL?
            let hasReachableCover: Bool = {
                guard let coverPath = existing.coverPath, !coverPath.isEmpty else { return false }
                let file = coversDirectory.appendingPath(coverPath, isDirectory: false).url
                return FileManager.default.fileExists(atPath: file.path)
            }()
            if !hasReachableCover, let coverPNG = UIImage(named: "SampleBookCover")?.pngData() {
                try? FileManager.default.createDirectory(at: coversDirectory.url, withIntermediateDirectories: true)
                let coverDest = coversDirectory.appendingUniquePathComponent()
                if (try? coverPNG.write(to: coverDest.url, options: .atomic)) != nil {
                    resolvedCoverPath = coverDest.lastPathSegment
                    newlyCreatedCoverURL = coverDest.url
                }
            }

            let oldFileURL: URL? = {
                guard let anyURL = AnyURL(string: existing.url) else { return nil }
                switch anyURL {
                case let .absolute(abs):
                    return abs.fileURL?.url
                case let .relative(rel):
                    return documentsDirectory.resolve(rel)?.fileURL?.url
                }
            }()

            do {
                try await books.updateMigratedSampleBook(
                    id: bookId,
                    title: resolvedTitle,
                    url: relativeURL,
                    coverPath: resolvedCoverPath
                )
            } catch {
                try? FileManager.default.removeItem(at: destination.url)
                if let newlyCreatedCoverURL {
                    try? FileManager.default.removeItem(at: newlyCreatedCoverURL)
                }
                throw error
            }

            if let oldFileURL {
                let docsRoot = documentsDirectory.url.resolvingSymlinksInPath().standardizedFileURL.path
                let oldStandardized = oldFileURL.resolvingSymlinksInPath().standardizedFileURL
                let newStandardized = destination.url.resolvingSymlinksInPath().standardizedFileURL
                if oldStandardized != newStandardized, oldStandardized.path.hasPrefix(docsRoot + "/") {
                    try? FileManager.default.removeItem(at: oldFileURL)
                }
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

    private static var chapterSources: [ChapterSource] {
        chapterDefinitions.map { titleKey, titleFallback, bodyKey, bodyFallback in
            ChapterSource(
                title: localized(titleKey, fallback: titleFallback),
                markdown: "# \(localized(titleKey, fallback: titleFallback))\n\n\(localized(bodyKey, fallback: bodyFallback))"
            )
        }
    }

    private static var localizedTitle: String {
        localized("onboarding_sample_title", fallback: "A Quiet Beginning")
    }

    private static var languageCode: String {
        AppAppearancePreferences.language.rawValue
    }

    private static func localized(_ key: String, fallback: String) -> String {
        NSLocalizedString(key, tableName: "Onboarding", value: fallback, comment: "Onboarding sample publication copy")
    }

    static var chapterCount: Int {
        chapterSources.count
    }

    static func makeURL() async throws -> URL {
        let chapters = try chapterSources.map {
            MinimalEPUBPackager.Chapter(
                title: $0.title,
                bodyHTML: try MarkdownToEPUBConverter.renderAndSanitize($0.markdown)
            )
        }
        let coverData = UIImage(named: "SampleBookCover")?.jpegData(compressionQuality: 0.90)
        return try await MinimalEPUBPackager.package(
            title: localizedTitle,
            language: languageCode,
            chapters: chapters,
            identifier: identifier,
            coverJPEGData: coverData
        )
    }
}
