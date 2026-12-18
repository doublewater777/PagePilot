//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class PublicLibraryTests: XCTestCase {

    // MARK: - Regional Compliance Policy (Fail-Closed Allowlist)

    func testChinaStorefrontIsAlwaysBlockedEvenWithUSLocale() {
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: "CHN", localeRegionCode: "US"))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: "CN", localeRegionCode: "US"))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: " chn ", localeRegionCode: "GB"))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: "CN"))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: "CHN"))
    }

    func testRestrictedAndUnknownJurisdictionsFailClosed() {
        for blocked in ["RUS", "BLR", "VNM", "IND", "IDN", "SAU", "ARE", "TUR", "IRN", "PRK", "EGY", "ZZZ"] {
            XCTAssertFalse(
                PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: blocked, localeRegionCode: "US"),
                "Expected storefront \(blocked) to be ineligible"
            )
        }
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: "", localeRegionCode: nil))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: "", localeRegionCode: ""))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: nil))
        XCTAssertFalse(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: "RU"))
    }

    func testEligibleOverseasStorefrontsAreAllowed() {
        for allowed in ["USA", "CAN", "GBR", "DEU", "FRA", "ESP", "JPN", "KOR", "SGP", "TWN", "HKG", "AUS", "NZL", "CHE"] {
            XCTAssertTrue(
                PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: allowed, localeRegionCode: "CN"),
                "Expected authoritative storefront \(allowed) to be eligible"
            )
        }
        XCTAssertTrue(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: "US"))
        XCTAssertTrue(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: "JP"))
        XCTAssertTrue(PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: nil, localeRegionCode: "TW"))
    }

    // MARK: - Curated Default OPDS Feeds

    func testRecommendedOPDSFeedsStrictlyEmptyWhenRegionIneligible() {
        for language in AppLanguage.allCases {
            XCTAssertTrue(
                RecommendedOPDSCatalogs.feeds(isRegionEligible: false, language: language).isEmpty,
                "Ineligible region must return zero default OPDS feeds for \(language)"
            )
        }
    }

    func testRecommendedOPDSFeedsPopulatedAndOrderedForEligibleRegions() {
        let zhFeeds = RecommendedOPDSCatalogs.feeds(isRegionEligible: true, language: .simplifiedChinese)
        XCTAssertGreaterThanOrEqual(zhFeeds.count, 5)
        XCTAssertEqual(zhFeeds.first?.id, RecommendedOPDSCatalogs.gutenbergChinese.id)

        let enFeeds = RecommendedOPDSCatalogs.feeds(isRegionEligible: true, language: .english)
        XCTAssertGreaterThanOrEqual(enFeeds.count, 5)
        XCTAssertEqual(enFeeds.first?.id, RecommendedOPDSCatalogs.gutenbergRoot.id)

        let frFeeds = RecommendedOPDSCatalogs.feeds(isRegionEligible: true, language: .french)
        XCTAssertEqual(frFeeds.first?.id, RecommendedOPDSCatalogs.ebooksGratuits.id)

        for feed in enFeeds {
            XCTAssertTrue(feed.url.hasPrefix("https://"), "Feed URL must use HTTPS: \(feed.url)")
        }
        XCTAssertEqual(Set(enFeeds.map(\.url)).count, enFeeds.count, "Feed URLs must be unique")
    }

    // MARK: - Category Ordering

    func testCategoryOrderingPrioritizesUserLanguage() {
        XCTAssertEqual(PublicLibraryCategory.ordered(for: .simplifiedChinese).first, .chinese)
        XCTAssertEqual(PublicLibraryCategory.ordered(for: .german).first, .german)
        XCTAssertEqual(PublicLibraryCategory.ordered(for: .french).first, .french)
        XCTAssertEqual(PublicLibraryCategory.ordered(for: .spanish).first, .spanish)
        XCTAssertEqual(PublicLibraryCategory.ordered(for: .english).first, .popular)
    }

    // MARK: - Gutenberg OPDS XML Parser

    func testOPDSParserExtractsBooksCleansTitlesDeduplicatesAndParsesNextPage() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Chinese Classics</title>
          <link rel="next" href="/ebooks/search.opds/?query=l.zh&amp;start_index=26"/>
          <entry>
            <id>https://www.gutenberg.org/ebooks/23962.opds</id>
            <title>西遊記 (Chinese)</title>
            <content type="text">Cheng'en Wu</content>
          </entry>
          <entry>
            <id>https://www.gutenberg.org/ebooks/23962.opds</id>
            <title>西遊記 (Chinese)</title>
            <content type="text">Duplicate Entry</content>
          </entry>
          <entry>
            <id>https://www.gutenberg.org/ebooks/1342.opds</id>
            <title>Pride and Prejudice</title>
            <content type="text">Anonymous</content>
          </entry>
        </feed>
        """

        let page = GutenbergOPDSParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(page.books.count, 2)
        XCTAssertEqual(page.books[0].gutenbergID, 23962)
        XCTAssertEqual(page.books[0].title, "西遊記")
        XCTAssertEqual(page.books[0].author, "Cheng'en Wu")
        XCTAssertEqual(page.books[0].epubURL.absoluteString, "https://www.gutenberg.org/ebooks/23962.epub3.images")

        XCTAssertEqual(page.books[1].gutenbergID, 1342)
        XCTAssertEqual(page.books[1].title, "Pride and Prejudice")
        XCTAssertNil(page.books[1].author)

        XCTAssertEqual(
            page.nextPageURL?.absoluteString,
            "https://www.gutenberg.org/ebooks/search.opds/?query=l.zh&start_index=26"
        )
    }
}
