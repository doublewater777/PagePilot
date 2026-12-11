//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class WebDAVServiceTests: XCTestCase {

    func testNormalizeServerURLAppendsSchemeAndTrailingSlash() {
        XCTAssertEqual(
            WebDAVClient.normalizeServerURL("dav.jianguoyun.com/dav")?.absoluteString,
            "https://dav.jianguoyun.com/dav/"
        )
        XCTAssertEqual(
            WebDAVClient.normalizeServerURL("http://192.168.1.100:5244/dav")?.absoluteString,
            "http://192.168.1.100:5244/dav/"
        )
        XCTAssertNil(WebDAVClient.normalizeServerURL("ftp://example.com"))
        XCTAssertNil(WebDAVClient.normalizeServerURL("   "))
    }

    func testAuthorizationHeaderEncodesBasicCredentials() {
        let header = WebDAVClient.authorizationHeader(username: "reader@example.com", password: "secret")
        XCTAssertEqual(header, "Basic cmVhZGVyQGV4YW1wbGUuY29tOnNlY3JldA==")
        XCTAssertNil(WebDAVClient.authorizationHeader(username: "  ", password: ""))
    }

    func testParsePropfindXMLHandlesMixedNamespacesPercentEncodedNamesAndSorting() throws {
        // Simulates a real Jianguoyun / Synology / Nextcloud PROPFIND response.
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response>
            <d:href>/dav/Books/</d:href>
            <d:propstat>
              <d:prop>
                <d:resourcetype><d:collection/></d:resourcetype>
              </d:prop>
            </d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/Books/%E4%B8%89%E4%BD%93.epub</d:href>
            <d:propstat>
              <d:prop>
                <d:displayname>三体.epub</d:displayname>
                <d:resourcetype/>
                <d:getcontentlength>1048576</d:getcontentlength>
              </d:prop>
            </d:propstat>
          </d:response>
          <D:response xmlns:D="DAV:">
            <D:href>/dav/Books/SciFi/</D:href>
            <D:propstat>
              <D:prop>
                <D:resourcetype><D:collection/></D:resourcetype>
              </D:prop>
            </D:propstat>
          </D:response>
          <response>
            <href>/dav/Books/Dune.pdf</href>
            <propstat>
              <prop>
                <resourcetype/>
                <getcontentlength>524288</getcontentlength>
              </prop>
            </propstat>
          </response>
          <d:response>
            <d:href>/dav/Books/.DS_Store</d:href>
            <d:propstat>
              <d:prop>
                <d:resourcetype/>
              </d:prop>
            </d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/Books/cover.jpg</d:href>
            <d:propstat>
              <d:prop>
                <d:resourcetype/>
              </d:prop>
            </d:propstat>
          </d:response>
        </d:multistatus>
        """
        let base = try XCTUnwrap(URL(string: "https://dav.jianguoyun.com/dav/Books/"))
        let items = try WebDAVClient.parsePropfindXML(Data(xml.utf8), directoryURL: base)

        // Excludes current directory (/dav/Books/) and hidden dotfiles (.DS_Store).
        XCTAssertEqual(items.count, 4)

        // Directories sort first.
        XCTAssertEqual(items[0].name, "SciFi")
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[0].url.absoluteString, "https://dav.jianguoyun.com/dav/Books/SciFi/")

        // Supported vs unsupported files.
        let santi = try XCTUnwrap(items.first { $0.name == "三体.epub" })
        XCTAssertTrue(santi.isSupportedBook)
        XCTAssertEqual(santi.contentLength, 1_048_576)

        let dune = try XCTUnwrap(items.first { $0.name == "Dune.pdf" })
        XCTAssertTrue(dune.isSupportedBook)

        let cover = try XCTUnwrap(items.first { $0.name == "cover.jpg" })
        XCTAssertFalse(cover.isSupportedBook)
    }

    func testAccountStorePersistsSavesUpdatesAndDeletes() throws {
        let suite = "WebDAVAccountStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WebDAVAccountStore(defaults: defaults, usesKeychain: false)
        XCTAssertTrue(store.accounts.isEmpty)

        var account = WebDAVAccount(
            name: "Home NAS",
            baseURLString: "http://192.168.1.50:5244/dav/",
            username: "admin",
            presetID: WebDAVPreset.synologyNAS.rawValue
        )
        store.save(account, password: "ignored-in-test-mode")
        XCTAssertEqual(store.accounts.count, 1)

        // Reload from persisted defaults
        let reloaded = WebDAVAccountStore(defaults: defaults, usesKeychain: false)
        XCTAssertEqual(reloaded.accounts, [account])

        account.name = "Living Room NAS"
        reloaded.save(account, password: "")
        XCTAssertEqual(reloaded.accounts.first?.name, "Living Room NAS")

        reloaded.delete(account)
        XCTAssertTrue(reloaded.accounts.isEmpty)
    }

    func testWebDAVLocalizationKeysExistInAllSupportedLocales() throws {
        XCTAssertEqual(WebDAVPreset.allCases.count, 10)
        for preset in WebDAVPreset.allCases {
            XCTAssertFalse(preset.defaultURLString.isEmpty)
            XCTAssertFalse(preset.systemImage.isEmpty)
        }
        let keys = [
            "library_webdav_cloud",
            "webdav_nav_title",
            "webdav_add_server",
            "webdav_empty_title",
            "webdav_preset_jianguoyun",
            "webdav_preset_alist",
            "webdav_preset_nas",
            "webdav_preset_calibre",
            "webdav_preset_nextcloud",
            "webdav_preset_infinicloud",
            "webdav_preset_koofr",
            "webdav_preset_pcloud",
            "webdav_preset_yandex",
            "webdav_preset_custom",
            "webdav_hint_jianguoyun",
            "webdav_hint_alist",
            "webdav_hint_koofr",
            "webdav_hint_infinicloud",
            "webdav_hint_pcloud",
            "webdav_test_connection",
            "webdav_test_success",
            "webdav_import_button",
            "webdav_open_book",
            "webdav_save_button",
        ]
        for lang in ["en", "zh-Hans", "de", "es", "fr"] {
            let bundleURL = try XCTUnwrap(Bundle.main.url(forResource: lang, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: bundleURL))
            for key in keys {
                let localized = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(localized, key, "Missing \(key) in \(lang)")
                XCTAssertFalse(localized.isEmpty, "Empty \(key) in \(lang)")
            }
        }
    }
}
