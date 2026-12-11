//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import Security

// MARK: - Models

enum WebDAVPreset: String, CaseIterable, Identifiable {
    case jianguoyun
    case alist
    case synologyNAS
    case calibre
    case nextcloud
    case infinicloud
    case koofr
    case pcloud
    case yandexDisk
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jianguoyun:
            return NSLocalizedString("webdav_preset_jianguoyun", comment: "")
        case .alist:
            return NSLocalizedString("webdav_preset_alist", comment: "")
        case .synologyNAS:
            return NSLocalizedString("webdav_preset_nas", comment: "")
        case .calibre:
            return NSLocalizedString("webdav_preset_calibre", comment: "")
        case .nextcloud:
            return NSLocalizedString("webdav_preset_nextcloud", comment: "")
        case .infinicloud:
            return NSLocalizedString("webdav_preset_infinicloud", comment: "")
        case .koofr:
            return NSLocalizedString("webdav_preset_koofr", comment: "")
        case .pcloud:
            return NSLocalizedString("webdav_preset_pcloud", comment: "")
        case .yandexDisk:
            return NSLocalizedString("webdav_preset_yandex", comment: "")
        case .custom:
            return NSLocalizedString("webdav_preset_custom", comment: "")
        }
    }

    var defaultURLString: String {
        switch self {
        case .jianguoyun:
            return "https://dav.jianguoyun.com/dav/"
        case .alist:
            return "http://192.168.1.100:5244/dav/"
        case .synologyNAS:
            return "http://192.168.1.100:5005/"
        case .calibre:
            return "http://192.168.1.100:8080/dav/"
        case .nextcloud:
            return "https://cloud.example.com/remote.php/dav/files/username/"
        case .infinicloud:
            return "https://your-server.teracloud.jp/dav/"
        case .koofr:
            return "https://app.koofr.net/dav/Koofr/"
        case .pcloud:
            return "https://webdav.pcloud.com/"
        case .yandexDisk:
            return "https://webdav.yandex.com/"
        case .custom:
            return "https://"
        }
    }

    var setupHint: String {
        switch self {
        case .jianguoyun:
            return NSLocalizedString("webdav_hint_jianguoyun", comment: "")
        case .alist:
            return NSLocalizedString("webdav_hint_alist", comment: "")
        case .synologyNAS:
            return NSLocalizedString("webdav_hint_nas", comment: "")
        case .calibre:
            return NSLocalizedString("webdav_hint_calibre", comment: "")
        case .nextcloud:
            return NSLocalizedString("webdav_hint_nextcloud", comment: "")
        case .infinicloud:
            return NSLocalizedString("webdav_hint_infinicloud", comment: "")
        case .koofr:
            return NSLocalizedString("webdav_hint_koofr", comment: "")
        case .pcloud:
            return NSLocalizedString("webdav_hint_pcloud", comment: "")
        case .yandexDisk:
            return NSLocalizedString("webdav_hint_yandex", comment: "")
        case .custom:
            return NSLocalizedString("webdav_hint_custom", comment: "")
        }
    }

    var systemImage: String {
        switch self {
        case .jianguoyun:
            return "cloud.fill"
        case .alist:
            return "square.stack.3d.up.fill"
        case .synologyNAS:
            return "externaldrive.connected.to.line.below"
        case .calibre:
            return "books.vertical.fill"
        case .nextcloud:
            return "server.rack"
        case .infinicloud:
            return "icloud.fill"
        case .koofr:
            return "link.icloud.fill"
        case .pcloud:
            return "cloud.circle.fill"
        case .yandexDisk:
            return "externaldrive.fill.badge.icloud"
        case .custom:
            return "globe"
        }
    }
}

