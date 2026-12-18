//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit
import XCTest
@testable import PagePilot

final class PagePilotRedesignTests: XCTestCase {

    // MARK: - ReaderPaperPreset

    func testPaperPresetRoundTripMatchingForAllFourPresets() {
        for preset in ReaderPaperPreset.allCases {
            var prefs = EPUBPreferences()
            preset.apply(to: &prefs)

            let matchedLight = ReaderPaperPreset.matching(preferences: prefs, systemStyle: .light)
            let matchedDark = ReaderPaperPreset.matching(preferences: prefs, systemStyle: .dark)

            XCTAssertEqual(matchedLight, preset, "Preset \(preset) should round-trip in light system style")
            XCTAssertEqual(matchedDark, preset, "Preset \(preset) should round-trip in dark system style")
        }
    }

    func testPaperPresetCycleOrderCoversAllCases() {
        var current = ReaderPaperPreset.morningPaper
        var visited: [ReaderPaperPreset] = []
        for _ in 0..<ReaderPaperPreset.allCases.count {
            visited.append(current)
            current = current.next()
        }
        XCTAssertEqual(visited, ReaderPaperPreset.allCases)
        XCTAssertEqual(current, .morningPaper)
    }

    func testPaperPresetResolvesDefaultSystemStyleWhenPreferencesEmpty() {
        let empty = EPUBPreferences()
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: empty, systemStyle: .light), .morningPaper)
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: empty, systemStyle: .dark), .midnightInk)
    }

    func testPaperPresetReturnsNilForUnrecognizedCustomBackground() {
        var custom = EPUBPreferences()
        custom.backgroundColor = ReadiumNavigator.Color(color: SwiftUI.Color.green)
        XCTAssertNil(ReaderPaperPreset.matching(preferences: custom, systemStyle: .light))
    }

    func testPaperFollowsTheDayUntilSomeoneChoosesOne() {
        let untouched = EPUBPreferences(fontSize: 1.2)
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: untouched.withPaper(for: .light), systemStyle: .dark), .morningPaper)
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: untouched.withPaper(for: .dark), systemStyle: .light), .midnightInk)
        XCTAssertEqual(untouched.withPaper(for: .light).fontSize, 1.2)

        let ink = ReadiumNavigator.Color(hex: "#334455")
        XCTAssertEqual(EPUBPreferences(textColor: ink).withPaper(for: .light).textColor, ink)

        var parchment = EPUBPreferences()
        ReaderPaperPreset.sepia.apply(to: &parchment)
        XCTAssertNotNil(parchment.backgroundColor)
        XCTAssertEqual(EPUBPreferences(theme: .sepia).withPaper(for: .dark), parchment)

        let white = EPUBPreferences(theme: .light)
        XCTAssertEqual(white.withPaper(for: .light), white)
        XCTAssertNil(ReaderPaperPreset.matching(preferences: white, systemStyle: .light), "Plain white is none of the papers")
    }

    func testMorningPaperIsStillKnownInItsFormerColor() {
        let former = EPUBPreferences(backgroundColor: ReadiumNavigator.Color(hex: "#FAF9F6"), theme: .light)
        XCTAssertEqual(ReaderPaperPreset.matching(preferences: former, systemStyle: .light), .morningPaper)
    }

    func testPageCopyOfAFontKeepsItsOutlines() throws {
        let original = CTFontCreateWithName("Georgia" as CFString, 100, nil)
        let data = try BookFonts.pageCopy(of: original)
        let descriptor = try XCTUnwrap(CTFontManagerCreateFontDescriptorFromData(data as CFData))
        let copy = CTFontCreateWithFontDescriptor(descriptor, 100, nil)
        // É is put together from two other glyphs.
        for character in ["a", "g", "É", "7"] {
            func outline(_ font: CTFont) throws -> CGPath {
                var glyph = CGGlyph(0), code = try XCTUnwrap(character.utf16.first)
                XCTAssertTrue(CTFontGetGlyphsForCharacters(font, &code, &glyph, 1), character)
                return try XCTUnwrap(CTFontCreatePathForGlyph(font, glyph, nil))
            }
            XCTAssertEqual(try outline(copy), try outline(original), character)
        }
    }

    // MARK: - HandsFreeReadingState

    func testHandsFreeModeKeepsWatchAndVolumeActiveWhileShieldingCanvas() {
        var state = HandsFreeReadingState()
        XCTAssertFalse(state.isEnabled)
        XCTAssertFalse(state.shouldKeepScreenAwake)
        XCTAssertFalse(state.blocksCanvasTouch)
        XCTAssertTrue(state.allowsWatchPageTurn)
        XCTAssertTrue(state.allowsVolumeKeyPageTurn)

        XCTAssertTrue(state.toggle())
        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.shouldKeepScreenAwake)
        XCTAssertTrue(state.blocksCanvasTouch)
        XCTAssertTrue(state.allowsWatchPageTurn)
        XCTAssertTrue(state.allowsVolumeKeyPageTurn)

        state.disable()
        XCTAssertFalse(state.isEnabled)
        XCTAssertFalse(state.shouldKeepScreenAwake)
        XCTAssertFalse(state.blocksCanvasTouch)
    }

    // MARK: - LaunchToReaderPolicy

    func testLaunchToReaderPolicyOnlyFiresWhenCleanLaunchAndEnabled() {
        XCTAssertTrue(
            LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
                hasSeenOnboarding: true,
                launchDirectlyEnabled: true,
                hasIncomingURL: false,
                hasDebugTabOverride: false,
                alreadyConsumedThisLaunch: false
            )
        )

        XCTAssertFalse(
            LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
                hasSeenOnboarding: false,
                launchDirectlyEnabled: true,
                hasIncomingURL: false,
                hasDebugTabOverride: false,
                alreadyConsumedThisLaunch: false
            )
        )

        XCTAssertFalse(
            LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
                hasSeenOnboarding: true,
                launchDirectlyEnabled: false,
                hasIncomingURL: false,
                hasDebugTabOverride: false,
                alreadyConsumedThisLaunch: false
            )
        )

        XCTAssertFalse(
            LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
                hasSeenOnboarding: true,
                launchDirectlyEnabled: true,
                hasIncomingURL: true,
                hasDebugTabOverride: false,
                alreadyConsumedThisLaunch: false
            )
        )

        XCTAssertFalse(
            LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
                hasSeenOnboarding: true,
                launchDirectlyEnabled: true,
                hasIncomingURL: false,
                hasDebugTabOverride: true,
                alreadyConsumedThisLaunch: false
            )
        )

        XCTAssertFalse(
            LaunchToReaderPolicy.shouldAutoOpenLastReadBook(
                hasSeenOnboarding: true,
                launchDirectlyEnabled: true,
                hasIncomingURL: false,
                hasDebugTabOverride: false,
                alreadyConsumedThisLaunch: true
            )
        )
    }

    // MARK: - ReadingTimeEstimator

    func testReadingTimeEstimatorComputesSensibleMinutesAndBounds() {
        // 4 remaining positions * 45s = 180s = 3 minutes
        XCTAssertEqual(ReadingTimeEstimator.remainingMinutes(currentPosition: 1, targetEndPosition: 4), 3)
        // Last position still returns minimum 1 minute
        XCTAssertEqual(ReadingTimeEstimator.remainingMinutes(currentPosition: 10, targetEndPosition: 10), 1)
        // Invalid bounds return nil
        XCTAssertNil(ReadingTimeEstimator.remainingMinutes(currentPosition: 0, targetEndPosition: 10))
        XCTAssertNil(ReadingTimeEstimator.remainingMinutes(currentPosition: 12, targetEndPosition: 10))
    }

    // MARK: - QuotePostcardPayload

    func testQuotePostcardPayloadSanitizesAuthorAndEmptyNote() {
        let payload = QuotePostcardPayload(
            quote: "  Hello world  \n",
            note: "   ",
            bookTitle: "Sample Book",
            author: "Unknown",
            chapterTitle: "  Chapter 1 "
        )

        XCTAssertEqual(payload.quote, "Hello world")
        XCTAssertNil(payload.note)
        XCTAssertNil(payload.author)
        XCTAssertEqual(payload.chapterTitle, "Chapter 1")
    }

    // MARK: - DeskShelfFilter

    func testDeskShelfFilterClassifiesBooksByProgression() {
        let unread = Book(title: "A", type: "application/epub+zip", url: AnyURL(string: "a.epub")!)
        var reading = Book(title: "B", type: "application/epub+zip", url: AnyURL(string: "b.epub")!)
        reading.progression = 0.42
        var finished = Book(title: "C", type: "application/epub+zip", url: AnyURL(string: "c.epub")!)
        finished.progression = ContinueReadingSelector.finishedProgressThreshold

        XCTAssertTrue(DeskShelfFilter.all.matches(unread))
        XCTAssertTrue(DeskShelfFilter.all.matches(reading))
        XCTAssertTrue(DeskShelfFilter.all.matches(finished))

        XCTAssertTrue(DeskShelfFilter.unread.matches(unread))
        XCTAssertFalse(DeskShelfFilter.unread.matches(reading))

        XCTAssertTrue(DeskShelfFilter.reading.matches(reading))
        XCTAssertFalse(DeskShelfFilter.reading.matches(unread))
        XCTAssertFalse(DeskShelfFilter.reading.matches(finished))

        XCTAssertTrue(DeskShelfFilter.finished.matches(finished))
        XCTAssertFalse(DeskShelfFilter.finished.matches(reading))
    }

    // MARK: - Undoable shelf deletion

    @MainActor
    func testUndoRestoresLatestShelfAndPreservesFilters() async throws {
        let repo = try await deletionLibrary()
        let desk = HomeViewModel(books: repo)
        let hero = try XCTUnwrap(desk.lastReadBook)
        let target = try XCTUnwrap(desk.allBooks.first { $0.id == hero.id })
        desk.searchQuery = "Test"
        desk.shelfFilter = .reading
        let sort = desk.sortMode

        desk.stageDeletion([target, target], delay: .seconds(60)) { _ in
            XCTFail("Undo must not delete any books")
            return []
        }
        desk.stageDeletion(desk.allBooks, delay: .zero) { _ in
            XCTFail("A second request must not replace the pending selection")
            return []
        }
        XCTAssertEqual(desk.pendingDeletionCount, 1)
        XCTAssertEqual(desk.allBooks.count, 1)
        XCTAssertEqual(desk.filteredBooks.count, 1)
        XCTAssertNotEqual(desk.lastReadBook?.id, target.id)
        XCTAssertFalse(desk.recentBooks.contains { $0.id == target.id })
        XCTAssertEqual(try repo.allSync().count, 2)

        try await repo.updateURL(id: hero.id, url: "restored.epub")
        desk.refreshContinueReading()
        XCTAssertFalse(desk.allBooks.contains { $0.id == hero.id })
        try await repo.updateURL(id: hero.id, url: "newest.epub")
        desk.undoDeletion()
        XCTAssertEqual(desk.pendingDeletionCount, 0)
        XCTAssertEqual(desk.lastReadBook?.id, hero.id)
        XCTAssertEqual(desk.allBooks.first { $0.id == hero.id }?.url, "newest.epub")
        XCTAssertEqual(desk.searchQuery, "Test")
        XCTAssertEqual(desk.shelfFilter, .reading)
        XCTAssertEqual(desk.sortMode, sort)
        XCTAssertEqual(desk.filteredBooks.count, 2)
    }

    @MainActor
    func testCommitRestoresOnlyFailedBooksWithoutFlashingDeletedOnes() async throws {
        let repo = try await deletionLibrary()
        let desk = HomeViewModel(books: repo)
        let selected = desk.allBooks
        let successID = try XCTUnwrap(selected.first?.id)
        let failedID = try XCTUnwrap(selected.last?.id)
        desk.stageDeletion(selected, delay: .zero) { _ in
            XCTFail("A cancelled timer must not commit a newer batch")
            return []
        }
        desk.undoDeletion()
        desk.stageDeletion(selected, delay: .zero) { targets in
            XCTAssertTrue(desk.isCommittingDeletion)
            desk.undoDeletion()
            XCTAssertTrue(desk.allBooks.isEmpty)
            XCTAssertEqual(targets.count, 2)
            do {
                try await repo.remove(successID)
                try await repo.updateURL(id: failedID, url: "updated.epub")
            } catch { XCTFail("Test repository update failed: \(error)") }
            return targets.filter { $0.id == failedID }
        }
        XCTAssertTrue(desk.isEmpty)
        XCTAssertNil(desk.lastReadBook)
        let visible = desk.$allBooks.sink { books in
            XCTAssertFalse(books.contains { $0.id == successID })
        }
        defer { visible.cancel() }
        await waitForDeletion(desk)
        XCTAssertFalse(desk.isCommittingDeletion)
        XCTAssertEqual(desk.deletionFailures.compactMap(\.id), [failedID])
        XCTAssertEqual(desk.allBooks.map(\.url), ["updated.epub"])
        XCTAssertEqual(desk.lastReadBook?.id, failedID)
        XCTAssertFalse(desk.isEmpty)
    }

    @MainActor
    func testDeletionResolvesCurrentPathsAndIgnoresReplacedRows() async throws {
        let repo = try await deletionLibrary()
        let desk = HomeViewModel(books: repo)
        let selected = desk.allBooks
        let original = try XCTUnwrap(selected.first?.id)
        let other = try XCTUnwrap(selected.last?.id)
        try await repo.updateURL(id: original, url: "current.epub")
        try await repo.remove(other)
        try await repo.add(Book(id: other, identifier: UUID().uuidString, title: "Replacement",
                                type: "application/epub+zip", url: AnyURL(string: "replacement.epub")!))

        desk.stageDeletion(selected, delay: .zero) { targets in
            XCTAssertEqual(targets.map(\.url), ["current.epub"])
            do { try await repo.remove(original) } catch { XCTFail("Deletion failed: \(error)") }
            return []
        }
        await waitForDeletion(desk)
        XCTAssertEqual(desk.allBooks.map(\.title), ["Replacement"])
        XCTAssertTrue(desk.deletionFailures.isEmpty)
    }

    @MainActor
    private func waitForDeletion(_ desk: HomeViewModel) async {
        let finished = expectation(description: "Deletion resolved")
        let observation = desk.$pendingDeletionCount.first { $0 == 0 }.sink { _ in finished.fulfill() }
        defer { observation.cancel() }
        await fulfillment(of: [finished], timeout: 5)
    }

    private func deletionLibrary() async throws -> BookRepository {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let repo = BookRepository(db: try PagePilot.Database(file: folder.appendingPathComponent("shelf.db")))
        for index in 1...2 {
            var book = Book(id: Book.Id(rawValue: Int64(-index)), identifier: UUID().uuidString,
                            title: "Test \(index)", type: "application/epub+zip",
                            url: AnyURL(string: "test-\(index).epub")!,
                            created: Date(timeIntervalSince1970: Double(index)))
            book.progression = 0.4
            try await repo.add(book)
        }
        return repo
    }
}
