//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import GRDB
import ReadiumShared
import SwiftUI
import XCTest
@testable import PagePilot

final class ContinueReadingSelectorTests: XCTestCase {
    func testOrdinaryCoverModesRestoreExistingPreferences() {
        XCTAssertEqual(DeskViewMode(savedMode: nil), .grid)
        XCTAssertEqual(DeskViewMode(savedMode: "shelf"), .grid)
        XCTAssertEqual(DeskViewMode(savedMode: "list"), .list)
        XCTAssertEqual(DeskViewMode(savedMode: "grid"), .grid)
    }

    func testPrefersMostRecentlyReadOverCreatedOrder() {
        let older = makeBook(id: 1, title: "Older", progression: 0.2)
        let newer = makeBook(id: 2, title: "Newer", progression: 0.5)
        // Repository order: older first (created ascending)
        let books = [older, newer]

        let selected = ContinueReadingSelector.select(from: books, lastReadIds: [1, 2])
        XCTAssertEqual(selected?.id?.rawValue, 1)
    }

    func testSkipsDeletedIdsInMruList() {
        let book = makeBook(id: 2, title: "Alive", progression: 0.3)
        let selected = ContinueReadingSelector.select(from: [book], lastReadIds: [99, 2])
        XCTAssertEqual(selected?.id?.rawValue, 2)
    }

    func testIncludesFinishedBookWhenMostRecent() {
        let finished = makeBook(id: 1, title: "Done", progression: 1.0)
        let other = makeBook(id: 2, title: "Other", progression: 0.4)

        let selected = ContinueReadingSelector.select(
            from: [finished, other],
            lastReadIds: [1, 2]
        )
        XCTAssertEqual(selected?.id?.rawValue, 1)
        XCTAssertGreaterThanOrEqual(
            selected?.progression ?? 0,
            ContinueReadingSelector.finishedProgressThreshold
        )
    }

    func testFallbackPrefersInProgressWhenMruEmpty() {
        let finished = makeBook(id: 1, title: "Done", progression: 1.0)
        let mid = makeBook(id: 2, title: "Mid", progression: 0.4)
        let untouched = makeBook(id: 3, title: "New", progression: 0)

        let selected = ContinueReadingSelector.select(
            from: [finished, mid, untouched],
            lastReadIds: []
        )
        XCTAssertEqual(selected?.id?.rawValue, 2)
    }

    func testFallbackUsesFinishedWhenNoInProgress() {
        let finishedA = makeBook(id: 1, title: "A", progression: 1.0)
        let finishedB = makeBook(id: 2, title: "B", progression: 1.0)

        let selected = ContinueReadingSelector.select(
            from: [finishedA, finishedB],
            lastReadIds: []
        )
        XCTAssertEqual(selected?.id?.rawValue, 2)
    }

    func testReturnsNilWhenNothingStarted() {
        let a = makeBook(id: 1, title: "A", progression: 0)
        let b = makeBook(id: 2, title: "B", progression: 0)

        let selected = ContinueReadingSelector.select(from: [a, b], lastReadIds: [])
        XCTAssertNil(selected)
    }

    func testReturnsNilForEmptyLibrary() {
        XCTAssertNil(ContinueReadingSelector.select(from: [], lastReadIds: [1]))
    }

    func testReinstallFallbackPrefersRealUserBookOverSampleBook() {
        var sample = makeBook(id: 1, title: "Sample", progression: 0.6)
        sample.identifier = OnboardingSamplePublication.identifier
        sample.updatedAt = Date(timeIntervalSince1970: 5_000)

        var real = makeBook(id: 2, title: "Real Book", progression: 0.2)
        real.updatedAt = Date(timeIntervalSince1970: 1_000)

        let selected = ContinueReadingSelector.select(from: [real, sample], lastReadIds: [])
        XCTAssertEqual(selected?.id?.rawValue, 2)
    }

    func testReinstallFallbackRanksInProgressByLatestUpdatedAt() {
        var olderCreatedRecentlyRead = makeBook(id: 1, title: "Synced Active", progression: 0.32)
        olderCreatedRecentlyRead.created = Date(timeIntervalSince1970: 1_000)
        olderCreatedRecentlyRead.updatedAt = Date(timeIntervalSince1970: 9_000)

        var newerCreatedOlderRead = makeBook(id: 2, title: "Older Progress", progression: 0.65)
        newerCreatedOlderRead.created = Date(timeIntervalSince1970: 5_000)
        newerCreatedOlderRead.updatedAt = Date(timeIntervalSince1970: 5_000)

        let selected = ContinueReadingSelector.select(
            from: [olderCreatedRecentlyRead, newerCreatedOlderRead],
            lastReadIds: []
        )
        XCTAssertEqual(selected?.id?.rawValue, 1)
    }

    func testReinstallFallbackRanksFinishedByLatestUpdatedAt() {
        var firstFinishedLaterReread = makeBook(id: 1, title: "Finished Later", progression: 1.0)
        firstFinishedLaterReread.created = Date(timeIntervalSince1970: 1_000)
        firstFinishedLaterReread.updatedAt = Date(timeIntervalSince1970: 8_000)

        var secondFinishedEarlier = makeBook(id: 2, title: "Finished Earlier", progression: 1.0)
        secondFinishedEarlier.created = Date(timeIntervalSince1970: 4_000)
        secondFinishedEarlier.updatedAt = Date(timeIntervalSince1970: 4_000)

        let selected = ContinueReadingSelector.select(
            from: [firstFinishedLaterReread, secondFinishedEarlier],
            lastReadIds: []
        )
        XCTAssertEqual(selected?.id?.rawValue, 1)
    }