struct WebDAVAccount: Codable, Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var baseURLString: String
    var username: String
    var presetID: String?

    init(
        id: UUID = UUID(),
        name: String,
        baseURLString: String,
        username: String,
        presetID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.username = username
        self.presetID = presetID
    }

    var baseURL: URL? {
        WebDAVClient.normalizeServerURL(baseURLString)
    }

    var hostLabel: String {
        baseURL?.host ?? baseURLString
    }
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

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    static let supportedBookExtensions: Set<String> = [
        "epub", "pdf", "cbz", "txt", "md", "markdown",
        "audiobook", "lcpa", "lcpdf", "mp3", "m4b",
    ]

    var isSupportedBook: Bool {
        !isDirectory && Self.supportedBookExtensions.contains(fileExtension)
    }

    var formattedSize: String? {
        guard let contentLength, contentLength > 0, !isDirectory else { return nil }
        return ByteCountFormatter.string(fromByteCount: contentLength, countStyle: .file)
    }
}

// MARK: - Errors

enum WebDAVError: LocalizedError, Equatable {
    case invalidServerURL
    case authenticationFailed
    case notFound
    case methodNotAllowed
    case unexpectedStatusCode(Int)
    case networkError(String)
    case invalidXMLResponse
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return NSLocalizedString("webdav_error_invalid_url", comment: "")
        case .authenticationFailed:
            return NSLocalizedString("webdav_error_auth", comment: "")
        case .notFound:
            return NSLocalizedString("webdav_error_not_found", comment: "")
        case .methodNotAllowed:
            return NSLocalizedString("webdav_error_method_not_allowed", comment: "")
        case .unexpectedStatusCode(let code):
            return String(format: NSLocalizedString("webdav_error_http_status", comment: ""), code)
        case .networkError(let detail):
            return String(format: NSLocalizedString("webdav_error_network", comment: ""), detail)
        case .invalidXMLResponse:
            return NSLocalizedString("webdav_error_invalid_xml", comment: "")
        case .downloadFailed(let detail):
            return String(format: NSLocalizedString("webdav_error_download", comment: ""), detail)
        }
    }
}

// MARK: - Keychain Password Store

enum WebDAVKeychainStore {
    private static let service = "com.panyang.PagePilot.webdav"

    static func savePassword(_ password: String, for accountID: UUID) {
        let accountKey = accountID.uuidString
        let data = Data(password.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
        ]
        SecItemDelete(query as CFDictionary)

        guard !password.isEmpty else { return }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    static func password(for accountID: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func deletePassword(for accountID: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Account Store

final class WebDAVAccountStore: ObservableObject {
    static let shared = WebDAVAccountStore()
    static let defaultsKey = "pagepilot_webdav_accounts_v1"

    @Published private(set) var accounts: [WebDAVAccount] = []

    private let defaults: UserDefaults
    private let usesKeychain: Bool

    init(defaults: UserDefaults = .standard, usesKeychain: Bool = true) {
        self.defaults = defaults
        self.usesKeychain = usesKeychain
        self.accounts = Self.loadAccounts(from: defaults)
    }

    func save(_ account: WebDAVAccount, password: String) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }
        persistAccounts()
        if usesKeychain {
            WebDAVKeychainStore.savePassword(password, for: account.id)
        }
    }

    func delete(_ account: WebDAVAccount) {
        accounts.removeAll { $0.id == account.id }
        persistAccounts()
        if usesKeychain {
            WebDAVKeychainStore.deletePassword(for: account.id)
        }
    }

    func password(for account: WebDAVAccount) -> String {
        guard usesKeychain else { return "" }
        return WebDAVKeychainStore.password(for: account.id) ?? ""
    }

    private func persistAccounts() {
        if let data = try? JSONEncoder().encode(accounts) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    private static func loadAccounts(from defaults: UserDefaults) -> [WebDAVAccount] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([WebDAVAccount].self, from: data) else {
            return []
        }
        return decoded
    }
}

// MARK: - WebDAV Client (RFC 4918 PROPFIND + GET)

enum WebDAVClient {

    private static let propfindBody = """
    <?xml version="1.0" encoding="utf-8" ?>
    <D:propfind xmlns:D="DAV:">
      <D:prop>
        <D:displayname/>
        <D:resourcetype/>
        <D:getcontentlength/>
        <D:getcontenttype/>
        <D:getlastmodified/>
      </D:prop>
    </D:propfind>
    """

    static func normalizeServerURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://\(trimmed)"
        }
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        if components.path.isEmpty {
            components.path = "/"
        } else if !components.path.hasSuffix("/") {
            components.path += "/"
        }
        return components.url
    }

