//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import StoreKit

// MARK: - Regional Compliance Gating (Fail-Closed Allowlist)

/// Determines whether the built-in Public Domain Library ("公开书库") may be displayed.
///
/// Uses a strict fail-closed allowlist of App Store storefronts where open public-domain
/// catalogs require no local online publishing license. Mainland China (`CHN` / `CN`) and
/// other jurisdictions with book-publishing licensing or content-distribution restrictions
/// are excluded so the app remains a pure local reader there with zero catalog UI or traffic.
enum PublicLibraryRegionPolicy {
    /// ISO 3166-1 alpha-3 App Store storefront codes eligible for the Public Domain Library.
    static let allowedStorefrontCodes: Set<String> = [
        // North America
        "USA", "CAN",
        // Europe (UK, EU, EFTA)
        "GBR", "IRL", "DEU", "FRA", "ESP", "ITA", "NLD", "BEL",
        "CHE", "AUT", "SWE", "NOR", "DNK", "FIN", "PRT", "POL",
        "CZE", "LUX", "GRC",
        // Oceania
        "AUS", "NZL",
        // Open Asian markets
        "JPN", "KOR", "SGP", "TWN", "HKG",
    ]

    /// ISO 3166-1 alpha-2 -> alpha-3 mapping used only when StoreKit has no active storefront
    /// (e.g., offline first launch or signed-out simulator).
    static let alpha2ToAlpha3: [String: String] = [
        "US": "USA", "CA": "CAN",
        "GB": "GBR", "IE": "IRL", "DE": "DEU", "FR": "FRA", "ES": "ESP",
        "IT": "ITA", "NL": "NLD", "BE": "BEL", "CH": "CHE", "AT": "AUT",
        "SE": "SWE", "NO": "NOR", "DK": "DNK", "FI": "FIN", "PT": "PRT",
        "PL": "POL", "CZ": "CZE", "LU": "LUX", "GR": "GRC",
        "AU": "AUS", "NZ": "NZL",
        "JP": "JPN", "KR": "KOR", "SG": "SGP", "TW": "TWN", "HK": "HKG",
    ]

    /// Pure fail-closed eligibility decision.
    ///
    /// - When `storefrontCountryCode` (from StoreKit) is present, it is authoritative over
    ///   `localeRegionCode` so a Mainland China Apple ID (`CHN`) never unlocks the catalog
    ///   even if device language/region is set to US English.
    /// - When `storefrontCountryCode` is `nil`, falls back to `localeRegionCode` mapped against
    ///   the exact same allowlist (`CN` or unknown always returns `false`).
    static func isEligible(storefrontCountryCode: String?, localeRegionCode: String?) -> Bool {
        if let rawStorefront = storefrontCountryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           !rawStorefront.isEmpty {
            let normalized = rawStorefront.count == 2 ? (alpha2ToAlpha3[rawStorefront] ?? rawStorefront) : rawStorefront
            return allowedStorefrontCodes.contains(normalized)
        }

        guard let rawLocale = localeRegionCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !rawLocale.isEmpty else {
            return false
        }
        let normalized = rawLocale.count == 2 ? (alpha2ToAlpha3[rawLocale] ?? rawLocale) : rawLocale
        return allowedStorefrontCodes.contains(normalized)
    }
}

/// Live observer of App Store storefront eligibility for the Public Domain Library.
@MainActor
final class PublicLibraryAvailabilityService: ObservableObject {
    static let shared = PublicLibraryAvailabilityService()

    /// Starts fail-closed (`false`) until StoreKit storefront resolves so China storefronts
    /// never flash catalog UI on launch.
    @Published private(set) var isAvailable: Bool = false
    @Published private(set) var resolvedCountryCode: String?

    private var storefrontTask: Task<Void, Never>?
    private var hasStarted = false

