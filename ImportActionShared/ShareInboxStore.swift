//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Stages files shared via the iOS Action Extension inside the shared App Group container
/// so the host app can import them reliably without hitting extension memory limits.
struct ShareInboxStore {
    static let appGroupIdentifier = "group.com.panyang.PagePilot"
    static let deepLinkScheme = "pagepilot"
    static let importInboxHost = "import-inbox"
    static let importWebHost = "import-web"
    static let inboxFolderName = "ShareInbox"
    static let maxStagingFileBytes: Int64 = 500 * 1024 * 1024
    static let staleBatchMaxAge: TimeInterval = 24 * 60 * 60

    static let supportedFileExtensions: Set<String> = [
        "epub", "pdf", "txt", "md", "markdown", "mdown", "mkd",
        "mobi", "azw", "azw3", "prc",
        "cbz", "lcpdf", "webpub", "lcpl", "audiobook", "lcpa", "zab", "zip",
        "mp3", "m4a", "m4b", "aac", "wav",
    ]

    enum StoreError: Error, Equatable {
        case appGroupUnavailable
        case unreadableFile
        case fileTooLarge(Int64)
        case emptyPayload
    }

    static let shared = ShareInboxStore(
        inboxDirectory: FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(inboxFolderName, isDirectory: true)
    )

    let inboxDirectory: URL?
    private let fileManager: FileManager

    init(inboxDirectory: URL?, fileManager: FileManager = .default) {
        self.inboxDirectory = inboxDirectory
        self.fileManager = fileManager
    }

    var isAvailable: Bool { inboxDirectory != nil }

    // MARK: - Staging (Action Extension)

