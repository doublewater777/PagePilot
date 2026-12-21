//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumShared
import XCTest
@testable import PagePilot

final class BookRecommendationTests: XCTestCase {
    func testVisibleMoodsAdaptsToHistoryAndUnreadShelf() {
        XCTAssertEqual(
            BookRecommendationMood.visibleMoods(hasRealHistory: false, hasUnreadShelfBooks: false),
            [.surprise, .bedtimeLight, .scifi, .philosophy, .history]
        )

        XCTAssertEqual(
            BookRecommendationMood.visibleMoods(hasRealHistory: true, hasUnreadShelfBooks: false),
            [.fromHistory, .surprise, .bedtimeLight, .scifi, .philosophy, .history]
        )

        XCTAssertEqual(
            BookRecommendationMood.visibleMoods(hasRealHistory: true, hasUnreadShelfBooks: true),
            [.fromHistory, .surprise, .bedtimeLight, .scifi, .philosophy, .history, .unreadShelf]
        )
    }

    func testReaderHistoryProfileExcludesSampleBookAndRanksByReadingTime() {
        let sample = makeLocalBook(
            id: 1,
            identifier: OnboardingSamplePublication.identifier,
            title: "安静的开始",
            progression: 0.4
        )
        let shortRead = makeLocalBook(id: 2, identifier: "book-2", title: "短篇集", authors: "甲", progression: 0.2)
        let longRead = makeLocalBook(id: 3, identifier: "book-3", title: "深读之书", authors: "乙", progression: 0.95)

        let stats = [
            DailyReadingStat(
                dateKey: "2026-12-20",
                seconds: 2400,
                sessions: 2,
                bookIds: ["2", "3"],
                bookSeconds: ["2": 300, "3": 2100]
            )
        ]

        let profile = ReaderHistoryProfile.build(
            localBooks: [sample, shortRead, longRead],
            dailyStats: stats,
            highlightSnippets: ["   Quiet attention rewards patience.   "]
        )

        XCTAssertTrue(profile.hasRealHistory)
        XCTAssertEqual(profile.books.map { $0.title }, ["深读之书", "短篇集"])
        XCTAssertTrue(profile.books[0].isFinished)
        XCTAssertEqual(profile.books[0].readingSeconds, 2100)
        XCTAssertEqual(profile.highlightSnippets, ["Quiet attention rewards patience."])
    }

    func testDeepStartIndexExpandsAcrossCatalogPagesOnSwapRounds() {
        XCTAssertEqual(BookRecommendationQueryPlanner.deepStartIndex(round: 0), 1)
        XCTAssertEqual(BookRecommendationQueryPlanner.deepStartIndex(round: 1), 26)
        XCTAssertEqual(BookRecommendationQueryPlanner.deepStartIndex(round: 2), 51)
        XCTAssertEqual(BookRecommendationQueryPlanner.deepStartIndex(round: 3), 76)
        XCTAssertEqual(BookRecommendationQueryPlanner.deepStartIndex(round: 4), 101)
    }

    func testMergeCandidatesInterleavesDeduplicatesAndFiltersOwnedAndSkipped() {
        let owned = makeLocalBook(
            id: 10,
            identifier: "https://www.gutenberg.org/ebooks/1342",
            title: "Pride and Prejudice",
            progression: 0.5
        )
        let aiBucket = [
            PublicCatalogBook(gutenbergID: 1342, title: "Pride and Prejudice", author: "Jane Austen"),
            PublicCatalogBook(gutenbergID: 23962, title: "吶喊", author: "Xun Lu"),
            PublicCatalogBook(gutenbergID: 555, title: "Skipped Book", author: "Author"),
        ]
        let deepBucket = [
            PublicCatalogBook(gutenbergID: 25328, title: "浮生六記", author: "Fu Shen"),
            PublicCatalogBook(gutenbergID: 23962, title: "吶喊", author: "Xun Lu"),
            PublicCatalogBook(gutenbergID: 24000, title: "世說新語", author: "Yiqing Liu"),
        ]

        let merged = BookRecommendationQueryPlanner.mergeCandidates(
            buckets: [aiBucket, deepBucket],
            ownedBooks: [owned],
            excludedCatalogIDs: [555]
        )

        // Interleaves deepBucket[0] and aiBucket[1], skips owned 1342, skipped 555, and duplicate 23962.
        XCTAssertEqual(merged.map(\.gutenbergID), [25328, 23962, 24000])
    }

    func testResolveCandidateIndexNeverOutOfBounds() {
        XCTAssertEqual(BookRecommendationQueryPlanner.resolveCandidateIndex(pickedNumber: 1, candidateCount: 5), 0)
        XCTAssertEqual(BookRecommendationQueryPlanner.resolveCandidateIndex(pickedNumber: 5, candidateCount: 5), 4)
        XCTAssertEqual(BookRecommendationQueryPlanner.resolveCandidateIndex(pickedNumber: 0, candidateCount: 5), 0)
        XCTAssertEqual(BookRecommendationQueryPlanner.resolveCandidateIndex(pickedNumber: 99, candidateCount: 5), 0)
        XCTAssertEqual(BookRecommendationQueryPlanner.resolveCandidateIndex(pickedNumber: -3, candidateCount: 5), 0)
    }