    private init() {
        #if DEBUG
        if let overrideCode = Self.debugRegionOverride() {
            resolvedCountryCode = overrideCode
            isAvailable = PublicLibraryRegionPolicy.isEligible(
                storefrontCountryCode: overrideCode,
                localeRegionCode: nil
            )
            return
        }
        #endif
        start()
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        #if DEBUG
        // SKTestSession must establish the first StoreKit connection in local purchase tests.
        if ProcessInfo.processInfo.environment["PAGEPILOT_RC_LOCAL_STOREKIT"] == "1" { return }
        if let overrideCode = Self.debugRegionOverride() {
            apply(storefrontCode: overrideCode, localeCode: nil)
            return
        }
        #endif

        storefrontTask = Task { [weak self] in
            let current = await Storefront.current
            guard !Task.isCancelled else { return }
            self?.apply(
                storefrontCode: current?.countryCode,
                localeCode: Locale.current.region?.identifier
            )

            for await updated in Storefront.updates {
                guard !Task.isCancelled else { break }
                self?.apply(
                    storefrontCode: updated.countryCode,
                    localeCode: Locale.current.region?.identifier
                )
            }
        }
    }

    private func apply(storefrontCode: String?, localeCode: String?) {
        let eligible = PublicLibraryRegionPolicy.isEligible(
            storefrontCountryCode: storefrontCode,
            localeRegionCode: localeCode
        )
        resolvedCountryCode = storefrontCode ?? localeCode
        if isAvailable != eligible {
            isAvailable = eligible
        }
    }

    #if DEBUG
    static func debugRegionOverride() -> String? {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-PublicLibraryRegion"), idx + 1 < args.count {
            return args[idx + 1]
        }
        if let stored = UserDefaults.standard.string(forKey: "debug_public_library_region"), !stored.isEmpty {
            return stored
        }
        return nil
    }
    #endif
}

// MARK: - Public Domain Catalog Models

struct PublicCatalogBook: Identifiable, Hashable, Sendable {
    let gutenbergID: Int
    let title: String
    let author: String?

    var id: Int { gutenbergID }

    var coverURL: URL {
        URL(string: "https://www.gutenberg.org/cache/epub/\(gutenbergID)/pg\(gutenbergID).cover.medium.jpg")!
    }

    var epubURL: URL {
        URL(string: "https://www.gutenberg.org/ebooks/\(gutenbergID).epub3.images")!
    }

    var fallbackEpubURL: URL {
        URL(string: "https://www.gutenberg.org/ebooks/\(gutenbergID).epub.noimages")!
    }

    var sourcePageURL: URL {
        URL(string: "https://www.gutenberg.org/ebooks/\(gutenbergID)")!
    }
}

enum PublicLibraryCategory: String, CaseIterable, Identifiable {
    case popular
    case chinese
    case german
    case french
    case spanish
    case fiction
    case scifi
    case philosophy
    case history

    var id: String { rawValue }

    var localizedTitle: String {
        NSLocalizedString("public_library_cat_\(rawValue)", comment: "")
    }

    var feedURL: URL {
        switch self {
        case .popular:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?sort_order=downloads")!
        case .chinese:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=l.zh&sort_order=downloads")!
        case .german:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=l.de&sort_order=downloads")!
        case .french:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=l.fr&sort_order=downloads")!
        case .spanish:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=l.es&sort_order=downloads")!
        case .fiction:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=fiction&sort_order=downloads")!
        case .scifi:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=science+fiction&sort_order=downloads")!
        case .philosophy:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=philosophy&sort_order=downloads")!
        case .history:
            return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?query=history&sort_order=downloads")!
        }
    }

    /// Surfaces the user's language classics prominently alongside universal genres.
    static func ordered(for language: AppLanguage) -> [PublicLibraryCategory] {
        switch language {
        case .simplifiedChinese:
            return [.chinese, .popular, .fiction, .scifi, .philosophy, .history]
        case .german:
            return [.german, .popular, .fiction, .scifi, .philosophy, .history]
        case .french:
            return [.french, .popular, .fiction, .scifi, .philosophy, .history]
        case .spanish:
            return [.spanish, .popular, .fiction, .scifi, .philosophy, .history]
        case .english:
            return [.popular, .fiction, .scifi, .philosophy, .history, .chinese]
        }
    }
}

