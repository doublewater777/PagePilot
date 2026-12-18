//
//  Copyright 2026 PagePilot. All rights reserved.
//

import CloudKit
import Foundation
import ReadiumShared
import UIKit
import XCTest
@testable import PagePilot

final class CloudSyncSupportTests: XCTestCase {
    func testQueuedChangesAllowManualRetry() {
        XCTAssertFalse(CloudSyncStatus.queued.isBusy)
        XCTAssertFalse(CloudSyncStatus.failed("offline").isBusy)
        XCTAssertTrue(CloudSyncStatus.syncing.isBusy)
    }

    func testBookSyncIdentifierIsStableForPublicationIdentifier() {
        let first = CloudSyncIdentifier.book(identifier: "urn:isbn:9780141439518")
        let second = CloudSyncIdentifier.book(identifier: "urn:isbn:9780141439518")

        XCTAssertEqual(first, second)
        XCTAssertTrue(first.hasPrefix("book-"))
    }

    func testAnnotationIdentifiersAreNamespaced() {
        XCTAssertTrue(CloudSyncIdentifier.bookmark().hasPrefix("bookmark-"))
        XCTAssertTrue(CloudSyncIdentifier.highlight().hasPrefix("highlight-"))
    }

    func testCloudSyncPreferenceUsesInjectedDefaults() throws {
        let suiteName = "CloudSyncSupportTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(CloudSyncPreferences.isEnabled(in: defaults))

        CloudSyncPreferences.setEnabled(false, in: defaults, postNotification: false)
        XCTAssertFalse(CloudSyncPreferences.isEnabled(in: defaults))

        CloudSyncPreferences.setEnabled(true, in: defaults, postNotification: false)
        XCTAssertTrue(CloudSyncPreferences.isEnabled(in: defaults))
    }

    func testCloudSyncRequiresBothEnabledPreferenceAndProAccess() {
        XCTAssertFalse(CloudSyncAccessPolicy.canSync(isEnabled: false, hasProAccess: false))
        XCTAssertFalse(CloudSyncAccessPolicy.canSync(isEnabled: true, hasProAccess: false))
        XCTAssertFalse(CloudSyncAccessPolicy.canSync(isEnabled: false, hasProAccess: true))
        XCTAssertTrue(CloudSyncAccessPolicy.canSync(isEnabled: true, hasProAccess: true))
    }

    func testRemoteWinsWhenItIsNewerOrEqual() {
        let local = Date(timeIntervalSince1970: 100)

        XCTAssertFalse(
            CloudSyncMergePolicy.remoteWins(
                localUpdatedAt: local,
                remoteUpdatedAt: Date(timeIntervalSince1970: 99)
            )
        )
        XCTAssertTrue(
            CloudSyncMergePolicy.remoteWins(
                localUpdatedAt: local,
                remoteUpdatedAt: local
            )
        )
        XCTAssertTrue(
            CloudSyncMergePolicy.remoteWins(
                localUpdatedAt: local,
                remoteUpdatedAt: Date(timeIntervalSince1970: 101)
            )
        )
    }

