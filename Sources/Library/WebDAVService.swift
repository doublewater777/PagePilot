//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import Security

// MARK: - Models

enum WebDAVPreset: String, CaseIterable, Identifiable {
    case jianguoyun, alist, synologyNAS, calibre, nextcloud, infinicloud, koofr, pcloud, yandexDisk, custom

    var id: String { rawValue }
    var displayName: String { "webdav_preset_\(spec.key)".localized }
    var setupHint: String { "webdav_hint_\(spec.key)".localized }
    var defaultURLString: String { spec.url }
    var systemImage: String { spec.icon }

    private var spec: (key: String, url: String, icon: String) {
        switch self {
        case .jianguoyun: ("jianguoyun", "https://dav.jianguoyun.com/dav/", "cloud.fill")
        case .alist: ("alist", "http://192.168.1.100:5244/dav/", "square.stack.3d.up.fill")
        case .synologyNAS: ("nas", "http://192.168.1.100:5005/", "externaldrive.connected.to.line.below")
        case .calibre: ("calibre", "http://192.168.1.100:8080/dav/", "books.vertical.fill")
        case .nextcloud: ("nextcloud", "https://cloud.example.com/remote.php/dav/files/username/", "server.rack")
        case .infinicloud: ("infinicloud", "https://your-server.teracloud.jp/dav/", "icloud.fill")
        case .koofr: ("koofr", "https://app.koofr.net/dav/Koofr/", "link.icloud.fill")
        case .pcloud: ("pcloud", "https://webdav.pcloud.com/", "cloud.circle.fill")
        case .yandexDisk: ("yandex", "https://webdav.yandex.com/", "externaldrive.fill.badge.icloud")
        case .custom: ("custom", "https://", "globe")
        }
    }
}

struct WebDAVAccount: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var baseURLString: String
    var username: String
    var presetID: String?

    init(id: UUID = UUID(), name: String, baseURLString: String, username: String, presetID: String? = nil) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.username = username
        self.presetID = presetID
    }

    var baseURL: URL? { WebDAVClient.normalizeServerURL(baseURLString) }
    var hostLabel: String { baseURL?.host ?? baseURLString }
}

struct WebDAVItem: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let href: String
    let url: URL
    let isDirectory: Bool
    let contentLength: Int64?
    let lastModified: String?
    let contentType: String?

    static let supportedBookExtensions: Set<String> = [
        "epub", "pdf", "cbz", "mobi", "azw", "azw3", "prc", "txt", "md", "markdown", "audiobook", "lcpa", "lcpdf", "mp3", "m4b",
    ]

    var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    var isSupportedBook: Bool { !isDirectory && Self.supportedBookExtensions.contains(fileExtension) }
    var formattedSize: String? {
        guard let contentLength, contentLength > 0, !isDirectory else { return nil }
        return ByteCountFormatter.string(fromByteCount: contentLength, countStyle: .file)
    }
}

// MARK: - Errors

enum WebDAVError: LocalizedError, Equatable {
    case invalidServerURL, authenticationFailed, notFound, methodNotAllowed
    case unexpectedStatusCode(Int), networkError(String), invalidXMLResponse, downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "webdav_error_invalid_url".localized
        case .authenticationFailed: return "webdav_error_auth".localized
        case .notFound: return "webdav_error_not_found".localized
        case .methodNotAllowed: return "webdav_error_method_not_allowed".localized
        case .unexpectedStatusCode(let code): return "webdav_error_http_status".localized(code)
        case .networkError(let detail): return "webdav_error_network".localized(detail)
        case .invalidXMLResponse: return "webdav_error_invalid_xml".localized
        case .downloadFailed(let detail): return "webdav_error_download".localized(detail)
        }
    }
}

// MARK: - Keychain & Account Store

enum WebDAVKeychainStore {
    private static let service = "com.panyang.PagePilot.webdav"