struct PublicLibraryPage: Equatable, Sendable {
    let books: [PublicCatalogBook]
    let nextPageURL: URL?
}

// MARK: - Project Gutenberg OPDS XML Parser

final class GutenbergOPDSParser: NSObject, XMLParserDelegate {
    private static let baseURL = URL(string: "https://www.gutenberg.org")!
    private static let languageSuffixes = [
        " (Chinese)", " (German)", " (French)", " (Spanish)",
        " (Japanese)", " (Italian)", " (Portuguese)", " (Dutch)",
    ]

    private var books: [PublicCatalogBook] = []
    private var seenIDs: Set<Int> = []
    private var nextPageURL: URL?

    private var inEntry = false
    private var currentElement = ""
    private var currentText = ""
    private var entryID: String?
    private var entryTitle: String?
    private var entryContent: String?

    static func parse(data: Data, baseURL: URL = baseURL) -> PublicLibraryPage {
        let delegate = GutenbergOPDSParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return PublicLibraryPage(books: delegate.books, nextPageURL: delegate.nextPageURL)
    }

    static func extractGutenbergID(from idString: String) -> Int? {
        // Matches e.g. "https://www.gutenberg.org/ebooks/1342.opds" or "/ebooks/1342"
        guard let range = idString.range(of: "/ebooks/") else { return nil }
        let tail = idString[range.upperBound...]
        let digits = tail.prefix { $0.isNumber }
        return Int(digits)
    }

    static func cleanTitle(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in languageSuffixes where cleaned.hasSuffix(suffix) {
            cleaned.removeLast(suffix.count)
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned
    }

    static func cleanAuthor(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        // Without an author the feed says "1773 downloads" there.
        if lower == "anonymous" || lower == "various" || lower == "unknown" || lower.hasSuffix(" downloads") {
            return nil
        }
        return trimmed
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        currentText = ""

        if elementName == "entry" {
            inEntry = true
            entryID = nil
            entryTitle = nil
            entryContent = nil
        } else if !inEntry, elementName == "link",
                  attributeDict["rel"] == "next",
                  let href = attributeDict["href"],
                  let resolved = URL(string: href, relativeTo: Self.baseURL)?.absoluteURL {
            nextPageURL = resolved
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inEntry {
            currentText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard inEntry else { return }

        switch elementName {
        case "id":
            entryID = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        case "title":
            entryTitle = currentText
        case "content":
            entryContent = currentText
        case "entry":
            if let idStr = entryID,
               let gutenbergID = Self.extractGutenbergID(from: idStr),
               !seenIDs.contains(gutenbergID),
               let rawTitle = entryTitle {
                let title = Self.cleanTitle(rawTitle)
                if !title.isEmpty {
                    seenIDs.insert(gutenbergID)
                    books.append(PublicCatalogBook(
                        gutenbergID: gutenbergID,
                        title: title,
                        author: Self.cleanAuthor(entryContent)
                    ))
                }
            }
            inEntry = false
        default:
            break
        }
        currentText = ""
    }
}

// MARK: - Live Catalog Service

actor PublicLibraryCatalogService {
    static let shared = PublicLibraryCatalogService()

    private let session: URLSession
    private var cache: [URL: PublicLibraryPage] = [:]

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(category: PublicLibraryCategory, forceRefresh: Bool = false) async throws -> PublicLibraryPage {
        try await fetch(url: category.feedURL, forceRefresh: forceRefresh)
    }

    func search(query: String) async throws -> PublicLibraryPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents(string: "https://www.gutenberg.org/ebooks/search.opds/")!
        components.queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "sort_order", value: "downloads"),
        ]
        guard let url = components.url else {
            return PublicLibraryPage(books: [], nextPageURL: nil)
        }
        return try await fetch(url: url, forceRefresh: false)
    }