    func testCloudLocatorJSONRoundTrips() throws {
        let locator = Locator(
            href: AnyURL(string: "chapter.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: 0.25, totalProgression: 0.5)
        )

        let decoded = try XCTUnwrap(
            CloudSyncStore.decodeLocator(locator.jsonString())
        )

        XCTAssertEqual(decoded, locator)
    }

    func testPortableSourceURLConvertsLocalSandboxPathToRelative() {
        let staleLocalURL = "file:///var/mobile/Containers/Data/Application/E18C15C4-3C91-4495-BDF0-C2B1840A55B5/Documents/Statement_202607%201.pdf"
        let portable = CloudSyncStore.portableSourceURL(from: staleLocalURL)
        XCTAssertEqual(portable, "Statement_202607%201.pdf")
    }

    func testPortableSourceURLPreservesRelativeURL() {
        let relative = "MyBook.epub"
        let portable = CloudSyncStore.portableSourceURL(from: relative)
        XCTAssertEqual(portable, "MyBook.epub")
    }

    func testPortableSourceURLPreservesRemoteURL() {
        let remote = "https://example.com/books/sample.epub"
        let portable = CloudSyncStore.portableSourceURL(from: remote)
        XCTAssertEqual(portable, remote)
    }

    func testPortableSourceURLRejectsArbitraryLocalFileOutsideDocuments() {
        let nonDocLocal = "file:///private/var/tmp/temp_book.epub"
        let portable = CloudSyncStore.portableSourceURL(from: nonDocLocal)
        XCTAssertNil(portable)
    }

    func testReadingSessionSyncIdentifierUsesStableSessionIDWithoutChangingExistingTypes() {
        let sessionID = "9d8f5ec1-c442-49df-b53a-51df5f80e50a"
        let syncID = CloudSyncIdentifier.readingSession(sessionID: sessionID)

        XCTAssertEqual(syncID, "session-\(sessionID)")
        XCTAssertEqual(CloudSyncIdentifier.readingSessionID(from: syncID), sessionID)
        XCTAssertEqual(CloudSyncRecordType.book.rawValue, "Book")
        XCTAssertEqual(CloudSyncRecordType.progress.rawValue, "ReadingProgress")
        XCTAssertEqual(CloudSyncRecordType.bookmark.rawValue, "Bookmark")
        XCTAssertEqual(CloudSyncRecordType.highlight.rawValue, "Highlight")
        XCTAssertEqual(CloudSyncRecordType.readingSession.rawValue, "ReadingSession")
    }

    func testReadingSessionProjectionUsesStableIdentityAndDeleteSelfParent() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let bookID = try await addSyncBook(db: context.db, syncID: "book-parent")
        let startedAt = Date(timeIntervalSince1970: 1_000)
        let sessionID = "stable-session"
        _ = try await ReadingSessionRepository(db: context.db).add(
            ReadingSession(
                sessionID: sessionID,
                bookId: bookID,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(120),
                startProgression: 0.2,
                endProgression: 0.3,
                watchPageTurns: 7
            )
        )

        let pending = try await context.store.pendingChanges(limit: 20)
        let change = try XCTUnwrap(pending.first { $0.recordType == .readingSession })
        guard case .save = change.kind else {
            return XCTFail("ReadingSession should be projected as a save")
        }
        XCTAssertEqual(change.syncID, CloudSyncIdentifier.readingSession(sessionID: sessionID))

        let recordID = CKRecord.ID(recordName: change.syncID, zoneID: context.zoneID)
        let projected = try await context.store.record(for: recordID)
        let record = try XCTUnwrap(projected)
        XCTAssertEqual(record.recordType, CloudSyncRecordType.readingSession.rawValue)
        XCTAssertEqual(record["sessionID"] as? String, sessionID)
        XCTAssertEqual(record["bookSyncID"] as? String, "book-parent")
        XCTAssertEqual((record["durationSeconds"] as? NSNumber)?.intValue, 120)
        XCTAssertEqual((record["watchPageTurns"] as? NSNumber)?.intValue, 7)
        let parent = try XCTUnwrap(record["book"] as? CKRecord.Reference)
        XCTAssertEqual(parent.recordID.recordName, "book-parent")
        XCTAssertEqual(parent.action, .deleteSelf)
    }

    func testReadingSessionRemoteMergeDeduplicatesBySessionID() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let bookID = try await addSyncBook(db: context.db, syncID: "book-parent")
        let record = makeRemoteSessionRecord(
            sessionID: "dedup-session",
            bookSyncID: "book-parent",
            zoneID: context.zoneID
        )

        let firstLocalWins = try await context.store.applyRemoteRecord(record)
        let secondLocalWins = try await context.store.applyRemoteRecord(record)
        XCTAssertFalse(firstLocalWins)
        XCTAssertFalse(secondLocalWins)

