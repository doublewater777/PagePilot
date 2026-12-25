//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CloudKit
import Combine
import CryptoKit
import Foundation
import ReadiumShared
import ReadiumStreamer
import UIKit

/// Manages importing, removing, opening, and cleaning up publications in the bookshelf.
final class LibraryService: Loggable {
    private let books: BookRepository
    private let readium: Readium
    private let lcp: LCPModuleAPI
    private let importActivity = ImportActivity()
    private let drive: PublicationDrive
    private let fetchCloudBook: (CKRecord.ID) async throws -> CKRecord

    init(
        books: BookRepository,
        readium: Readium,
        lcp: LCPModuleAPI,
        drive: PublicationDrive = .shared,
        fetchCloudBook: @escaping (CKRecord.ID) async throws -> CKRecord = { id in
            let database = CKContainer(identifier: CloudSyncService.containerIdentifier).privateCloudDatabase
            func fetch(_ keys: [String]) async throws -> CKRecord {
                let results = try await database.records(for: [id], desiredKeys: keys)
                guard let result = results[id] else { throw PublicationDrive.DriveError.unavailable }
                return try result.get()
            }
            let manifest = try await fetch(["sourceURL"])
            if CloudSyncStore.driveName(in: manifest) != nil { return manifest }
            return try await fetch(["publication", "fileName"])
        }
    ) {
        self.drive = drive
        self.fetchCloudBook = fetchCloudBook
        self.books = books
        self.readium = readium
        self.lcp = lcp
    }

    func allBooks() -> AnyPublisher<[Book], Error> { books.all() }

    // MARK: - Opening

    func openBook(_ book: Book, sender: UIViewController) async throws -> Publication? {
        let book = try await bookForReading(book, syncEnabled: CloudSyncAccessPolicy.isActive)
        let publicationURL = try book.absoluteURL()
        if book.url.hasPrefix("file://"),
           let relativeURL = Paths.documents.relativize(publicationURL)?.string,
           let id = book.id {
            Task { [books] in try? await books.updateURL(id: id, url: relativeURL) }
        }
        let (pub, _) = try await openPublication(at: publicationURL, allowUserInteraction: true, sender: sender)
        guard !pub.isRestricted else {
            if let error = pub.protectionError { throw LibraryError.publicationIsRestricted(error) }
            return nil
        }
        return pub
    }

    func bookForReading(_ selection: Book, syncEnabled: Bool) async throws -> Book {
        if try selection.fileIsAvailableLocally || selection.absoluteURL().fileURL == nil { return selection }
        guard let id = selection.id, var book = try await books.get(id) else { throw LibraryError.bookNotFound }
        if try book.fileIsAvailableLocally || book.absoluteURL().fileURL == nil { return book }
        guard syncEnabled else {
            throw book.driveFile != nil ? PublicationDrive.DriveError.unavailable : LibraryError.bookNotFound
        }
        do {
            if book.driveFile == nil {
                let recordID = CKRecord.ID(recordName: book.syncID, zoneID: CKRecordZone(zoneName: CloudSyncService.zoneName).zoneID)
                let record = try await fetchCloudBook(recordID)
                try Task.checkCancellation()
                if let name = CloudSyncStore.driveName(in: record) {
                    book = try await books.restoreFileReference(for: book, path: PublicationDrive.cachePrefix + name, driveName: name)
                } else if let source = (record["publication"] as? CKAsset)?.fileURL {
                    let ext = ((record["fileName"] as? String ?? book.url) as NSString).pathExtension
                    let suffix = ext.range(of: #"^[a-zA-Z0-9]{1,12}$"#, options: .regularExpression) == nil ? "" : "." + ext
                    let filename = UUID().uuidString + suffix
                    let local = Paths.documents.appendingPath(filename, isDirectory: false).url
                    var retained = false
                    defer { if !retained { try? FileManager.default.removeItem(at: local) } }
                    try FileManager.default.copyItem(at: source, to: local)
                    book = try await books.restoreFileReference(for: book, path: filename, driveName: nil)
                    retained = book.url == filename
                } else {
                    throw PublicationDrive.DriveError.originalUnavailable
                }
            }
            if !book.fileIsAvailableLocally {
                guard let name = book.driveFile, let local = try book.absoluteFileURL(), Book.isManagedPublication(local)
                else { throw PublicationDrive.DriveError.originalUnavailable }
                try await drive.download(name: name, syncID: book.syncID, to: local)
            }
            guard let current = try await books.get(id), current.syncID == book.syncID, current.fileIsAvailableLocally
            else { throw LibraryError.bookNotFound }
            return current
        } catch let error as CKError where error.code == .unknownItem {
            throw PublicationDrive.DriveError.originalUnavailable
        } catch let error as LibraryError { throw error }
        catch let error as PublicationDrive.DriveError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw UserError(CloudSyncL10n.text("drive_retry_download"), cause: error) }
    }