    private static func baseQuery(for accountID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
        ]
    }

    static func savePassword(_ password: String, for accountID: UUID) {
        var query = baseQuery(for: accountID)
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty else { return }
        query[kSecValueData as String] = Data(password.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func password(for accountID: UUID) -> String? {
        var query = baseQuery(for: accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func deletePassword(for accountID: UUID) {
        SecItemDelete(baseQuery(for: accountID) as CFDictionary)
    }
}

final class WebDAVAccountStore: ObservableObject {
    static let shared = WebDAVAccountStore()
    static let defaultsKey = "pagepilot_webdav_accounts_v1"

    @Published private(set) var accounts: [WebDAVAccount] = []
    private let defaults: UserDefaults
    private let usesKeychain: Bool

    init(defaults: UserDefaults = .standard, usesKeychain: Bool = true) {
        self.defaults = defaults
        self.usesKeychain = usesKeychain
        self.accounts = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode([WebDAVAccount].self, from: $0) } ?? []
    }

    func save(_ account: WebDAVAccount, password: String) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) { accounts[index] = account }
        else { accounts.append(account) }
        persistAccounts()
        if usesKeychain { WebDAVKeychainStore.savePassword(password, for: account.id) }
    }

    func delete(_ account: WebDAVAccount) {
        accounts.removeAll { $0.id == account.id }
        persistAccounts()
        if usesKeychain { WebDAVKeychainStore.deletePassword(for: account.id) }
    }

    func password(for account: WebDAVAccount) -> String {
        usesKeychain ? (WebDAVKeychainStore.password(for: account.id) ?? "") : ""
    }

    private func persistAccounts() {
        if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

// MARK: - WebDAV Client (RFC 4918 PROPFIND + GET)

enum WebDAVClient {

    private static let propfindBody = Data("""
    <?xml version="1.0" encoding="utf-8" ?>
    <D:propfind xmlns:D="DAV:">
      <D:prop>
        <D:displayname/><D:resourcetype/><D:getcontentlength/><D:getcontenttype/><D:getlastmodified/>
      </D:prop>
    </D:propfind>
    """.utf8)

    static func normalizeServerURL(_ raw: String) -> URL? {
        guard var trimmed = raw.trimmedNonEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "https://\(trimmed)" }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        if components.path.isEmpty { components.path = "/" }
        else if !components.path.hasSuffix("/") { components.path += "/" }
        return components.url
    }

    static func authorizationHeader(username: String, password: String) -> String? {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty || !password.isEmpty else { return nil }
        return "Basic \(Data("\(user):\(password)".utf8).base64EncodedString())"
    }

    static func testConnection(serverURL: URL, username: String, password: String, session: URLSession = .shared) async throws {
        var request = makePropfindRequest(url: serverURL, depth: "0", username: username, password: password)
        request.timeoutInterval = 15
        let (_, response) = try await perform(request, session: session)
        try validateStatus(response.statusCode, mapMethodNotAllowed: true)
    }

    static func listDirectory(at directoryURL: URL, username: String, password: String, session: URLSession = .shared) async throws -> [WebDAVItem] {
        let normalizedDir = ensureTrailingSlash(directoryURL)
        let request = makePropfindRequest(url: normalizedDir, depth: "1", username: username, password: password)
        let (data, response) = try await perform(request, session: session)
        try validateStatus(response.statusCode, mapMethodNotAllowed: true)
        return try parsePropfindXML(data, directoryURL: ensureTrailingSlash(response.url ?? normalizedDir))
    }

    static func downloadFile(_ item: WebDAVItem, username: String, password: String, session: URLSession = .shared) async throws -> URL {
        var request = URLRequest(url: item.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.httpMethod = "GET"
        if let auth = authorizationHeader(username: username, password: password) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }

        let tempURL: URL
        let response: URLResponse
        do { (tempURL, response) = try await session.download(for: request) }
        catch { throw WebDAVError.downloadFailed(error.localizedDescription) }

        let fm = FileManager.default
        guard let http = response as? HTTPURLResponse else {
            try? fm.removeItem(at: tempURL)
            throw WebDAVError.downloadFailed("Invalid HTTP response")
        }
        do {
            try validateStatus(http.statusCode, mapMethodNotAllowed: false)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }

        let stagingDir = fm.temporaryDirectory.appendingPathComponent("PagePilotWebDAV-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let sanitized = item.name.sanitizedPathComponent
        let finalName = sanitized.isEmpty ? "Book.\(item.fileExtension.isEmpty ? "epub" : item.fileExtension)" : sanitized
        let destination = stagingDir.appendingPathComponent(finalName)
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: tempURL, to: destination)
        return destination
    }

    // MARK: - RFC 4918 XML Parser

    static func parsePropfindXML(_ data: Data, directoryURL: URL) throws -> [WebDAVItem] {
        let delegate = WebDAVPropfindXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else { throw WebDAVError.invalidXMLResponse }

        let currentPath = canonicalPath(directoryURL.path)
        return delegate.responses.compactMap { raw -> WebDAVItem? in
            guard !raw.href.isEmpty, let resolved = resolveHref(raw.href, relativeTo: directoryURL),
                  canonicalPath(resolved.path) != currentPath else { return nil }
            let fallbackName = resolved.lastPathComponent.removingPercentEncoding ?? resolved.lastPathComponent
            let name = raw.displayName?.trimmedNonEmpty ?? fallbackName
            guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
            let finalURL = raw.isCollection ? ensureTrailingSlash(resolved) : resolved
            return WebDAVItem(
                id: finalURL.absoluteString, name: name, href: raw.href, url: finalURL,
                isDirectory: raw.isCollection, contentLength: raw.contentLength,
                lastModified: raw.lastModified, contentType: raw.contentType
            )
        }.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Private Helpers

    private static func makePropfindRequest(url: URL, depth: String, username: String, password: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "PROPFIND"
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let auth = authorizationHeader(username: username, password: password) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = propfindBody
        return request
    }

    private static func perform(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw WebDAVError.networkError(error.localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.networkError("Invalid HTTP response") }
        return (data, http)
    }

    private static func validateStatus(_ statusCode: Int, mapMethodNotAllowed: Bool) throws {
        switch statusCode {
        case 200...299: return
        case 401, 403: throw WebDAVError.authenticationFailed
        case 404: throw WebDAVError.notFound
        case 405 where mapMethodNotAllowed: throw WebDAVError.methodNotAllowed
        default: throw WebDAVError.unexpectedStatusCode(statusCode)
        }
    }

    private static func ensureTrailingSlash(_ url: URL) -> URL {
        url.absoluteString.hasSuffix("/") ? url : url.appendingPathComponent("", isDirectory: true)
    }

    private static func canonicalPath(_ path: String) -> String {
        "/" + (path.removingPercentEncoding ?? path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func resolveHref(_ href: String, relativeTo baseURL: URL) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
            ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
                .flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL }
    }
}

// MARK: - XMLParser Delegate

private final class WebDAVPropfindXMLDelegate: NSObject, XMLParserDelegate {
    struct RawResponse {
        var href = ""
        var displayName: String?
        var isCollection = false
        var contentLength: Int64?
        var lastModified: String?
        var contentType: String?
    }

    var responses: [RawResponse] = []
    private var currentResponse: RawResponse?
    private var insideResourceType = false
    private var currentText = ""

    private static func localName(of name: String) -> String {
        (name.lastIndex(of: ":").map { String(name[name.index(after: $0)...]) } ?? name).lowercased()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = Self.localName(of: elementName)
        currentText = ""
        switch local {
        case "response": currentResponse = RawResponse()
        case "resourcetype": insideResourceType = true
        case "collection" where insideResourceType: currentResponse?.isCollection = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch Self.localName(of: elementName) {
        case "href" where currentResponse?.href.isEmpty == true: currentResponse?.href = trimmed
        case "displayname" where !trimmed.isEmpty: currentResponse?.displayName = trimmed
        case "getcontentlength": if let len = Int64(trimmed) { currentResponse?.contentLength = len }
        case "getlastmodified" where !trimmed.isEmpty: currentResponse?.lastModified = trimmed
        case "getcontenttype" where !trimmed.isEmpty: currentResponse?.contentType = trimmed
        case "resourcetype": insideResourceType = false
        case "response":
            if let response = currentResponse { responses.append(response) }
            currentResponse = nil
        default: break
        }
        currentText = ""
    }
}