        let sessions = try await ReadingSessionRepository(db: context.db).recent(limit: 10)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.sessionID, "dedup-session")
        XCTAssertEqual(sessions.first?.bookId, bookID)
        XCTAssertEqual(sessions.first?.needsSync, false)
    }

    func testRemoteReadingSessionPreservesMeasuredDurationAndUpdatesReadingStatsStore() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CloudSyncStatsMerge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let suiteName = "CloudSyncStatsMerge-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let statsURL = directory.appendingPathComponent("daily-stats-v1.json")
        let statsStore = ReadingStatsStore(
            defaults: defaults,
            calendar: calendar,
            storageURL: statsURL
        )

        let db = try Database(file: directory.appendingPathComponent("database.sqlite"))
        let store = CloudSyncStore(db: db, readingStatsStore: statsStore)
        let zoneID = CKRecordZone(zoneName: "CloudSyncSupportTests").zoneID
        _ = try await addSyncBook(db: db, syncID: "book-ipad")

        let startedAt = Date(timeIntervalSince1970: 1_780_560_000)
        let record = makeRemoteSessionRecord(
            sessionID: "ipad-remote-session",
            bookSyncID: "book-ipad",
            zoneID: zoneID
        )
        // Wall span is 30 minutes (e.g. included idle time), while measured active reading is 7 minutes (420s).
        record["startedAt"] = startedAt
        record["endedAt"] = startedAt.addingTimeInterval(1800)
        record["durationSeconds"] = Int64(420)

        let changedExpectation = expectation(forNotification: .readingStatsDidChange, object: statsStore)
        let firstLocalWins = try await store.applyRemoteRecord(record)
        let secondLocalWins = try await store.applyRemoteRecord(record)
        XCTAssertFalse(firstLocalWins)
        XCTAssertFalse(secondLocalWins)
        await fulfillment(of: [changedExpectation], timeout: 5)

        let savedSession = try await ReadingSessionRepository(db: db).recent(limit: 1).first
        XCTAssertEqual(savedSession?.durationSeconds, 420)
        XCTAssertEqual(savedSession?.needsSync, false)
        XCTAssertEqual(statsStore.todayReadingSeconds(referenceDate: startedAt), 420)
    }

    func testReadingSessionDeferredParentReplaysAfterBookArrives() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let record = makeRemoteSessionRecord(
            sessionID: "deferred-session",
            bookSyncID: "book-late",
            zoneID: context.zoneID
        )
        let localWins = try await context.store.applyRemoteRecord(record)
        let countBeforeBook = try await ReadingSessionRepository(db: context.db).count()
        XCTAssertFalse(localWins)
        XCTAssertEqual(countBeforeBook, 0)

        let bookID = try await addSyncBook(db: context.db, syncID: "book-late")
        _ = try await context.store.replayDeferredRecords()

        let sessions = try await ReadingSessionRepository(db: context.db).recent(limit: 10)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.sessionID, "deferred-session")
        XCTAssertEqual(sessions.first?.bookId, bookID)
    }

    func testRemoteBookDeletionPurgesDeferredReadingSession() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let record = makeRemoteSessionRecord(
            sessionID: "orphan-session",
            bookSyncID: "book-deleted",
            zoneID: context.zoneID
        )
        _ = try await context.store.applyRemoteRecord(record)
        let countBeforeDeletion = try await ReadingSessionRepository(db: context.db).count()
        XCTAssertEqual(countBeforeDeletion, 0)

        try await context.store.applyRemoteDeletion(
            CKRecord.ID(recordName: "book-deleted", zoneID: context.zoneID)
        )
        _ = try await addSyncBook(db: context.db, syncID: "book-deleted")
        _ = try await context.store.replayDeferredRecords()

        let countAfterReplay = try await ReadingSessionRepository(db: context.db).count()
        XCTAssertEqual(countAfterReplay, 0)
    }

    func testDeletingBookCreatesReadingSessionTombstoneBeforeCascade() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let books = BookRepository(db: context.db)
        let bookID = try await addSyncBook(db: context.db, syncID: "book-delete")
        let startedAt = Date(timeIntervalSince1970: 4_000)
        let sessionID = "delete-session"
        _ = try await ReadingSessionRepository(db: context.db).add(
            ReadingSession(
                sessionID: sessionID,
                bookId: bookID,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(60),
                startProgression: 0.1,
                endProgression: 0.2,
                watchPageTurns: 0
            )
        )

        try await books.remove(bookID)

        let count = try await ReadingSessionRepository(db: context.db).count()
        XCTAssertEqual(count, 0)
        let syncID = CloudSyncIdentifier.readingSession(sessionID: sessionID)
        let pending = try await context.store.pendingChanges(limit: 20)
        XCTAssertTrue(pending.contains { change in
            guard change.recordType == .readingSession, change.syncID == syncID else { return false }
            if case .delete = change.kind { return true }
            return false
        })
    }

    func testBookTombstonePreventsLateReadingSessionFromCreatingBrokenHistory() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let books = BookRepository(db: context.db)
        let bookID = try await addSyncBook(db: context.db, syncID: "book-tombstoned")
        try await books.remove(bookID)

        let record = makeRemoteSessionRecord(
            sessionID: "late-session",
            bookSyncID: "book-tombstoned",
            zoneID: context.zoneID
        )
        _ = try await context.store.applyRemoteRecord(record)

        let count = try await ReadingSessionRepository(db: context.db).count()
        XCTAssertEqual(count, 0)
        let sessionSyncID = CloudSyncIdentifier.readingSession(sessionID: "late-session")
        let pending = try await context.store.pendingChanges(limit: 20)
        XCTAssertTrue(pending.contains { change in
            guard change.recordType == .readingSession, change.syncID == sessionSyncID else { return false }
            if case .delete = change.kind { return true }
            return false
        })
    }

    func testReadingSessionOutboxDoesNotRegressExistingRecordTypes() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }

        let books = BookRepository(db: context.db)
        let bookID = try await books.add(
            Book(
                identifier: UUID().uuidString,
                title: "Dirty",
                type: "application/epub+zip",
                url: AnyURL(string: "dirty.epub")!,
                syncID: "book-dirty"
            )
        )
        let locator = Locator(
            href: AnyURL(string: "chapter.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: 0.25, totalProgression: 0.25)
        )
        _ = try await BookmarkRepository(db: context.db).add(
            Bookmark(bookId: bookID, locator: locator, syncID: "bookmark-dirty")
        )
        _ = try await HighlightRepository(db: context.db).add(
            Highlight(
                bookId: bookID,
                locator: locator,
                color: .yellow,
                syncID: "highlight-dirty"
            )
        )
        let startedAt = Date(timeIntervalSince1970: 5_000)
        _ = try await ReadingSessionRepository(db: context.db).add(
            ReadingSession(
                sessionID: "dirty-session",
                bookId: bookID,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(30),
                startProgression: 0,
                endProgression: 0.01,
                watchPageTurns: 0
            )
        )

        let changes = try await context.store.pendingChanges(limit: 20)
        XCTAssertTrue(changes.contains { $0.recordType == .book })
        XCTAssertTrue(changes.contains { $0.recordType == .progress })
        XCTAssertTrue(changes.contains { $0.recordType == .bookmark })
        XCTAssertTrue(changes.contains { $0.recordType == .highlight })
        XCTAssertTrue(changes.contains { $0.recordType == .readingSession })
    }

    func testUpgradingExistingLibraryKeepsBooksAndQueuesMigration() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        let id = try await addSyncBook(db: context.db, syncID: "book-before-drive")
        // Recreate the immediately preceding schema in this disposable fixture.
        try await context.db.write { db in
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'addDrivePublications'")
            try db.execute(sql: "ALTER TABLE book DROP COLUMN driveFile")
            try db.execute(sql: "DROP TABLE pendingDriveRemoval")
        }
        let upgraded = try Database(file: context.directory.appendingPathComponent("database.sqlite"))
        let saved = try await BookRepository(db: upgraded).get(id)
        XCTAssertEqual(saved?.url, "synced.epub")
        XCTAssertEqual(saved?.syncID, "book-before-drive")
        XCTAssertEqual(saved?.contentNeedsSync, true)
        XCTAssertNil(saved?.driveFile)
    }

    func testLegacyPublicationMigratesAndAnotherShelfDownloadsOnOpen() async throws {
        let sender = try makeCloudSyncTestContext()
        let receiver = try makeCloudSyncTestContext()
        defer {
            try? FileManager.default.removeItem(at: sender.directory)
            try? FileManager.default.removeItem(at: receiver.directory)
        }
        let drive = PublicationDrive(containerURL: { sender.directory })
        let sendingStore = CloudSyncStore(db: sender.db, drive: drive)
        let receivingStore = CloudSyncStore(db: receiver.db, drive: drive)
        let id = CKRecord.ID(recordName: "book-" + UUID().uuidString, zoneID: sender.zoneID)
        let legacy = CKRecord(recordType: "Book", recordID: id)
        let textFile = sender.directory.appendingPathComponent("Legacy.txt")
        try "Chapter One\nA book available offline.".write(to: textFile, atomically: true, encoding: .utf8)
        let source = try await TXTToEPUBConverter.convert(from: textFile)
        defer { try? FileManager.default.removeItem(at: source) }
        let contents = try Data(contentsOf: source)
        legacy["title"] = "Legacy"
        legacy["created"] = Date()
        legacy["mediaType"] = "application/epub+zip"
        legacy["publication"] = CKAsset(fileURL: source)
        legacy["fileName"] = source.lastPathComponent

        let queued = try await sendingStore.applyRemoteRecord(legacy)
        XCTAssertTrue(queued)
        let projection = try await sendingStore.record(for: id)
        let manifest = try XCTUnwrap(projection)
        let name = try XCTUnwrap(manifest["fileName"] as? String)
        XCTAssertTrue(PublicationDrive.valid(name, for: id.recordName))
        XCTAssertFalse(PublicationDrive.valid(name, for: "../another-book"))
        XCTAssertNil(manifest["publication"])
        try await sendingStore.acknowledgeSavedRecord(manifest)
        let original = try await BookRepository(db: sender.db).get(syncID: id.recordName)
        let originalURL = try XCTUnwrap(original?.absoluteFileURL())
        defer { try? FileManager.default.removeItem(at: originalURL) }

        _ = try await receivingStore.applyRemoteRecord(manifest)
        let books = BookRepository(db: receiver.db)
        let entry = try await books.get(syncID: id.recordName)
        let book = try XCTUnwrap(entry)
        XCTAssertEqual(book.driveFile, name)
        XCTAssertFalse(book.fileIsAvailableLocally)
        let download = try XCTUnwrap(book.absoluteFileURL())
        defer { try? FileManager.default.removeItem(at: download) }
        // An upgraded shelf can retain the book and progress without a Drive filename.
        try await receiver.db.write { db in
            try db.execute(sql: "UPDATE book SET driveFile = NULL, url = ?, progression = 0.42 WHERE syncID = ?",
                           arguments: ["missing-old-path.epub", id.recordName])
        }
        let readium = Readium()
        let library = LibraryService(books: books, readium: readium, lcp: LCPModule(readium: readium), drive: drive) { requested in
            XCTAssertEqual(requested.recordName, id.recordName)
            return manifest
        }
        let repaired = try await library.bookForReading(book, syncEnabled: true)
        XCTAssertEqual(repaired.id, book.id)
        XCTAssertEqual(repaired.driveFile, name)
        XCTAssertEqual(repaired.progression, 0.42)
        XCTAssertEqual(try Data(contentsOf: download), contents)
        let senderVC = await MainActor.run { UIViewController() }
        let publication = try await library.openBook(book, sender: senderVC)
        XCTAssertFalse(publication?.readingOrder.isEmpty ?? true)
        do {
            try await drive.removeDownload(name: name, syncID: book.syncID, local: download)
            XCTFail("An unconfirmed upload must keep the offline copy")
        } catch {
            XCTAssertTrue(book.fileIsAvailableLocally)
        }

        let uploadedDrive = PublicationDrive(uploadConfirmed: { _ in true }, containerURL: { sender.directory })
        let verifiedLibrary = LibraryService(books: books, readium: readium, lcp: LCPModule(readium: readium), drive: uploadedDrive) { _ in
            XCTFail("The repaired shelf should already know the Drive file")
            return manifest
        }
        try await verifiedLibrary.removeDownload(book)
        XCTAssertFalse(book.fileIsAvailableLocally)
        let retained = try await books.get(syncID: book.syncID)
        XCTAssertEqual(retained?.id, book.id)
        let redownloaded = try await verifiedLibrary.bookForReading(book, syncEnabled: true)
        XCTAssertEqual(redownloaded.progression, 0.42)
        XCTAssertEqual(try Data(contentsOf: download), contents)

        try await books.remove(XCTUnwrap(book.id))
        try await receivingStore.cleanDeletedDriveFiles()
        let cloudURL = sender.directory.appendingPathComponent("Documents/Publications").appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloudURL.path))
        try await receivingStore.acknowledgeDeletedRecord(id)
        // A re-import before cleanup must protect the active Drive original.
        let reimported = try await addSyncBook(db: receiver.db, syncID: id.recordName)
        try await receivingStore.cleanDeletedDriveFiles()
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloudURL.path))
        try await books.remove(reimported)
        try await receivingStore.acknowledgeDeletedRecord(id)
        try await receivingStore.cleanDeletedDriveFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cloudURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalURL.path))
    }

    func testMissingBookRecoversLegacyAssetAndHonorsConcurrentLibraryDeletion() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        let books = BookRepository(db: context.db)
        let id = try await addSyncBook(db: context.db, syncID: "recover-" + UUID().uuidString)
        let entry = try await books.get(id)
        let book = try XCTUnwrap(entry)
        let url = context.directory.appendingPathComponent("original.epub")
        let contents = Data("Original bytes".utf8)
        try contents.write(to: url)
        let readium = Readium()
        let legacy = CKRecord(recordType: "Book", recordID: .init(recordName: book.syncID, zoneID: context.zoneID))
        legacy["fileName"] = "../Original.epub"
        legacy["publication"] = CKAsset(fileURL: url)
        let library = LibraryService(books: books, readium: readium, lcp: LCPModule(readium: readium)) { _ in legacy }
        let recovered = try await library.bookForReading(book, syncEnabled: true)
        let local = try XCTUnwrap(recovered.absoluteFileURL())
        defer { try? FileManager.default.removeItem(at: local) }
        XCTAssertTrue(Book.isManagedPublication(local))
        XCTAssertEqual(try Data(contentsOf: local), contents)
        XCTAssertTrue(recovered.contentNeedsSync)
        try FileManager.default.removeItem(at: local)

        let deleting = LibraryService(books: books, readium: readium, lcp: LCPModule(readium: readium)) { _ in
            try await books.remove(id)
            return legacy
        }
        do {
            _ = try await deleting.bookForReading(recovered, syncEnabled: true)
            XCTFail("A deleted book must stay deleted")
        } catch LibraryError.bookNotFound {}
        let deleted = try await books.get(id)
        XCTAssertNil(deleted)
    }

    func testUnavailableOriginalAndOfflineFetchKeepShelfForRetry() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        let books = BookRepository(db: context.db)
        let id = try await addSyncBook(db: context.db, syncID: "offline-" + UUID().uuidString)
        let entry = try await books.get(id)
        let book = try XCTUnwrap(entry)
        let readium = Readium()
        for code in [CKError.Code.unknownItem, .networkUnavailable] {
            let library = LibraryService(books: books, readium: readium, lcp: LCPModule(readium: readium)) { _ in throw CKError(code) }
            do {
                _ = try await library.bookForReading(book, syncEnabled: true)
                XCTFail("Expected recovery to report an actionable error")
            } catch {
                XCTAssertEqual(UserError(error).message, CloudSyncL10n.text(code == .unknownItem ? "drive_no_original" : "drive_retry_download"))
            }
        }
        let retained = try await books.get(id)
        XCTAssertEqual(retained?.url, book.url)
    }

    @MainActor
    func testCloudOnlyShelfEntryKeepsAuthorAndReflectsLocalAvailability() async throws {
        let context = try makeCloudSyncTestContext()
        defer { try? FileManager.default.removeItem(at: context.directory) }
        let name = UUID().uuidString + ".epub"
        let book = Book(title: "Shelf transfer test", authors: "Sample Author", type: "application/epub+zip",
                        url: try XCTUnwrap(AnyURL(string: name)), driveFile: name,
                        needsSync: false, contentNeedsSync: false)
        let local = try XCTUnwrap(book.absoluteFileURL())
        defer { try? FileManager.default.removeItem(at: local) }
        let books = BookRepository(db: context.db)
        _ = try await books.add(book)
        let readium = Readium()
        let shelf = try XCTUnwrap(UIStoryboard(name: "Library", bundle: nil)
            .instantiateViewController(withIdentifier: "LibraryViewController") as? LibraryViewController)
        shelf.library = LibraryService(books: books, readium: readium, lcp: LCPModule(readium: readium))
        shelf.loadViewIfNeeded()
        shelf.view.frame = CGRect(x: 0, y: 0, width: 360, height: 720)
        func visibleBook() -> PublicationCollectionViewCell? {
            shelf.view.layoutIfNeeded()
            shelf.collectionView.layoutIfNeeded()
            return shelf.collectionView.visibleCells.compactMap { $0 as? PublicationCollectionViewCell }
                .first { $0.titleLabel.text == book.title }
        }
        for _ in 0..<50 where visibleBook() == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let cloudCell = try XCTUnwrap(visibleBook())
        XCTAssertEqual(cloudCell.authorLabel.text, book.authors)
        XCTAssertEqual(cloudCell.accessibilityHint, CloudSyncL10n.text("drive_download_to_read"))
        try Data("local copy".utf8).write(to: local)
        shelf.collectionView.reloadData()
        let localCell = try XCTUnwrap(visibleBook())
        XCTAssertEqual(localCell.authorLabel.text, book.authors)
        XCTAssertNotEqual(localCell.accessibilityHint, CloudSyncL10n.text("drive_download_to_read"))
    }

    private func makeCloudSyncTestContext() throws -> (
        db: Database,
        store: CloudSyncStore,
        zoneID: CKRecordZone.ID,
        directory: URL
    ) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CloudSyncSupportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let db = try Database(file: directory.appendingPathComponent("database.sqlite"))
        return (
            db,
            CloudSyncStore(db: db),
            CKRecordZone(zoneName: "CloudSyncSupportTests").zoneID,
            directory
        )
    }

    private func addSyncBook(db: Database, syncID: String) async throws -> Book.Id {
        try await BookRepository(db: db).add(
            Book(
                identifier: UUID().uuidString,
                title: "Synced",
                type: "application/epub+zip",
                url: AnyURL(string: "synced.epub")!,
                syncID: syncID,
                needsSync: false,
                contentNeedsSync: false
            )
        )
    }

    private func makeRemoteSessionRecord(
        sessionID: String,
        bookSyncID: String,
        zoneID: CKRecordZone.ID
    ) -> CKRecord {
        let record = CKRecord(
            recordType: CloudSyncRecordType.readingSession.rawValue,
            recordID: CKRecord.ID(
                recordName: CloudSyncIdentifier.readingSession(sessionID: sessionID),
                zoneID: zoneID
            )
        )
        let startedAt = Date(timeIntervalSince1970: 2_000)
        record["schemaVersion"] = Int64(1)
        record["sessionID"] = sessionID
        record["bookSyncID"] = bookSyncID
        record["book"] = CKRecord.Reference(
            recordID: CKRecord.ID(recordName: bookSyncID, zoneID: zoneID),
            action: .deleteSelf
        )
        record["startedAt"] = startedAt
        record["endedAt"] = startedAt.addingTimeInterval(120)
        record["durationSeconds"] = Int64(120)
        record["startProgression"] = 0.25
        record["endProgression"] = 0.35
        record["watchPageTurns"] = Int64(3)
        record["updatedAt"] = startedAt.addingTimeInterval(120)
        return record
    }

}