    func testRecommendEndToEndSupportsZeroHistorySwapAndUnreadShelf() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockCatalogOPDSURLProtocol.self]
        let session = URLSession(configuration: config)
        let catalogService = PublicLibraryCatalogService(session: session)
        let service = BookRecommendationService(catalogService: catalogService)

        MockCatalogOPDSURLProtocol.xmlResponse = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>https://www.gutenberg.org/ebooks/23962.opds</id>
            <title>吶喊 (Chinese)</title>
            <content>Xun Lu</content>
          </entry>
          <entry>
            <id>https://www.gutenberg.org/ebooks/25328.opds</id>
            <title>浮生六記 (Chinese)</title>
            <content>Fu Shen</content>
          </entry>
        </feed>
        """
        defer { MockCatalogOPDSURLProtocol.xmlResponse = nil }

        // Zero-history recommendation works seamlessly in simulated mode.
        let first = try await service.recommend(
            mood: .surprise,
            history: .empty,
            ownedBooks: [],
            excludedCatalogIDs: [],
            excludedLocalSyncIDs: [],
            skippedTitles: [],
            round: 0,
            language: .simplifiedChinese,
            availability: .simulated
        )
        XCTAssertEqual(first.candidate.catalogBook?.gutenbergID, 23962)
        XCTAssertFalse(first.groundedInHistory)
        XCTAssertFalse(first.reason.isEmpty)

        // Swapping excludes the first pick and returns a fresh book.
        let second = try await service.recommend(
            mood: .surprise,
            history: .empty,
            ownedBooks: [],
            excludedCatalogIDs: [23962],
            excludedLocalSyncIDs: [],
            skippedTitles: ["吶喊"],
            round: 1,
            language: .simplifiedChinese,
            availability: .simulated
        )
        XCTAssertEqual(second.candidate.catalogBook?.gutenbergID, 25328)

        // Unread local shelf mode picks directly from the user's unread backlog without needing OPDS.
        let unread = makeLocalBook(id: 99, identifier: "local-unread", title: "瓦尔登湖", authors: "亨利·大卫·梭罗", progression: 0.0)
        let read = makeLocalBook(id: 100, identifier: "local-read", title: "人类简史", authors: "尤瓦尔·赫拉利", progression: 0.45)
        let shelfPick = try await service.recommend(
            mood: .unreadShelf,
            history: ReaderHistoryProfile.build(localBooks: [unread, read], dailyStats: []),
            ownedBooks: [unread, read],
            excludedCatalogIDs: [],
            excludedLocalSyncIDs: [],
            skippedTitles: [],
            round: 0,
            language: .simplifiedChinese,
            availability: .simulated
        )
        XCTAssertEqual(shelfPick.candidate.localBook?.title, "瓦尔登湖")
        XCTAssertTrue(shelfPick.groundedInHistory)
    }

    func testRecommendWorksWithoutAppleIntelligenceOnDevice() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockCatalogOPDSURLProtocol.self]
        let session = URLSession(configuration: config)
        let catalogService = PublicLibraryCatalogService(session: session)
        let service = BookRecommendationService(catalogService: catalogService)

        MockCatalogOPDSURLProtocol.xmlResponse = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>https://www.gutenberg.org/ebooks/23962.opds</id>
            <title>吶喊 (Chinese)</title>
            <content>Xun Lu</content>
          </entry>
        </feed>
        """
        defer { MockCatalogOPDSURLProtocol.xmlResponse = nil }

        let readBook = makeLocalBook(id: 50, identifier: "local-50", title: "朝花夕拾", authors: "Lu Xun", progression: 0.8)
        let history = ReaderHistoryProfile.build(localBooks: [readBook], dailyStats: [])
        XCTAssertEqual(
            BookRecommendationQueryPlanner.historyFallbackQueries(from: history, round: 0).map(\.query),
            ["Lu Xun"]
        )

        let result = try await service.recommend(
            mood: .fromHistory,
            history: history,
            ownedBooks: [readBook],
            excludedCatalogIDs: [],
            excludedLocalSyncIDs: [],
            skippedTitles: [],
            round: 0,
            language: .simplifiedChinese,
            availability: .unavailable(reason: "Device or region not eligible")
        )
        XCTAssertEqual(result.candidate.catalogBook?.gutenbergID, 23962)
        XCTAssertTrue(result.groundedInHistory)
        XCTAssertFalse(result.usedAppleIntelligence)
        XCTAssertFalse(result.reason.isEmpty)
    }

    func testEditorialFallbackReasonsAreLocalizedAcrossAllFiveLanguages() {
        let candidate = BookRecommendationCandidate.catalog(
            PublicCatalogBook(gutenbergID: 23962, title: "吶喊", author: "Xun Lu")
        )
        let bundle = Bundle(for: ProPurchaseManager.self)
        let reasons = AppLanguage.allCases.map { language in
            BookRecommendationService.editorialFallbackReason(
                for: candidate,
                mood: .bedtimeLight,
                history: .empty,
                language: language,
                bundle: bundle
            )
        }
        // Every locale returns a distinct, non-key localized sentence.
        XCTAssertEqual(Set(reasons).count, AppLanguage.allCases.count)
        for reason in reasons {
            XCTAssertFalse(reason.isEmpty)
            XCTAssertFalse(reason.contains("public_library_ai_reason_"))
        }
    }

    // MARK: - Helpers

    private func makeLocalBook(
        id: Int64,
        identifier: String,
        title: String,
        authors: String? = nil,
        progression: Double
    ) -> Book {
        let locator = Locator(
            href: AnyURL(string: "chapter1.xhtml")!,
            mediaType: .xhtml,
            locations: .init(totalProgression: progression)
        )
        return Book(
            id: Book.Id(rawValue: id),
            identifier: identifier,
            title: title,
            authors: authors,
            type: "application/epub+zip",
            url: AnyURL(string: "file:///tmp/\(id).epub")!,
            locator: locator
        )
    }
}

private final class MockCatalogOPDSURLProtocol: Foundation.URLProtocol {
    static var xmlResponse: String?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.xmlResponse ?? "<feed xmlns=\"http://www.w3.org/2005/Atom\"></feed>"
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://www.gutenberg.org/ebooks/search.opds/")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/atom+xml"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