    func fetch(url: URL, forceRefresh: Bool = false) async throws -> PublicLibraryPage {
        if !forceRefresh, let cached = cache[url] {
            return cached
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("PagePilot-iOS/2.0 (PublicDomainReader)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let page = GutenbergOPDSParser.parse(data: data, baseURL: url)
        cache[url] = page
        return page
    }
}

// MARK: - Curated Default OPDS Catalogs (Non-China Regions Only)

struct RecommendedOPDSFeed: Identifiable, Equatable {
    let id: String
    let titleKey: String
    let subtitleKey: String
    let url: String
    let iconName: String

    var localizedTitle: String { NSLocalizedString(titleKey, comment: "") }
    var localizedSubtitle: String { NSLocalizedString(subtitleKey, comment: "") }

    func toOPDSFeed() -> OPDSFeed {
        OPDSFeed(title: localizedTitle, url: url)
    }
}

enum RecommendedOPDSCatalogs {
    static let gutenbergRoot = RecommendedOPDSFeed(
        id: "gutenberg_root",
        titleKey: "opds_recommended_gutenberg_title",
        subtitleKey: "opds_recommended_gutenberg_subtitle",
        url: "https://www.gutenberg.org/ebooks.opds/",
        iconName: "globe"
    )

    static let gutenbergChinese = RecommendedOPDSFeed(
        id: "gutenberg_chinese",
        titleKey: "opds_recommended_gutenberg_zh_title",
        subtitleKey: "opds_recommended_gutenberg_zh_subtitle",
        url: "https://www.gutenberg.org/ebooks/search.opds/?query=l.zh&sort_order=downloads",
        iconName: "character.book.closed"
    )

    static let openLibrary = RecommendedOPDSFeed(
        id: "open_library",
        titleKey: "opds_recommended_openlibrary_title",
        subtitleKey: "opds_recommended_openlibrary_subtitle",
        url: "https://openlibrary.org/opds/",
        iconName: "building.columns"
    )

    static let unglueIt = RecommendedOPDSFeed(
        id: "unglue_it",
        titleKey: "opds_recommended_unglueit_title",
        subtitleKey: "opds_recommended_unglueit_subtitle",
        url: "https://unglue.it/api/opds/",
        iconName: "book.pages"
    )

    static let openEdition = RecommendedOPDSFeed(
        id: "open_edition",
        titleKey: "opds_recommended_openedition_title",
        subtitleKey: "opds_recommended_openedition_subtitle",
        url: "https://opds.openedition.org/",
        iconName: "graduationcap"
    )

    static let ebooksGratuits = RecommendedOPDSFeed(
        id: "ebooks_gratuits",
        titleKey: "opds_recommended_ebooksgratuits_title",
        subtitleKey: "opds_recommended_ebooksgratuits_subtitle",
        url: "https://www.ebooksgratuits.com/opds/index.php",
        iconName: "books.vertical"
    )

    /// Returns curated legal public-domain and open-access OPDS feeds ONLY for eligible non-China regions.
    /// Mainland China and restricted storefronts strictly return `[]`.
    static func feeds(isRegionEligible: Bool, language: AppLanguage) -> [RecommendedOPDSFeed] {
        guard isRegionEligible else { return [] }
        switch language {
        case .simplifiedChinese:
            return [gutenbergChinese, gutenbergRoot, openLibrary, unglueIt, openEdition, ebooksGratuits]
        case .french:
            return [ebooksGratuits, openEdition, gutenbergRoot, openLibrary, unglueIt]
        default:
            return [gutenbergRoot, openLibrary, unglueIt, openEdition, ebooksGratuits, gutenbergChinese]
        }
    }

    @MainActor
    static func currentRegionFeeds() -> [RecommendedOPDSFeed] {
        feeds(
            isRegionEligible: PublicLibraryAvailabilityService.shared.isAvailable,
            language: AppAppearancePreferences.language
        )
    }
}
