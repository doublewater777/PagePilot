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

/// The Library service is used to:
///
/// - Import new publications (`Book` in the database).
/// - Remove existing publications from the bookshelf.
/// - Open publications for presentation in a navigator.
final class LibraryService: Loggable {
    private let books: BookRepository
    private let readium: Readium
    private let lcp: LCPModuleAPI

    /// Tracks in-flight imports so orphaned-file cleanup never runs
    /// concurrently with an import.
    private let importActivity = ImportActivity()

    private let drive: PublicationDrive
    private let fetchCloudBook: (CKRecord.ID) async throws -> CKRecord

    init(books: BookRepository, readium: Readium, lcp: LCPModuleAPI, drive: PublicationDrive = .shared,
         fetchCloudBook: @escaping (CKRecord.ID) async throws -> CKRecord = { id in
             let database = CKContainer(identifier: CloudSyncService.containerIdentifier).privateCloudDatabase
             func fetch(_ keys: [String]) async throws -> CKRecord {
                 let results = try await database.records(for: [id], desiredKeys: keys)
                 guard let result = results[id] else { throw PublicationDrive.DriveError.unavailable }
                 return try result.get()
             }
             // Current manifests only need the Drive pointer. Legacy records can contain a full book and cover.
             let manifest = try await fetch(["sourceURL"])
             if CloudSyncStore.driveName(in: manifest) != nil { return manifest }
             return try await fetch(["publication", "fileName"])
         }) {
        self.drive = drive
        self.fetchCloudBook = fetchCloudBook
        self.books = books
        self.readium = readium
        self.lcp = lcp
    }

    func allBooks() -> AnyPublisher<[Book], Error> {
        books.all()
    }

    // MARK: Opening

    /// Opens the Readium 2 Publication for the given `book`.
    func openBook(_ book: Book, sender: UIViewController) async throws -> Publication? {
        let book = try await bookForReading(book, syncEnabled: CloudSyncAccessPolicy.isActive)
        let publicationURL = try book.absoluteURL()
        if book.url.hasPrefix("file://"),
           let relativeURL = Paths.documents.relativize(publicationURL)?.string,
           let id = book.id {
            Task { [books] in
                try? await books.updateURL(id: id, url: relativeURL)
            }
        }

        let (pub, _) = try await openPublication(at: publicationURL, allowUserInteraction: true, sender: sender)
        guard try checkIsReadable(publication: pub) else {
            return nil
        }
        return pub
    }