    @discardableResult
    func stageFile(
        from sourceURL: URL,
        preferredFilename: String? = nil,
        batchID: String = UUID().uuidString
    ) throws -> URL {
        guard let inboxDirectory else { throw StoreError.appGroupUnavailable }

        let values = try? sourceURL.resourceValues(forKeys: [.isRegularFileKey, .isPackageKey, .fileSizeKey])
        if values?.isRegularFile == false, values?.isPackage != true {
            throw StoreError.unreadableFile
        }
        if let size = values?.fileSize, Int64(size) > Self.maxStagingFileBytes {
            throw StoreError.fileTooLarge(Int64(size))
        }

        let batchDirectory = try ensureBatchDirectory(in: inboxDirectory, batchID: batchID)
        let sourceExtension = sourceURL.pathExtension
        let desiredName = Self.sanitizeFilename(
            preferredFilename ?? sourceURL.lastPathComponent,
            fallbackExtension: sourceExtension
        )
        let destinationURL = uniqueDestinationURL(in: batchDirectory, desiredFilename: desiredName)
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    @discardableResult
    func stageData(
        _ data: Data,
        filename: String,
        fallbackExtension: String? = nil,
        batchID: String = UUID().uuidString
    ) throws -> URL {
        guard let inboxDirectory else { throw StoreError.appGroupUnavailable }
        guard !data.isEmpty else { throw StoreError.emptyPayload }
        guard Int64(data.count) <= Self.maxStagingFileBytes else {
            throw StoreError.fileTooLarge(Int64(data.count))
        }

        let batchDirectory = try ensureBatchDirectory(in: inboxDirectory, batchID: batchID)
        let desiredName = Self.sanitizeFilename(filename, fallbackExtension: fallbackExtension)
        let destinationURL = uniqueDestinationURL(in: batchDirectory, desiredFilename: desiredName)
        try data.write(to: destinationURL, options: .atomic)
        return destinationURL
    }

    // MARK: - Draining (Host App)

    func pendingFiles(batchID: String? = nil) -> [URL] {
        guard let inboxDirectory, fileManager.fileExists(atPath: inboxDirectory.path) else { return [] }

        if let rawBatchID = batchID, let safeBatchID = Self.sanitizeBatchID(rawBatchID) {
            let batchDirectory = inboxDirectory.appendingPathComponent(safeBatchID, isDirectory: true)
            return regularFiles(in: batchDirectory)
        }

        guard let batchDirectories = try? fileManager.contentsOfDirectory(
            at: inboxDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let orderedDirectories = batchDirectories
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { lhs, rhs in
                let lhsDate = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let rhsDate = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                if lhsDate != rhsDate { return lhsDate < rhsDate }
                return lhs.lastPathComponent < rhs.lastPathComponent
            }

        return orderedDirectories.flatMap { regularFiles(in: $0) }
    }

    func removeStagedFile(at url: URL) {
        try? fileManager.removeItem(at: url)
        guard let inboxDirectory else { return }
        let parent = url.deletingLastPathComponent()
        let normalizedInbox = inboxDirectory.standardizedFileURL.path
        let normalizedParent = parent.standardizedFileURL.path
        guard normalizedParent != normalizedInbox, normalizedParent.hasPrefix(normalizedInbox + "/") else { return }
        let remaining = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
        if remaining.isEmpty {
            try? fileManager.removeItem(at: parent)
        }
    }

    func cleanupStaleBatches(now: Date = Date(), maxAge: TimeInterval = staleBatchMaxAge) {
        guard let inboxDirectory,
              let entries = try? fileManager.contentsOfDirectory(
                  at: inboxDirectory,
                  includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }

        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey])
            let modified = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
            let isExpired = now.timeIntervalSince(modified) > maxAge
            if values?.isDirectory == true {
                let children = (try? fileManager.contentsOfDirectory(atPath: entry.path)) ?? []
                if children.isEmpty || isExpired {
                    try? fileManager.removeItem(at: entry)
                }
            } else if isExpired {
                try? fileManager.removeItem(at: entry)
            }
        }
    }

    // MARK: - Deep Links & Filename Helpers

    static func makeImportInboxDeepLink(batchID: String) -> URL? {
        guard let safeBatchID = sanitizeBatchID(batchID) else { return nil }
        var components = URLComponents()
        components.scheme = deepLinkScheme
        components.host = importInboxHost
        components.queryItems = [URLQueryItem(name: "batch", value: safeBatchID)]
        return components.url
    }

    static func makeImportWebDeepLink(webURL: URL) -> URL? {
        var components = URLComponents()
        components.scheme = deepLinkScheme
        components.host = importWebHost
        components.queryItems = [URLQueryItem(name: "url", value: webURL.absoluteString)]
        return components.url
    }

    static func sanitizeBatchID(_ raw: String) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.filter { allowed.contains($0) }
        let value = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func sanitizeFilename(_ rawName: String, fallbackExtension: String? = nil) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedPath = (trimmed as NSString).lastPathComponent
        let forbidden = CharacterSet(charactersIn: "/:\\\0\n\r\t")
        let safeScalars = strippedPath.unicodeScalars.map { forbidden.contains($0) ? UnicodeScalar("_") : $0 }
        var candidate = String(String.UnicodeScalarView(safeScalars))
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        if candidate.isEmpty {
            candidate = "ImportedBook"
        }

        let cleanFallbackExt = (fallbackExtension ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n\r"))
            .lowercased()
        let currentExt = (candidate as NSString).pathExtension
        if currentExt.isEmpty, !cleanFallbackExt.isEmpty {
            candidate += ".\(cleanFallbackExt)"
        }
        return candidate
    }

    static func isSupportedExtension(_ pathExtension: String) -> Bool {
        supportedFileExtensions.contains(pathExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased())
    }

    // MARK: - Private

    private func ensureBatchDirectory(in inboxDirectory: URL, batchID: String) throws -> URL {
        let safeBatchID = Self.sanitizeBatchID(batchID) ?? UUID().uuidString
        let batchDirectory = inboxDirectory.appendingPathComponent(safeBatchID, isDirectory: true)
        try fileManager.createDirectory(at: batchDirectory, withIntermediateDirectories: true)
        return batchDirectory
    }

    private func uniqueDestinationURL(in directory: URL, desiredFilename: String) -> URL {
        let rawExt = (desiredFilename as NSString).pathExtension
        let ext = rawExt.isEmpty ? "" : ".\(rawExt)"
        let stem = (desiredFilename as NSString).deletingPathExtension
        var candidate = desiredFilename
        var index = 0
        while fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            index += 1
            candidate = "\(stem) \(index)\(ext)"
        }
        return directory.appendingPathComponent(candidate, isDirectory: false)
    }

    private func regularFiles(in directory: URL) -> [URL] {
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries
            .filter {
                let values = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isPackageKey])
                return values?.isRegularFile == true || values?.isPackage == true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
