//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import StoreKit

// MARK: - Regional Compliance Gating (Fail-Closed Allowlist)

/// Fail-closed App Store storefront eligibility for the built-in Public Domain Library.
/// Mainland China (`CHN` / `CN`) and restricted jurisdictions are always excluded.
enum PublicLibraryRegionPolicy {
    static let allowedStorefrontCodes: Set<String> = [
        "USA", "CAN",
        "GBR", "IRL", "DEU", "FRA", "ESP", "ITA", "NLD", "BEL",
        "CHE", "AUT", "SWE", "NOR", "DNK", "FIN", "PRT", "POL", "CZE", "LUX", "GRC",
        "AUS", "NZL",
        "JPN", "KOR", "SGP", "TWN", "HKG",
    ]

    static let alpha2ToAlpha3: [String: String] = [
        "US": "USA", "CA": "CAN",
        "GB": "GBR", "IE": "IRL", "DE": "DEU", "FR": "FRA", "ES": "ESP", "IT": "ITA",
        "NL": "NLD", "BE": "BEL", "CH": "CHE", "AT": "AUT", "SE": "SWE", "NO": "NOR",
        "DK": "DNK", "FI": "FIN", "PT": "PRT", "PL": "POL", "CZ": "CZE", "LU": "LUX", "GR": "GRC",
        "AU": "AUS", "NZ": "NZL",
        "JP": "JPN", "KR": "KOR", "SG": "SGP", "TW": "TWN", "HK": "HKG",
    ]

    /// Authoritative storefront takes precedence over device locale; unknown/empty fails closed.
    static func isEligible(storefrontCountryCode: String?, localeRegionCode: String?) -> Bool {
        guard let raw = (storefrontCountryCode?.trimmedNonEmpty ?? localeRegionCode?.trimmedNonEmpty)?.uppercased() else {
            return false
        }
        let normalized = raw.count == 2 ? (alpha2ToAlpha3[raw] ?? raw) : raw
        return allowedStorefrontCodes.contains(normalized)
    }
}

/// Live observer of App Store storefront eligibility (starts fail-closed until StoreKit resolves).
@MainActor
final class PublicLibraryAvailabilityService: ObservableObject {
    static let shared = PublicLibraryAvailabilityService()

    @Published private(set) var isAvailable: Bool = false
    @Published private(set) var resolvedCountryCode: String?

    private var storefrontTask: Task<Void, Never>?
    private var hasStarted = false

    private init() {
        #if DEBUG
        if let overrideCode = Self.debugRegionOverride() {
            apply(storefrontCode: overrideCode, localeCode: nil)
            return
        }
        #endif
        start()
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        #if DEBUG
        if ProcessInfo.processInfo.environment["PAGEPILOT_RC_LOCAL_STOREKIT"] == "1" { return }
        if let overrideCode = Self.debugRegionOverride() {
            apply(storefrontCode: overrideCode, localeCode: nil)
            return
        }
        #endif

        storefrontTask = Task { [weak self] in
            let current = await Storefront.current
            guard !Task.isCancelled else { return }
            self?.apply(storefrontCode: current?.countryCode, localeCode: Locale.current.region?.identifier)
            for await updated in Storefront.updates {
                guard !Task.isCancelled else { break }
                self?.apply(storefrontCode: updated.countryCode, localeCode: Locale.current.region?.identifier)
            }
        }
    }

    private func apply(storefrontCode: String?, localeCode: String?) {
        let eligible = PublicLibraryRegionPolicy.isEligible(storefrontCountryCode: storefrontCode, localeRegionCode: localeCode)
        resolvedCountryCode = storefrontCode ?? localeCode
        if isAvailable != eligible { isAvailable = eligible }
    }

    #if DEBUG
    static func debugRegionOverride() -> String? {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-PublicLibraryRegion"), idx + 1 < args.count { return args[idx + 1] }
        return UserDefaults.standard.string(forKey: "debug_public_library_region")?.trimmedNonEmpty
    }
    #endif
}

// MARK: - Public Domain Catalog Models

struct PublicCatalogBook: Identifiable, Hashable, Sendable {
    let gutenbergID: Int
    let title: String
    let author: String?