    static func authorizationHeader(username: String, password: String) -> String? {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty || !password.isEmpty else { return nil }
        let raw = "\(user):\(password)"
        guard let data = raw.data(using: .utf8) else { return nil }
        return "Basic \(data.base64EncodedString())"
    }

    /// Tests server connectivity and credentials using `PROPFIND` with `Depth: 0`.
    static func testConnection(
        serverURL: URL,
        username: String,
        password: String,
        session: URLSession = .shared
    ) async throws {
        var request = makePropfindRequest(
            url: serverURL,
            depth: "0",
            username: username,
            password: password
        )
        request.timeoutInterval = 15

        let (_, response) = try await perform(request, session: session)
        try validatePropfindStatus(response.statusCode)
    }

    /// Lists subdirectories and files inside `directoryURL` using `PROPFIND` with `Depth: 1`.
    static func listDirectory(
        at directoryURL: URL,
        username: String,
        password: String,
        session: URLSession = .shared
    ) async throws -> [WebDAVItem] {
        let normalizedDir = ensureTrailingSlash(directoryURL)
        let request = makePropfindRequest(
            url: normalizedDir,
            depth: "1",
            username: username,
            password: password
        )
        let (data, response) = try await perform(request, session: session)
        try validatePropfindStatus(response.statusCode)

        let resolvedBase = ensureTrailingSlash(response.url ?? normalizedDir)
        return try parsePropfindXML(data, directoryURL: resolvedBase)
    }

    /// Downloads a remote WebDAV file into a temporary directory preserving its original filename.
    static func downloadFile(
        _ item: WebDAVItem,
        username: String,
        password: String,
        session: URLSession = .shared
    ) async throws -> URL {
        var request = URLRequest(url: item.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.httpMethod = "GET"
        if let auth = authorizationHeader(username: username, password: password) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }

        let tempURL: URL
        let response: URLResponse
        do {
            (tempURL, response) = try await session.download(for: request)
        } catch {
            throw WebDAVError.downloadFailed(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: tempURL)
            throw WebDAVError.downloadFailed("Invalid HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            if http.statusCode == 401 || http.statusCode == 403 {
                throw WebDAVError.authenticationFailed
            }
            if http.statusCode == 404 {
                throw WebDAVError.notFound
            }
            throw WebDAVError.unexpectedStatusCode(http.statusCode)
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PagePilotWebDAV-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let sanitizedName = item.name.sanitizedPathComponent
        let finalName = sanitizedName.isEmpty ? "Book.\(item.fileExtension.isEmpty ? "epub" : item.fileExtension)" : sanitizedName
        let destination = stagingDir.appendingPathComponent(finalName)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tempURL, to: destination)
        return destination
    }

    // MARK: - Pure RFC 4918 XML Parser (Unit-Testable)

    static func parsePropfindXML(_ data: Data, directoryURL: URL) throws -> [WebDAVItem] {
        let delegate = WebDAVPropfindXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            throw WebDAVError.invalidXMLResponse
        }

        let currentNormalizedPath = canonicalPath(directoryURL.path)
        var items: [WebDAVItem] = []