    func testFeaturedDeskBookKeepsActiveInProgressRealBookWhenNewArrivalsImport() {
        let active = makeBook(id: 1, title: "Actively Reading", progression: 0.45)
        let arrival1 = makeBook(id: 2, title: "Imported 1", progression: 0)
        let arrival2 = makeBook(id: 3, title: "Imported 2", progression: 0)

        let featured = ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: [active, arrival1, arrival2],
            lastReadBookId: active.id,
            arrivals: [arrival1, arrival2]
        )
        XCTAssertEqual(featured?.id?.rawValue, 1)
    }

    func testFeaturedDeskBookLetsNewRealArrivalReplaceSampleOrIdleStand() {
        var sample = makeBook(id: 1, title: "安静的开始", progression: 0.35)
        sample.identifier = OnboardingSamplePublication.identifier
        let arrival = makeBook(id: 2, title: "瓦尔登湖", progression: 0)

        let replacedSample = ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: [sample, arrival],
            lastReadBookId: sample.id,
            arrivals: [arrival]
        )
        XCTAssertEqual(replacedSample?.id?.rawValue, 2)

        let finished = makeBook(id: 3, title: "Finished", progression: 1.0)
        let replacedFinished = ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: [finished, arrival],
            lastReadBookId: finished.id,
            arrivals: [arrival]
        )
        XCTAssertEqual(replacedFinished?.id?.rawValue, 2)

        let unread = makeBook(id: 4, title: "Unread", progression: 0.0)
        let replacedUnread = ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: [unread, arrival],
            lastReadBookId: unread.id,
            arrivals: [arrival]
        )
        XCTAssertEqual(replacedUnread?.id?.rawValue, 2)
    }

    func testFeaturedDeskBookUnreadFallbackPrefersRealBookOverSampleBook() {
        let unreadReal = makeBook(id: 1, title: "Real Unread", progression: 0)
        var unreadSample = makeBook(id: 2, title: "Sample", progression: 0)
        unreadSample.identifier = OnboardingSamplePublication.identifier

        let featured = ContinueReadingSelector.selectFeaturedDeskBook(
            allBooks: [unreadReal, unreadSample],
            lastReadBookId: nil,
            arrivals: []
        )
        XCTAssertEqual(featured?.id?.rawValue, 1)
    }

    @MainActor
    func testFlatDeskWithBooksAtPhoneAndTabletWidths() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try PagePilot.Database(file: dir.appendingPathComponent("desk.db"))
        let repo = BookRepository(db: db)
        let titles = ["The Secret Garden", "夜航西飞", "瓦尔登湖", "小王子"]
        let authors = ["Frances H. Burnett", "柏瑞尔·马卡姆", "梭罗", "圣埃克苏佩里"]
        let progress = [0.0, 0.47, 1.0, 0.38]
        let books = titles.enumerated().map { i, title in
            var book = makeBook(id: Int64(-100 - i), title: title, progression: progress[i])
            book.authors = authors[i]
            book.created = Date(timeIntervalSince1970: Double(i))
            return book
        }
        try await db.write { database in
            for book in books { try book.insert(database) }
        }
        let model = HomeViewModel(books: repo)
        XCTAssertEqual(model.lastReadBook?.title, "小王子")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        window.rootViewController = container
        window.isHidden = false
        defer { window.isHidden = true }
        let savedMode = UserDefaults.standard.string(forKey: "DeskViewMode")
        defer { UserDefaults.standard.set(savedMode, forKey: "DeskViewMode") }
        let layouts: [(CGFloat, DeskViewMode, ColorScheme, DynamicTypeSize, String)] = [
            (320, .grid, .light, .large, "320"),
            (393, .grid, .light, .large, "393"),
            (744, .grid, .light, .large, "744"),
            (393, .grid, .dark, .large, "dark"),
            (393, .list, .light, .large, "list"),
            (320, .grid, .light, .accessibility1, "large"),
        ]
        for (width, mode, scheme, textSize, name) in layouts {
            model.viewMode = mode
            let content = HomeView(viewModel: model, delegate: nil)
                .environment(\.horizontalSizeClass, width > 600 ? .regular : .compact)
                .environment(\.verticalSizeClass, .regular)
                .environment(\.colorScheme, scheme)
                .dynamicTypeSize(textSize)
            let host = UIHostingController(rootView: content)
            host.safeAreaRegions = []
            container.addChild(host)
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: width > 600 ? 900 : 800)
            container.view.addSubview(host.view)
            host.didMove(toParent: container)
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(160))
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
            }
            XCTAssertEqual(image.size.width, width, accuracy: 1)
            let capture = XCTAttachment(image: image)
            capture.name = "desk-\(name)"
            capture.lifetime = .keepAlways
            add(capture)
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
    }

    // MARK: - Helpers

    private func makeBook(id: Int64, title: String, progression: Double) -> Book {
        var book = Book(
            id: Book.Id(rawValue: id),
            identifier: "test-\(id)",
            title: title,
            authors: "Author",
            type: "application/epub+zip",
            url: AnyURL(string: "https://example.com/\(id).epub")!
        )
        book.progression = progression
        return book
    }
}