    var id: Int { gutenbergID }
    var coverURL: URL { URL(string: "https://www.gutenberg.org/cache/epub/\(gutenbergID)/pg\(gutenbergID).cover.medium.jpg")! }
    var epubURL: URL { URL(string: "https://www.gutenberg.org/ebooks/\(gutenbergID).epub3.images")! }
    var fallbackEpubURL: URL { URL(string: "https://www.gutenberg.org/ebooks/\(gutenbergID).epub.noimages")! }
    var sourcePageURL: URL { URL(string: "https://www.gutenberg.org/ebooks/\(gutenbergID)")! }
}

enum PublicLibraryCategory: String, CaseIterable, Identifiable {
    case popular, chinese, german, french, spanish, fiction, scifi, philosophy, history

    var id: String { rawValue }
    var localizedTitle: String { "public_library_cat_\(rawValue)".localized }

    var feedURL: URL {
        let query: String? = switch self {
        case .popular: nil
        case .chinese: "l.zh"
        case .german: "l.de"
        case .french: "l.fr"
        case .spanish: "l.es"
        case .fiction: "fiction"
        case .scifi: "science+fiction"
        case .philosophy: "philosophy"
        case .history: "history"
        }
        let suffix = query.map { "query=\($0)&" } ?? ""
        return URL(string: "https://www.gutenberg.org/ebooks/search.opds/?\(suffix)sort_order=downloads")!
    }