        for raw in delegate.responses {
            guard !raw.href.isEmpty,
                  let resolvedURL = resolveHref(raw.href, relativeTo: directoryURL) else {
                continue
            }
            // Skip the queried directory itself.
            let itemNormalizedPath = canonicalPath(resolvedURL.path)
            if itemNormalizedPath == currentNormalizedPath {
                continue
            }

            let decodedLastComponent = resolvedURL.lastPathComponent
                .removingPercentEncoding ?? resolvedURL.lastPathComponent
            let displayName = raw.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (displayName?.isEmpty == false) ? displayName! : decodedLastComponent
            guard !name.isEmpty, !name.hasPrefix(".") else { continue }

            let finalURL = raw.isCollection ? ensureTrailingSlash(resolvedURL) : resolvedURL
            items.append(
                WebDAVItem(
                    id: finalURL.absoluteString,
                    name: name,
                    href: raw.href,
                    url: finalURL,
                    isDirectory: raw.isCollection,
                    contentLength: raw.contentLength,
                    lastModified: raw.lastModified,
                    contentType: raw.contentType
                )
            )
        }

        return items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Private Helpers

    private static func makePropfindRequest(
        url: URL,
        depth: String,
        username: String,
        password: String
    ) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "PROPFIND"
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let auth = authorizationHeader(username: username, password: password) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = Data(propfindBody.utf8)
        return request
    }

    private static func perform(_ request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw WebDAVError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw WebDAVError.networkError("Invalid HTTP response")
        }
        return (data, http)
    }

    private static func validatePropfindStatus(_ statusCode: Int) throws {
        switch statusCode {
        case 200...299:
            return
        case 401, 403:
            throw WebDAVError.authenticationFailed
        case 404:
            throw WebDAVError.notFound
        case 405:
            throw WebDAVError.methodNotAllowed
        default:
            throw WebDAVError.unexpectedStatusCode(statusCode)
        }
    }

    private static func ensureTrailingSlash(_ url: URL) -> URL {
        guard !url.absoluteString.hasSuffix("/") else { return url }
        return url.appendingPathComponent("", isDirectory: true)
    }

    private static func canonicalPath(_ path: String) -> String {
        let decoded = path.removingPercentEncoding ?? path
        let trimmed = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "/" + trimmed
    }

    private static func resolveHref(_ href: String, relativeTo baseURL: URL) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL {
            return direct
        }
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let fallback = URL(string: encoded, relativeTo: baseURL)?.absoluteURL {
            return fallback
        }
        return nil
    }
}

// MARK: - XMLParser Delegate

private final class WebDAVPropfindXMLDelegate: NSObject, XMLParserDelegate {
    struct RawResponse {
        var href: String = ""
        var displayName: String?
        var isCollection: Bool = false
        var contentLength: Int64?
        var lastModified: String?
        var contentType: String?
    }

    var responses: [RawResponse] = []

    private var currentResponse: RawResponse?
    private var insideResourceType = false
    private var currentElementLocalName = ""
    private var currentText = ""

    private static func localName(of elementName: String) -> String {
        if let colon = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: colon)...]).lowercased()
        }
        return elementName.lowercased()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = Self.localName(of: elementName)
        currentElementLocalName = local
        currentText = ""

        if local == "response" {
            currentResponse = RawResponse()
        } else if local == "resourcetype" {
            insideResourceType = true
        } else if local == "collection", insideResourceType {
            currentResponse?.isCollection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = Self.localName(of: elementName)
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch local {
        case "href":
            if currentResponse?.href.isEmpty == true {
                currentResponse?.href = trimmed
            }
        case "displayname":
            if !trimmed.isEmpty {
                currentResponse?.displayName = trimmed
            }
        case "getcontentlength":
            if let len = Int64(trimmed) {
                currentResponse?.contentLength = len
            }
        case "getlastmodified":
            if !trimmed.isEmpty {
                currentResponse?.lastModified = trimmed
            }
        case "getcontenttype":
            if !trimmed.isEmpty {
                currentResponse?.contentType = trimmed
            }
        case "resourcetype":
            insideResourceType = false
        case "response":
            if let response = currentResponse {
                responses.append(response)
            }
            currentResponse = nil
        default:
            break
        }

        currentText = ""
        currentElementLocalName = ""
    }
}
