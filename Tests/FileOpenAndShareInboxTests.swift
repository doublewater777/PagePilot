import Foundation
import XCTest
@testable import PagePilot

final class FileOpenAndShareInboxTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShareInboxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - ShareInboxStore

    func testStageAndDrainPreservesUnicodeFilenameAndResolvesCollisions() throws {
        let inboxDir = tempRoot.appendingPathComponent("ShareInbox", isDirectory: true)
        let store = ShareInboxStore(inboxDirectory: inboxDir)

        let sourceDir = tempRoot.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let bookA = sourceDir.appendingPathComponent("卓越元素.epub")
        let bookB = sourceDir.appendingPathComponent("copy.epub")
        try Data("epub-a".utf8).write(to: bookA)
        try Data("epub-b".utf8).write(to: bookB)

        let staged1 = try store.stageFile(from: bookA, preferredFilename: "卓越元素.epub", batchID: "batch-1")
        let staged2 = try store.stageFile(from: bookB, preferredFilename: "卓越元素", batchID: "batch-1")

        XCTAssertEqual(staged1.lastPathComponent, "卓越元素.epub")
        XCTAssertEqual(staged2.lastPathComponent, "卓越元素 1.epub")
        XCTAssertEqual(store.pendingFiles(batchID: "batch-1").count, 2)
        XCTAssertEqual(store.pendingFiles(batchID: nil).count, 2)

        store.removeStagedFile(at: staged1)
        XCTAssertEqual(store.pendingFiles(batchID: "batch-1").count, 1)

        store.removeStagedFile(at: staged2)
        XCTAssertTrue(store.pendingFiles(batchID: "batch-1").isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged1.deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inboxDir.path))
    }

    func testStageDataAppendsFallbackExtensionAndRejectsEmptyPayload() throws {
        let inboxDir = tempRoot.appendingPathComponent("ShareInbox", isDirectory: true)
        let store = ShareInboxStore(inboxDirectory: inboxDir)

        XCTAssertThrowsError(try store.stageData(Data(), filename: "note", fallbackExtension: "txt", batchID: "b1")) { error in
            XCTAssertEqual(error as? ShareInboxStore.StoreError, .emptyPayload)
        }

        let staged = try store.stageData(Data("hello world".utf8), filename: "../subdir/My Note", fallbackExtension: "txt", batchID: "b1")
        XCTAssertEqual(staged.lastPathComponent, "My Note.txt")
        XCTAssertEqual(try Data(contentsOf: staged), Data("hello world".utf8))
    }

    func testCleanupStaleBatchesRemovesExpiredAndEmptyButKeepsFresh() throws {
        let inboxDir = tempRoot.appendingPathComponent("ShareInbox", isDirectory: true)
        let store = ShareInboxStore(inboxDirectory: inboxDir)

        let staleFile = try store.stageData(Data("old".utf8), filename: "old.pdf", batchID: "stale-batch")
        let freshFile = try store.stageData(Data("new".utf8), filename: "new.epub", batchID: "fresh-batch")

        let staleBatchDir = staleFile.deletingLastPathComponent()
        let expiredDate = Date().addingTimeInterval(-(ShareInboxStore.staleBatchMaxAge + 600))
        try FileManager.default.setAttributes([.modificationDate: expiredDate], ofItemAtPath: staleBatchDir.path)

        let emptyBatchDir = inboxDir.appendingPathComponent("empty-batch", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyBatchDir, withIntermediateDirectories: true)

        store.cleanupStaleBatches()

        XCTAssertFalse(FileManager.default.fileExists(atPath: staleBatchDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyBatchDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshFile.path))
    }

    // MARK: - Deep Link Routing

    func testImportInboxDeepLinkRoundTripsBatchID() throws {
        let deepLink = try XCTUnwrap(ShareInboxStore.makeImportInboxDeepLink(batchID: "ABC-123_xyz"))
        XCTAssertEqual(deepLink.absoluteString, "pagepilot://import-inbox?batch=ABC-123_xyz")
        XCTAssertEqual(WebArticleToEPUBConverter.parseAppDeepLink(deepLink), .importInbox(batchID: "ABC-123_xyz"))

        let bareDeepLink = try XCTUnwrap(URL(string: "pagepilot://import-inbox"))
        XCTAssertEqual(WebArticleToEPUBConverter.parseAppDeepLink(bareDeepLink), .importInbox(batchID: nil))
    }

    // MARK: - App Bundle Document Registration & Action Extension Guards

    func testMainBundleDocumentTypesAndUTIDeclarationsAreWellFormed() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)

        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)
        XCTAssertEqual(info["UIFileSharingEnabled"] as? Bool, true)

        let documentTypes = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]])
        let registeredUTIs = Set(documentTypes.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })

        for expectedUTI in [
            "org.idpf.epub-container",
            "com.apple.ibooks.epub",
            "com.adobe.pdf",
            "public.plain-text",
            "net.daringfireball.markdown",
            "cx.c3.cbz-archive",
            "public.zip-archive",
            "org.readium.zab",
        ] {
            XCTAssertTrue(registeredUTIs.contains(expectedUTI), "Missing document type UTI: \(expectedUTI)")
        }

        XCTAssertFalse(registeredUTIs.contains("public.directory"), "iOS app must not claim ownership of public.directory")

        for entry in documentTypes {
            XCTAssertEqual(entry["LSHandlerRank"] as? String, "Alternate", "Document type \(entry["CFBundleTypeName"] ?? "") should use Alternate rank")
            XCTAssertEqual(entry["CFBundleTypeRole"] as? String, "Viewer")
        }

        let imported = try XCTUnwrap(info["UTImportedTypeDeclarations"] as? [[String: Any]])
        let importedIDs = Set(imported.compactMap { $0["UTTypeIdentifier"] as? String })
        XCTAssertTrue(importedIDs.contains("org.idpf.epub-container"))
        XCTAssertTrue(importedIDs.contains("com.apple.ibooks.epub"))
        XCTAssertTrue(importedIDs.contains("net.daringfireball.markdown"))

        let exported = info["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
        for declaration in imported + exported {
            if let identifier = declaration["UTTypeIdentifier"] as? String {
                XCTAssertEqual(identifier, identifier.trimmingCharacters(in: .whitespacesAndNewlines), "Whitespace in UTTypeIdentifier: \(identifier)")
            }
            for parent in declaration["UTTypeConformsTo"] as? [String] ?? [] {
                XCTAssertEqual(parent, parent.trimmingCharacters(in: .whitespacesAndNewlines), "Whitespace in UTTypeConformsTo: '\(parent)'")
            }
        }
    }

    func testEmbeddedImportActionExtensionBundleIsConfiguredForShareSheet() throws {
        let plugInsURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let extensionURL = plugInsURL.appendingPathComponent("PagePilotImportAction.appex", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extensionURL.path), "PagePilotImportAction.appex must be embedded in PlugIns")

        let infoURL = extensionURL.appendingPathComponent("Info.plist")
        let plistData = try Data(contentsOf: infoURL)
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])

        let extensionDict = try XCTUnwrap(info["NSExtension"] as? [String: Any])
        XCTAssertEqual(extensionDict["NSExtensionPointIdentifier"] as? String, "com.apple.ui-services")
        let principalClass = try XCTUnwrap(extensionDict["NSExtensionPrincipalClass"] as? String)
        XCTAssertTrue(principalClass.hasSuffix(".ImportActionViewController"), "Unexpected principal class: \(principalClass)")

        let attributes = try XCTUnwrap(extensionDict["NSExtensionAttributes"] as? [String: Any])
        let activationRule = try XCTUnwrap(attributes["NSExtensionActivationRule"] as? String)
        XCTAssertFalse(activationRule.contains("TRUEPREDICATE"), "App Store rejects TRUEPREDICATE activation rules")
        XCTAssertFalse(activationRule.contains(" NONE "), "Avoid NONE with UTI-CONFORMS-TO in NSExtensionActivationRule")
        XCTAssertTrue(activationRule.contains("org.idpf.epub-container"))
        XCTAssertTrue(activationRule.contains("com.apple.ibooks.epub"))
        XCTAssertTrue(activationRule.contains("com.adobe.pdf"))
        XCTAssertTrue(activationRule.contains("public.file-url"))
        XCTAssertTrue(activationRule.contains("public.item"))
        XCTAssertTrue(activationRule.contains("com.apple.package"))

        // Evaluate the real predicate across iCloud Drive Send Copy, thumbnail-paired files, packages, and media exclusions.
        final class MockAttachment: NSObject {
            @objc let registeredTypeIdentifiers: [String]
            init(_ types: [String]) { self.registeredTypeIdentifiers = types }
        }
        final class MockExtensionItem: NSObject {
            @objc let attachments: [MockAttachment]
            init(_ attachments: [MockAttachment]) { self.attachments = attachments }
        }
        final class MockRoot: NSObject {
            @objc let extensionItems: [MockExtensionItem]
            init(_ items: [MockExtensionItem]) { self.extensionItems = items }
        }

        let predicate = NSPredicate(format: activationRule)
        func matches(_ types: [String]) -> Bool {
            predicate.evaluate(with: MockRoot([MockExtensionItem([MockAttachment(types)])]))
        }

        XCTAssertTrue(matches(["org.idpf.epub-container"]))
        XCTAssertTrue(matches(["com.adobe.pdf", "public.file-url"]))
        XCTAssertTrue(matches(["public.file-url", "public.png"]), "iCloud / Files Send Copy with cover thumbnail must match")
        XCTAssertTrue(matches(["public.data"]), "Cloud placeholder / generic file data must match")
        XCTAssertTrue(matches(["public.item"]), "Generic iCloud item must match")
        XCTAssertTrue(matches(["com.apple.package"]), "Unpacked Apple Books EPUB package must match")
        XCTAssertTrue(matches(["public.url"]), "Safari web article URL must match")
        XCTAssertFalse(matches(["public.jpeg"]), "Pure photo share should not activate ebook importer")
        XCTAssertFalse(matches(["public.heic"]), "Pure HEIC photo share should not activate ebook importer")
        XCTAssertFalse(matches(["com.apple.quicktime-movie"]), "Pure movie share should not activate ebook importer")
        XCTAssertFalse(matches(["public.folder"]), "Plain folder should not activate ebook importer")

        let localizations = Set(info["CFBundleLocalizations"] as? [String] ?? [])
        XCTAssertTrue(Set(["zh-Hans", "en", "es", "fr", "de"]).isSubset(of: localizations))
    }
}