    private func openPublication(at url: AbsoluteURL, allowUserInteraction: Bool, sender: UIViewController?) async throws -> (Publication, Format) {
        do {
            let asset = try await readium.assetRetriever.retrieve(url: url).get()
            let publication = try await readium.publicationOpener.open(asset: asset, allowUserInteraction: allowUserInteraction, sender: sender).get()
            return (publication, asset.format)
        } catch {
            throw LibraryError.openFailed(error)
        }
    }

    // MARK: - Importation

    func importPublications(from sourceURLs: [URL], sender: UIViewController) async throws {
        var failures: [(name: String, error: Error)] = []
        for url in sourceURLs {
            do {
                try await importExternalURL(url, sender: sender, progress: { _ in })
            } catch LibraryError.bookLimitReached {
                throw LibraryError.bookLimitReached
            } catch {
                failures.append((url.lastPathComponent, error))
            }
        }
        if sourceURLs.count == 1, let failure = failures.first { throw failure.error }
        if !failures.isEmpty { throw LibraryError.importsFailed(failures.map(\.name)) }
    }

    /// Imports an incoming URL (such as Files "Open With", Share Sheet, or UIDocumentPicker)
    /// while holding security-scoped access on the original Foundation URL and coordinating
    /// reads so evicted iCloud Drive files download reliably before Readium opens them.
    @discardableResult
    func importExternalURL(
        _ rawURL: URL,
        sender: UIViewController? = nil,
        keepsCover: Bool = true,
        progress: @escaping (Double) -> Void = { _ in }
    ) async throws -> Book {
        guard rawURL.isFileURL else {
            guard let absolute = rawURL.anyURL.absoluteURL else {
                throw LibraryError.importFailed(URLError(.badURL))
            }
            return try await importPublication(from: absolute, sender: sender, keepsCover: keepsCover, progress: progress)
        }

        let homePath = Paths.home.url.standardizedFileURL.path
        if rawURL.standardizedFileURL.path.hasPrefix(homePath + "/") {
            guard let absolute = rawURL.anyURL.absoluteURL else {
                throw LibraryError.importFailed(URLError(.badURL))
            }
            return try await importPublication(from: absolute, sender: sender, keepsCover: keepsCover, progress: progress)
        }

        let (stagedFile, stagingDir) = try await Self.stageExternalFileCopy(from: rawURL)
        defer { try? FileManager.default.removeItem(at: stagingDir) }
        guard let absolute = stagedFile.anyURL.absoluteURL else {
            throw LibraryError.importFailed(URLError(.badURL))
        }
        return try await importPublication(from: absolute, sender: sender, keepsCover: keepsCover, progress: progress)
    }