    static func ordered(for language: AppLanguage) -> [PublicLibraryCategory] {
        let base: [PublicLibraryCategory] = [.popular, .fiction, .scifi, .philosophy, .history]
        switch language {
        case .simplifiedChinese: return [.chinese] + base
        case .german: return [.german] + base
        case .french: return [.french] + base
        case .spanish: return [.spanish] + base
        case .english: return base + [.chinese]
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

    private let resolveBaseURL: URL
    private var books: [PublicCatalogBook] = []
    private var seenIDs: Set<Int> = []
    private var nextPageURL: URL?
    private var inEntry = false
    private var currentText = ""
    private var entryID: String?
    private var entryTitle: String?
    private var entryContent: String?

    private init(baseURL: URL) { self.resolveBaseURL = baseURL }

    static func parse(data: Data, baseURL: URL = baseURL) -> PublicLibraryPage {
        let delegate = GutenbergOPDSParser(baseURL: baseURL)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return PublicLibraryPage(books: delegate.books, nextPageURL: delegate.nextPageURL)
    }

    static func extractGutenbergID(from idString: String) -> Int? {
        guard let range = idString.range(of: "/ebooks/") else { return nil }
        return Int(idString[range.upperBound...].prefix(while: \.isNumber))
    }

    static func cleanTitle(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in languageSuffixes where cleaned.hasSuffix(suffix) {
            cleaned = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned
    }

    static func cleanAuthor(_ raw: String?) -> String? {
        guard let trimmed = raw?.replacingOccurrences(of: "\n", with: " ").trimmedNonEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower == "anonymous" || lower == "various" || lower == "unknown" || lower.hasSuffix(" downloads") { return nil }
        return trimmed
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentText = ""
        if elementName == "entry" {
            inEntry = true
            entryID = nil; entryTitle = nil; entryContent = nil
        } else if !inEntry, elementName == "link", attributeDict["rel"] == "next",
                  let href = attributeDict["href"],
                  let resolved = URL(string: href, relativeTo: resolveBaseURL)?.absoluteURL {
            nextPageURL = resolved
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inEntry { currentText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inEntry else { return }
        switch elementName {
        case "id": entryID = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        case "title": entryTitle = currentText
        case "content": entryContent = currentText
        case "entry":
            if let idStr = entryID, let gutenbergID = Self.extractGutenbergID(from: idStr),
               !seenIDs.contains(gutenbergID), let rawTitle = entryTitle {
                let title = Self.cleanTitle(rawTitle)
                if !title.isEmpty {
                    seenIDs.insert(gutenbergID)
                    books.append(PublicCatalogBook(gutenbergID: gutenbergID, title: title, author: Self.cleanAuthor(entryContent)))
                }
            }
            inEntry = false
        default: break
        }
        currentText = ""
    }
}

// MARK: - Live Catalog Service

actor PublicLibraryCatalogService {
    static let shared = PublicLibraryCatalogService()

    private let session: URLSession
    private var cache: [URL: PublicLibraryPage] = [:]

    init(session: URLSession = .shared) { self.session = session }

    func fetch(category: PublicLibraryCategory, startIndex: Int = 1, forceRefresh: Bool = false) async throws -> PublicLibraryPage {
        var url = category.feedURL
        if startIndex > 1, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            comps.queryItems = (comps.queryItems ?? []).filter { $0.name != "start_index" }
                + [URLQueryItem(name: "start_index", value: String(startIndex))]
            url = comps.url ?? url
        }
        return try await fetch(url: url, forceRefresh: forceRefresh)
    }

    func allCachedBooks() -> [PublicCatalogBook] {
        var seen = Set<Int>()
        return cache.values.flatMap(\.books).filter { seen.insert($0.gutenbergID).inserted }
    }

    func search(query: String, startIndex: Int = 1, timeout: TimeInterval = 15) async throws -> PublicLibraryPage {
        var comps = URLComponents(string: "https://www.gutenberg.org/ebooks/search.opds/")!
        comps.queryItems = [
            URLQueryItem(name: "query", value: query.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "sort_order", value: "downloads"),
        ] + (startIndex > 1 ? [URLQueryItem(name: "start_index", value: String(startIndex))] : [])
        guard let url = comps.url else { return PublicLibraryPage(books: [], nextPageURL: nil) }
        return try await fetch(url: url, forceRefresh: false, timeout: timeout)
    }

    func fetch(url: URL, forceRefresh: Bool = false, timeout: TimeInterval = 15) async throws -> PublicLibraryPage {
        if !forceRefresh, let cached = cache[url] { return cached }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        // Avoid HTTP/3 QUIC stalls on Varnish/proxy edges when multiplexing OPDS requests.
        request.assumesHTTP3Capable = false
        request.setValue("PagePilot-iOS/3.0 (PublicDomainReader)", forHTTPHeaderField: "User-Agent")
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

    var localizedTitle: String { titleKey.localized }
    var localizedSubtitle: String { subtitleKey.localized }
    func toOPDSFeed() -> OPDSFeed { OPDSFeed(title: localizedTitle, url: url) }
}

enum RecommendedOPDSCatalogs {
    private static func make(_ id: String, key: String, url: String, icon: String) -> RecommendedOPDSFeed {
        RecommendedOPDSFeed(id: id, titleKey: "opds_recommended_\(key)_title", subtitleKey: "opds_recommended_\(key)_subtitle", url: url, iconName: icon)
    }

    static let gutenbergRoot = make("gutenberg_root", key: "gutenberg", url: "https://www.gutenberg.org/ebooks.opds/", icon: "globe")
    static let gutenbergChinese = make("gutenberg_chinese", key: "gutenberg_zh", url: "https://www.gutenberg.org/ebooks/search.opds/?query=l.zh&sort_order=downloads", icon: "character.book.closed")
    static let openLibrary = make("open_library", key: "openlibrary", url: "https://openlibrary.org/opds/", icon: "building.columns")
    static let unglueIt = make("unglue_it", key: "unglueit", url: "https://unglue.it/api/opds/", icon: "book.pages")
    static let openEdition = make("open_edition", key: "openedition", url: "https://opds.openedition.org/", icon: "graduationcap")
    static let ebooksGratuits = make("ebooks_gratuits", key: "ebooksgratuits", url: "https://www.ebooksgratuits.com/opds/index.php", icon: "books.vertical")

    /// Curated legal public-domain/open-access OPDS feeds for eligible non-China regions only.
    static func feeds(isRegionEligible: Bool, language: AppLanguage) -> [RecommendedOPDSFeed] {
        guard isRegionEligible else { return [] }
        switch language {
        case .simplifiedChinese: return [gutenbergChinese, gutenbergRoot, openLibrary, unglueIt, openEdition, ebooksGratuits]
        case .french: return [ebooksGratuits, openEdition, gutenbergRoot, openLibrary, unglueIt]
        default: return [gutenbergRoot, openLibrary, unglueIt, openEdition, ebooksGratuits, gutenbergChinese]
        }
    }

    @MainActor
    static func currentRegionFeeds() -> [RecommendedOPDSFeed] {
        feeds(isRegionEligible: PublicLibraryAvailabilityService.shared.isAvailable, language: AppAppearancePreferences.language)
    }
}