    func bookForReading(_ selection: Book, syncEnabled: Bool) async throws -> Book {
        if try selection.fileIsAvailableLocally || selection.absoluteURL().fileURL == nil { return selection }
        guard let id = selection.id, var book = try await books.get(id) else { throw LibraryError.bookNotFound }
        if try book.fileIsAvailableLocally || book.absoluteURL().fileURL == nil { return book }
        guard syncEnabled else {
            if book.driveFile != nil { throw PublicationDrive.DriveError.unavailable }
            throw LibraryError.bookNotFound
        }
        do {
            if book.driveFile == nil {
                let recordID = CKRecord.ID(recordName: book.syncID, zoneID: CKRecordZone(zoneName: CloudSyncService.zoneName).zoneID)
                let record = try await fetchCloudBook(recordID)
                try Task.checkCancellation()
                let name = CloudSyncStore.driveName(in: record)
                if let name {
                    book = try await books.restoreFileReference(for: book, path: PublicationDrive.cachePrefix + name, driveName: name)
                } else if let source = (record["publication"] as? CKAsset)?.fileURL {
                    let ext = ((record["fileName"] as? String ?? book.url) as NSString).pathExtension
                    let filename = UUID().uuidString + (ext.range(of: #"^[a-zA-Z0-9]{1,12}$"#, options: .regularExpression) == nil ? "" : "." + ext)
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

    /// Opens the Readium 2 Publication at the given `url`.
    private func openPublication(
        at url: AbsoluteURL,
        allowUserInteraction: Bool,
        sender: UIViewController?
    ) async throws -> (Publication, Format) {
        do {
            let asset = try await readium.assetRetriever.retrieve(url: url).get()

            let publication = try await readium.publicationOpener.open(
                asset: asset,
                allowUserInteraction: allowUserInteraction,
                sender: sender
            ).get()

            return (publication, asset.format)

        } catch {
            throw LibraryError.openFailed(error)
        }
    }

    /// Checks if the publication is not still locked by a DRM.
    private func checkIsReadable(publication: Publication) throws -> Bool {
        guard !publication.isRestricted else {
            if let error = publication.protectionError {
                throw LibraryError.publicationIsRestricted(error)
            } else {
                return false
            }
        }

        return true
    }

    // MARK: Importation

    /// Imports a bunch of publications. One that cannot be read does not keep the others away.
    func importPublications(from sourceURLs: [URL], sender: UIViewController) async throws {
        var failures: [(name: String, error: Error)] = []
        for url in sourceURLs {
            guard let source = url.anyURL.absoluteURL else {
                continue
            }
            do {
                try await importPublication(from: source, sender: sender, progress: { _ in })
            } catch LibraryError.bookLimitReached {
                throw LibraryError.bookLimitReached
            } catch {
                failures.append((url.lastPathComponent, error))
            }
        }
        if sourceURLs.count == 1, let failure = failures.first {
            throw failure.error
        } else if !failures.isEmpty {
            throw LibraryError.importsFailed(failures.map(\.name))
        }
    }

    ///
    /// Imports the publication at the given `url` to the bookshelf.
    ///
    /// If the `url` is a local file URL, the publication is copied to
    /// Documents/ first.
    ///
    /// DRM services are used to fulfill the publication, in case the URL
    /// locates a licensing document.
    ///
    /// Already-imported publications are returned without creating a second
    /// bookshelf entry (matched by publication identifier, or by a content
    /// hash when the publication has no stable identifier).
    @discardableResult
    func importPublication(
        from url: AbsoluteURL,
        sender: UIViewController? = nil,
        keepsCover: Bool = true,
        progress: @escaping (Double) -> Void = { _ in }
    ) async throws -> Book {
        importActivity.begin()
        defer { importActivity.end() }

        // Necessary to read URL exported from the Files app, for example.
        let shouldRelinquishAccess = url.url.startAccessingSecurityScopedResource()
        defer {
            if shouldRelinquishAccess {
                url.url.stopAccessingSecurityScopedResource()
            }
        }

        var url = url
        var generatedPublicationURL: URL?
        var downloadedDirectory: URL?
        defer {
            if let downloadedDirectory { try? FileManager.default.removeItem(at: downloadedDirectory) }
        }

        if url.httpURL != nil {
            let (download, response) = try await URLSession.shared.download(from: url.url)
            defer { try? FileManager.default.removeItem(at: download) }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw LibraryError.downloadFailed(URLError(.badServerResponse))
            }
            let directory = Paths.makeTemporaryURL().url
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            downloadedDirectory = directory
            let suggested = response.suggestedFilename ?? ""
            let name = (suggested as NSString).pathExtension.isEmpty
                ? url.url.lastPathComponent : suggested
            let localURL = directory.appendingPathComponent(name.sanitizedPathComponent)
            guard !name.isEmpty, let local = localURL.anyURL.absoluteURL else {
                throw LibraryError.downloadFailed(URLError(.badURL))
            }
            try FileManager.default.moveItem(at: download, to: localURL)
            url = local
        }
        defer {
            if let generatedPublicationURL {
                try? FileManager.default.removeItem(at: generatedPublicationURL)
            }
        }

        // Convert TXT / Markdown to EPUB before Readium format sniffing.
        // Content-derived identifiers let re-opens of the same file dedupe
        // without converting again.
        if let file = url.fileURL {
            let ext = file.url.pathExtension.lowercased()
            if ext == "txt" {
                let txtIdentifier = try TXTToEPUBConverter.contentIdentifier(for: file.url)
                if let existing = try await books.getByIdentifier(txtIdentifier),
                   existing.fileIsAvailableLocally {
                    return existing
                }
                let epubURL = try await TXTToEPUBConverter.convert(from: file.url, identifier: txtIdentifier)
                generatedPublicationURL = epubURL
                guard let converted = epubURL.anyURL.absoluteURL else {
                    throw LibraryError.importFailed(TXTToEPUBConverter.ConversionError.invalidOutputURL)
                }
                url = converted
            } else if MarkdownToEPUBConverter.isMarkdownFileExtension(ext) {
                let mdIdentifier = try MarkdownToEPUBConverter.contentIdentifier(for: file.url)
                if let existing = try await books.getByIdentifier(mdIdentifier),
                   existing.fileIsAvailableLocally {
                    return existing
                }
                let epubURL = try await MarkdownToEPUBConverter.convert(from: file.url, identifier: mdIdentifier)
                generatedPublicationURL = epubURL
                guard let converted = epubURL.anyURL.absoluteURL else {
                    throw LibraryError.importFailed(MarkdownToEPUBConverter.ConversionError.invalidOutputURL)
                }
                url = converted
            }
        }

        if let file = url.fileURL {
            url = try await fulfillIfNeeded(file, progress: progress)
        }

        let (pub, format) = try await openPublication(at: url, allowUserInteraction: false, sender: sender)

        let resolvedIdentifier = Self.resolvedIdentifier(
            publicationIdentifier: pub.metadata.identifier,
            sourceFileHash: (pub.metadata.identifier?.isEmpty ?? true)
                ? url.fileURL.flatMap { Self.sha256Hex(of: $0.url) } : nil
        )
        if let resolvedIdentifier,
           let existing = try await books.getByIdentifier(resolvedIdentifier)
        {
            if existing.fileIsAvailableLocally || url.fileURL == nil { return existing }
            guard let id = existing.id, let source = url.fileURL else {
                throw LibraryError.bookNotFound
            }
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

        if !OnboardingSamplePublication.isSampleBook(identifier: resolvedIdentifier) {
            try await ensureCanImport(additionalBookCount: 1)
        }

        let title = pub.metadata.title ?? url.url.deletingPathExtension().lastPathComponent
        let coverPath = keepsCover ? try await importCover(of: pub) : nil

        var movedFileURL: FileURL?
        if let file = url.fileURL {
            let moved = try moveToDocuments(
                from: file,
                title: title,
                format: format
            )
            movedFileURL = moved
            // File left Documents staging; clear so the generated-temp defer
            // does not try to delete the moved path after a successful move.
            if generatedPublicationURL == file.url {
                generatedPublicationURL = nil
            }
            url = moved
        }

        do {
            return try await insertBook(
                at: url,
                publication: pub,
                mediaType: format.mediaType,
                title: title,
                coverPath: coverPath,
                identifier: resolvedIdentifier
            )
        } catch {
            // Compensating cleanup: DB insert failed, remove the files we
            // just wrote so nothing orphaned remains.
            if let movedFileURL {
                try? FileManager.default.removeItem(at: movedFileURL.url)
            }
            if let coverPath,
               let coverURL = Paths.covers.appendingPath(coverPath, isDirectory: false).url as URL?
            {
                try? FileManager.default.removeItem(at: coverURL)
            }
            throw error
        }
    }

    /// Prefers the publication's own identifier; falls back to a content hash
    /// of the source file so identifier-less files still dedupe on re-import.
    private static func resolvedIdentifier(
        publicationIdentifier: String?,
        sourceFileHash: String?
    ) -> String? {
        if let publicationIdentifier, !publicationIdentifier.isEmpty {
            return publicationIdentifier
        }
        if let sourceFileHash {
            return "urn:pagepilot:file:\(sourceFileHash)"
        }
        return nil
    }

    private static func sha256Hex(of fileURL: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? file.close() }
        do {
            var hash = SHA256()
            while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                hash.update(data: chunk)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch {
            return nil
        }
    }

    /// Avoids staging a new book when the library is already full.
    private func ensureCanImport(additionalBookCount: Int) async throws {
        guard additionalBookCount > 0, !ProPurchaseManager.shared.hasProAccess else {
            return
        }

        let currentBookCount = try await books.userBookCount()
        guard currentBookCount + additionalBookCount <= ProPurchaseManager.freeBookLimit else {
            throw LibraryError.bookLimitReached
        }
    }

    /// Fulfills the given `url` if it's a DRM license file.
    private func fulfillIfNeeded(_ url: FileURL, progress: @escaping (Double) -> Void) async throws -> FileURL {
        guard lcp.canFulfill(url) else {
            return url
        }

        do {
            let pub = try await lcp.fulfill(url, progress: progress)
            return pub.localURL
        } catch {
            throw LibraryError.downloadFailed(error)
        }
    }

    /// Moves the given `sourceURL` to the user Documents/ directory.
    private func moveToDocuments(from source: FileURL, title: String, format: Format) throws -> FileURL {
        let destination = Paths.makeDocumentURL(title: title, format: format)

        do {
            // If the source file is part of the app folder, we can move it. Otherwise we make a
            // copy, to avoid deleting files from iCloud, for example.
            if Paths.isAppFile(at: source) {
                try FileManager.default.moveItem(at: source.url, to: destination.url)
            } else {
                try FileManager.default.copyItem(at: source.url, to: destination.url)
            }
            return destination
        } catch let error as LibraryError {
            throw error
        } catch {
            throw LibraryError.importFailed(error)
        }
    }

    /// Imports the publication cover and return its path relative to the Covers/ folder.
    private func importCover(of publication: Publication) async throws -> String? {
        do {
            guard let cover = try await publication.cover().get()?.pngData() else {
                return nil
            }
            let coverURL = Paths.covers.appendingUniquePathComponent()

            try cover.write(to: coverURL.url)
            return coverURL.lastPathSegment
        } catch let error as LibraryError {
            throw error
        } catch {
            throw LibraryError.importFailed(error)
        }
    }

    /// Inserts the given `book` in the bookshelf.
    private func insertBook(
        at url: AbsoluteURL,
        publication: Publication,
        mediaType: MediaType?,
        title: String,
        coverPath: String?,
        identifier: String?
    ) async throws -> Book {
        // Makes the URL relative to the Documents/ folder if possible.
        let url: AnyURL = Paths.documents.relativize(url)?.anyURL ?? url.anyURL

        let book = Book(
            identifier: identifier ?? publication.metadata.identifier,
            title: title,
            authors: publication.metadata.authors
                .map(\.name)
                .joined(separator: ", "),
            type: mediaType?.string ?? MediaType.binary.string,
            url: url,
            coverPath: coverPath
        )

        do {
            let id = try await books.addIfWithinLimit(
                book,
                limit: ProPurchaseManager.freeBookLimit,
                hasProAccess: ProPurchaseManager.shared.hasProAccess
            )
            return Book(
                id: id,
                identifier: book.identifier,
                title: book.title,
                authors: book.authors,
                type: book.type,
                url: url,
                coverPath: book.coverPath,
                locator: book.locator,
                created: book.created,
                preferencesJSON: book.preferencesJSON
            )
        } catch let error as LibraryError {
            throw error
        } catch {
            throw LibraryError.importFailed(error)
        }
    }

    // MARK: Removing

    func removeDownload(_ book: Book) async throws {
        guard let id = book.id, let latest = try await books.get(id), let name = latest.driveFile, !latest.contentNeedsSync,
              let local = try latest.absoluteFileURL(),
              Book.isManagedPublication(local)
        else { throw LibraryError.bookNotFound }
        try await drive.removeDownload(name: name, syncID: latest.syncID, local: local)
    }

    func remove(_ book: Book) async throws {
        guard let id = book.id else {
            throw LibraryError.bookDeletionFailed(nil)
        }

        let bookFileURL = try? book.absoluteURL().fileURL
        let coverURL = book.cover?.url

        // Move book file and cover to a temporary Trash location before
        // touching the database. If the DB delete fails we move them back.
        var trashedBookURL: URL?
        if let bookFileURL, Paths.documents.isParent(of: bookFileURL) {
            let trash = Paths.temporary.appendingPath("Trash", isDirectory: true)
            try? FileManager.default.createDirectory(at: trash.url, withIntermediateDirectories: true)
            let dest = trash.appendingUniquePathComponent(bookFileURL.lastPathSegment)
            try? FileManager.default.moveItem(at: bookFileURL.url, to: dest.url)
            trashedBookURL = dest.url
        }

        var trashedCoverURL: URL?
        if let coverURL, (try? coverURL.checkResourceIsReachable()) ?? false {
            let trash = Paths.temporary.appendingPath("Trash", isDirectory: true)
            try? FileManager.default.createDirectory(at: trash.url, withIntermediateDirectories: true)
            let dest = trash.appendingUniquePathComponent()
            try? FileManager.default.moveItem(at: coverURL, to: dest.url)
            trashedCoverURL = dest.url
        }

        do {
            try await books.remove(id)
            // DB delete succeeded; purge the trashed files.
            if let trashedBookURL { try? FileManager.default.removeItem(at: trashedBookURL) }
            if let trashedCoverURL { try? FileManager.default.removeItem(at: trashedCoverURL) }
        } catch {
            // DB delete failed; restore files from trash.
            if let trashedBookURL, let bookFileURL {
                try? FileManager.default.moveItem(at: trashedBookURL, to: bookFileURL.url)
            }
            if let trashedCoverURL, let coverURL {
                try? FileManager.default.moveItem(at: trashedCoverURL, to: coverURL)
            }
            throw LibraryError.bookDeletionFailed(error)
        }
    }

    /// Scans Documents/ and Covers/ for files not referenced by any Book row
    /// and removes them. Called when the app enters the background — never at
    /// launch, where it raced cold-start imports from Files/Share and deleted
    /// freshly imported publications before their database row existed.
    func cleanOrphanedFiles() async {
        // Never run while an import is in flight: a freshly imported file
        // sits in Documents/ before its database row is committed.
        guard importActivity.isIdle else { return }

        do {
            let allBooks = try await books.allOnce()
            cleanOrphans(
                in: Paths.documents.url,
                referenced: OrphanedFilePolicy.referencedBookFileURLs(for: allBooks)
            )
            cleanOrphans(
                in: Paths.covers.url,
                referenced: OrphanedFilePolicy.referencedCoverURLs(for: allBooks)
            )
        } catch {
            // Best-effort cleanup; don't crash on failure.
        }
    }

    private func cleanOrphans(in directory: URL, referenced: Set<URL>) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys)
        ) else {
            return
        }

        let now = Date()
        for file in entries {
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isDirectory == true {
                continue
            }
            let creationDate = values?.creationDate ?? values?.contentModificationDate
            guard OrphanedFilePolicy.isOrphan(
                fileURL: file,
                referencedURLs: referenced,
                creationDate: creationDate,
                now: now
            ) else {
                continue
            }
            // Bail out if an import started between the snapshot and now.
            guard importActivity.isIdle else { return }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// Thread-safe counter of in-flight imports. `cleanOrphanedFiles()` checks
/// `isIdle` so it can never delete a file whose database row has not been
/// committed yet.
final class ImportActivity: @unchecked Sendable {
    private var count = 0
    private let lock = NSLock()

    var isIdle: Bool {
        lock.withLock { count == 0 }
    }

    func begin() {
        lock.withLock { count += 1 }
    }

    func end() {
        lock.withLock { count -= 1 }
    }
}