    private static func stageExternalFileCopy(from rawURL: URL) async throws -> (fileURL: URL, stagingDirectory: URL) {
        try await Task.detached(priority: .userInitiated) {
            let didAccess = rawURL.startAccessingSecurityScopedResource()
            defer { if didAccess { rawURL.stopAccessingSecurityScopedResource() } }

            let stagingDir = Paths.makeTemporaryURL().url
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            var succeeded = false
            defer { if !succeeded { try? FileManager.default.removeItem(at: stagingDir) } }

            let filename = ShareInboxStore.sanitizeFilename(rawURL.lastPathComponent, fallbackExtension: rawURL.pathExtension)
            let destinationURL = stagingDir.appendingPathComponent(filename, isDirectory: false)

            var coordinationError: NSError?
            var copyError: Error?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(readingItemAt: rawURL, options: [], error: &coordinationError) { coordinatedURL in
                do {
                    try FileManager.default.copyItem(at: coordinatedURL, to: destinationURL)
                } catch {
                    copyError = error
                }
            }

            if coordinationError != nil || copyError != nil {
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try? FileManager.default.removeItem(at: destinationURL)
                }
                do {
                    try FileManager.default.copyItem(at: rawURL, to: destinationURL)
                } catch {
                    throw LibraryError.importFailed(copyError ?? coordinationError ?? error)
                }
            }

            succeeded = true
            return (destinationURL, stagingDir)
        }.value
    }

    @discardableResult
    func importPublication(
        from url: AbsoluteURL,
        sender: UIViewController? = nil,
        keepsCover: Bool = true,
        progress: @escaping (Double) -> Void = { _ in }
    ) async throws -> Book {
        importActivity.begin()
        defer { importActivity.end() }

        let shouldRelinquish = url.url.startAccessingSecurityScopedResource()
        defer { if shouldRelinquish { url.url.stopAccessingSecurityScopedResource() } }

        var url = url
        var generatedPublicationURL: URL?
        var downloadedDirectory: URL?
        defer {
            if let downloadedDirectory { try? FileManager.default.removeItem(at: downloadedDirectory) }
            if let generatedPublicationURL { try? FileManager.default.removeItem(at: generatedPublicationURL) }
        }

        if url.httpURL != nil {
            let (local, tempDir) = try await downloadRemotePublication(from: url)
            downloadedDirectory = tempDir
            url = local
        }

        if let file = url.fileURL {
            switch try await convertSourceFileIfNeeded(file) {
            case .existing(let book): return book
            case .converted(let epubURL, let converted):
                generatedPublicationURL = epubURL
                url = converted
            case .none: break
            }
        }

        if let file = url.fileURL {
            url = try await fulfillIfNeeded(file, progress: progress)
        }

        let (pub, format) = try await openPublication(at: url, allowUserInteraction: false, sender: sender)
        let resolvedID = Self.resolvedIdentifier(
            publicationIdentifier: pub.metadata.identifier,
            sourceFileHash: (pub.metadata.identifier?.isEmpty ?? true) ? url.fileURL.flatMap { Self.sha256Hex(of: $0.url) } : nil
        )
        if let resolvedID, let existing = try await books.getByIdentifier(resolvedID) {
            return try await restoreExistingBookIfNeeded(existing, from: url, format: format)
        }

        if !OnboardingSamplePublication.isSampleBook(identifier: resolvedID) {
            try await ensureCanImport(additionalBookCount: 1)
        }

        let title = pub.metadata.title ?? url.url.deletingPathExtension().lastPathComponent
        let coverPath = keepsCover ? try await importCover(of: pub) : nil

        var movedFileURL: FileURL?
        if let file = url.fileURL {
            let moved = try moveToDocuments(from: file, title: title, format: format)
            movedFileURL = moved
            if generatedPublicationURL == file.url { generatedPublicationURL = nil }
            url = moved
        }

        do {
            return try await insertBook(at: url, publication: pub, mediaType: format.mediaType, title: title, coverPath: coverPath, identifier: resolvedID)
        } catch {
            if let movedFileURL { try? FileManager.default.removeItem(at: movedFileURL.url) }
            if let coverPath { try? FileManager.default.removeItem(at: Paths.covers.appendingPath(coverPath, isDirectory: false).url) }
            throw error
        }
    }

    private enum ConversionResult {
        case existing(Book)
        case converted(URL, AbsoluteURL)
        case none
    }

    private func convertSourceFileIfNeeded(_ file: FileURL) async throws -> ConversionResult {
        let ext = file.url.pathExtension.lowercased()
        let isTXT = ext == "txt"
        let isMD = MarkdownToEPUBConverter.isMarkdownFileExtension(ext)
        let isMOBI = MOBIToEPUBConverter.isMOBIFileExtension(ext)
        guard isTXT || isMD || isMOBI else { return .none }

        let identifier: String
        if isTXT {
            identifier = try TXTToEPUBConverter.contentIdentifier(for: file.url)
        } else if isMD {
            identifier = try MarkdownToEPUBConverter.contentIdentifier(for: file.url)
        } else {
            identifier = try MOBIToEPUBConverter.contentIdentifier(for: file.url)
        }
        if let existing = try await books.getByIdentifier(identifier), existing.fileIsAvailableLocally {
            return .existing(existing)
        }

        let epubURL: URL
        if isTXT {
            epubURL = try await TXTToEPUBConverter.convert(from: file.url, identifier: identifier)
        } else if isMD {
            epubURL = try await MarkdownToEPUBConverter.convert(from: file.url, identifier: identifier)
        } else {
            epubURL = try await MOBIToEPUBConverter.convert(from: file.url, identifier: identifier)
        }
        guard let converted = epubURL.anyURL.absoluteURL else {
            let err: Error
            if isTXT {
                err = TXTToEPUBConverter.ConversionError.invalidOutputURL
            } else if isMD {
                err = MarkdownToEPUBConverter.ConversionError.invalidOutputURL
            } else {
                err = MOBIToEPUBConverter.ConversionError.invalidOutputURL
            }
            throw LibraryError.importFailed(err)
        }
        return .converted(epubURL, converted)
    }

    private func downloadRemotePublication(from url: AbsoluteURL) async throws -> (AbsoluteURL, URL) {
        let (download, response) = try await URLSession.shared.download(from: url.url)
        defer { try? FileManager.default.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LibraryError.downloadFailed(URLError(.badServerResponse))
        }
        let directory = Paths.makeTemporaryURL().url
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        var succeeded = false
        defer { if !succeeded { try? FileManager.default.removeItem(at: directory) } }
        let suggested = response.suggestedFilename ?? ""
        let name = (suggested as NSString).pathExtension.isEmpty ? url.url.lastPathComponent : suggested
        let localURL = directory.appendingPathComponent(name.sanitizedPathComponent)
        guard !name.isEmpty, let local = localURL.anyURL.absoluteURL else {
            throw LibraryError.downloadFailed(URLError(.badURL))
        }
        try FileManager.default.moveItem(at: download, to: localURL)
        succeeded = true
        return (local, directory)
    }

    private func restoreExistingBookIfNeeded(_ existing: Book, from url: AbsoluteURL, format: Format) async throws -> Book {
        if existing.fileIsAvailableLocally || url.fileURL == nil { return existing }
        guard let id = existing.id, let source = url.fileURL else { throw LibraryError.bookNotFound }
        let destination = Paths.makeDocumentURL(title: existing.title, format: format)
        try FileManager.default.copyItem(at: source.url, to: destination.url)
        let restoredURL = Paths.documents.relativize(destination)?.string ?? destination.url.absoluteString
        do {
            try await books.updateURL(id: id, url: restoredURL, restoredFile: true)
        } catch {
            try? FileManager.default.removeItem(at: destination.url)
            throw error
        }
        var restored = existing
        restored.url = restoredURL
        restored.contentNeedsSync = true
        return restored
    }

    private static func resolvedIdentifier(publicationIdentifier: String?, sourceFileHash: String?) -> String? {
        if let publicationIdentifier, !publicationIdentifier.isEmpty { return publicationIdentifier }
        return sourceFileHash.map { "urn:pagepilot:file:\($0)" }
    }

    private static func sha256Hex(of fileURL: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? file.close() }
        do {
            var hash = SHA256()
            while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty { hash.update(data: chunk) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch { return nil }
    }

    private func ensureCanImport(additionalBookCount: Int) async throws {
        guard additionalBookCount > 0, !ProPurchaseManager.shared.hasProAccess else { return }
        if try await books.userBookCount() + additionalBookCount > ProPurchaseManager.freeBookLimit {
            throw LibraryError.bookLimitReached
        }
    }

    private func fulfillIfNeeded(_ url: FileURL, progress: @escaping (Double) -> Void) async throws -> FileURL {
        guard lcp.canFulfill(url) else { return url }
        do { return try await lcp.fulfill(url, progress: progress).localURL }
        catch { throw LibraryError.downloadFailed(error) }
    }

    private func moveToDocuments(from source: FileURL, title: String, format: Format) throws -> FileURL {
        let destination = Paths.makeDocumentURL(title: title, format: format)
        do {
            if Paths.isAppFile(at: source) { try FileManager.default.moveItem(at: source.url, to: destination.url) }
            else { try FileManager.default.copyItem(at: source.url, to: destination.url) }
            return destination
        } catch let error as LibraryError { throw error }
        catch { throw LibraryError.importFailed(error) }
    }

    private func importCover(of publication: Publication) async throws -> String? {
        do {
            guard let cover = try await publication.cover().get()?.pngData() else { return nil }
            let coverURL = Paths.covers.appendingUniquePathComponent()
            try cover.write(to: coverURL.url)
            return coverURL.lastPathSegment
        } catch let error as LibraryError { throw error }
        catch { throw LibraryError.importFailed(error) }
    }

    private func insertBook(
        at url: AbsoluteURL, publication: Publication, mediaType: MediaType?,
        title: String, coverPath: String?, identifier: String?
    ) async throws -> Book {
        let storedURL: AnyURL = Paths.documents.relativize(url)?.anyURL ?? url.anyURL
        let book = Book(
            identifier: identifier ?? publication.metadata.identifier,
            title: title,
            authors: publication.metadata.authors.map(\.name).joined(separator: ", "),
            type: mediaType?.string ?? MediaType.binary.string,
            url: storedURL,
            coverPath: coverPath
        )
        do {
            let id = try await books.addIfWithinLimit(book, limit: ProPurchaseManager.freeBookLimit, hasProAccess: ProPurchaseManager.shared.hasProAccess)
            return Book(
                id: id, identifier: book.identifier, title: book.title, authors: book.authors,
                type: book.type, url: storedURL, coverPath: book.coverPath,
                locator: book.locator, created: book.created, preferencesJSON: book.preferencesJSON
            )
        } catch let error as LibraryError { throw error }
        catch { throw LibraryError.importFailed(error) }
    }

    // MARK: - Removing & Orphan Cleanup

    func removeDownload(_ book: Book) async throws {
        guard let id = book.id, let latest = try await books.get(id), let name = latest.driveFile,
              !latest.contentNeedsSync, let local = try latest.absoluteFileURL(), Book.isManagedPublication(local)
        else { throw LibraryError.bookNotFound }
        try await drive.removeDownload(name: name, syncID: latest.syncID, local: local)
    }

    func remove(_ book: Book) async throws {
        guard let id = book.id else { throw LibraryError.bookDeletionFailed(nil) }
        let bookFileURL = try? book.absoluteURL().fileURL
        let coverURL = book.cover?.url

        let trashedBook = bookFileURL.flatMap { Paths.documents.isParent(of: $0) ? moveToTrash($0.url, named: $0.lastPathSegment) : nil }
        let trashedCover = coverURL.flatMap { ((try? $0.checkResourceIsReachable()) ?? false) ? moveToTrash($0) : nil }

        do {
            try await books.remove(id)
            if let trashedBook { try? FileManager.default.removeItem(at: trashedBook) }
            if let trashedCover { try? FileManager.default.removeItem(at: trashedCover) }
        } catch {
            if let trashedBook, let bookFileURL { try? FileManager.default.moveItem(at: trashedBook, to: bookFileURL.url) }
            if let trashedCover, let coverURL { try? FileManager.default.moveItem(at: trashedCover, to: coverURL) }
            throw LibraryError.bookDeletionFailed(error)
        }
    }

    private func moveToTrash(_ sourceURL: URL, named name: String? = nil) -> URL {
        let trash = Paths.temporary.appendingPath("Trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: trash.url, withIntermediateDirectories: true)
        let dest = name.map { trash.appendingUniquePathComponent($0) } ?? trash.appendingUniquePathComponent()
        try? FileManager.default.moveItem(at: sourceURL, to: dest.url)
        return dest.url
    }

    func cleanOrphanedFiles() async {
        guard importActivity.isIdle else { return }
        do {
            let allBooks = try await books.allOnce()
            cleanOrphans(in: Paths.documents.url, referenced: OrphanedFilePolicy.referencedBookFileURLs(for: allBooks))
            cleanOrphans(in: Paths.covers.url, referenced: OrphanedFilePolicy.referencedCoverURLs(for: allBooks))
        } catch {}
    }

    private func cleanOrphans(in directory: URL, referenced: Set<URL>) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        let now = Date()
        for file in entries {
            let values = try? file.resourceValues(forKeys: keys)
            guard values?.isDirectory != true,
                  OrphanedFilePolicy.isOrphan(
                      fileURL: file, referencedURLs: referenced,
                      creationDate: values?.creationDate ?? values?.contentModificationDate, now: now
                  ) else { continue }
            guard importActivity.isIdle else { return }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// Thread-safe counter of in-flight imports so orphan cleanup never races an active import.
final class ImportActivity: @unchecked Sendable {
    private var count = 0
    private let lock = NSLock()

    var isIdle: Bool { lock.withLock { count == 0 } }
    func begin() { lock.withLock { count += 1 } }
    func end() { lock.withLock { count -= 1 } }
}
