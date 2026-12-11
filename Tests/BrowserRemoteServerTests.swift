//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import XCTest
@testable import PagePilot

final class BrowserRemoteServerTests: XCTestCase {

    func testProtocolParsesHelloStatusSendPageAndPing() throws {
        let helloJSON = try JSONSerialization.data(withJSONObject: [
            "type": "hello",
            "pin": " 4829 ",
            "clientName": "Chrome · macOS",
            "pageTitle": "How to Do Great Work",
            "pageUrl": "https://paulgraham.com/greatwork.html",
            "progress": 1.4,
            "mode": "scroll",
            "scrollRatio": 0.45,
            "zoom": 1.25,
            "tabIndex": 2,
            "tabCount": 5,
            "autoScrollSpeed": 2
        ])
        XCTAssertEqual(
            BrowserRemoteProtocol.parseIncoming(helloJSON),
            .hello(
                pin: "4829",
                clientName: "Chrome · macOS",
                pageTitle: "How to Do Great Work",
                pageURL: "https://paulgraham.com/greatwork.html",
                progress: 1.0,
                meta: BrowserRemoteTabMetadata(
                    mode: "scroll",
                    scrollRatio: 0.45,
                    zoom: 1.25,
                    tabIndex: 2,
                    tabCount: 5,
                    autoScrollSpeed: 2
                )
            )
        )

        let statusJSON = try JSONSerialization.data(withJSONObject: [
            "type": "status",
            "replyTo": "cmd-1",
            "ok": true,
            "didTurnPage": false,
            "pageTitle": "Page 2",
            "pageUrl": "https://example.com/article",
            "progress": -0.2,
            "mode": "scroll"
        ])
        XCTAssertEqual(
            BrowserRemoteProtocol.parseIncoming(statusJSON),
            .status(
                replyTo: "cmd-1",
                ok: true,
                didTurnPage: false,
                pageTitle: "Page 2",
                pageURL: "https://example.com/article",
                progress: 0.0,
                mode: "scroll",
                meta: BrowserRemoteTabMetadata(
                    mode: "scroll",
                    scrollRatio: 0.85,
                    zoom: 1.0,
                    tabIndex: 0,
                    tabCount: 0,
                    autoScrollSpeed: 0
                )
            )
        )

        let sendPageJSON = try JSONSerialization.data(withJSONObject: [
            "type": "send_page",
            "requestId": "req-42",
            "url": "https://example.com/post",
            "title": "Sample Post",
            "html": "<html><body><article><p>Body</p></article></body></html>"
        ])
        XCTAssertEqual(
            BrowserRemoteProtocol.parseIncoming(sendPageJSON),
            .sendPage(
                requestId: "req-42",
                url: "https://example.com/post",
                title: "Sample Post",
                html: "<html><body><article><p>Body</p></article></body></html>"
            )
        )

        let pingJSON = try JSONSerialization.data(withJSONObject: ["type": "ping"])
        XCTAssertEqual(BrowserRemoteProtocol.parseIncoming(pingJSON), .ping)
    }

    func testLiveLoopbackWebSocketRejectsInvalidPINAndRateLimitsBruteForce() async throws {
        let server = BrowserRemoteServer(preferredPort: 0, fixedPIN: "2468")
        server.start()
        defer { server.stop() }

        let port = try await waitForListeningPort(server: server)

        // 5 failed attempts trigger RATE_LIMITED on the 6th.
        for attempt in 1...6 {
            let ws = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
            ws.resume()
            defer { ws.cancel(with: .normalClosure, reason: nil) }

            let badHello = #"{"type":"hello","pin":"9999","clientName":"Chrome · macOS","pageTitle":"Test","pageUrl":"https://example.com","progress":0}"#
            try await ws.send(.string(badHello))

            let reply = try await receiveJSON(from: ws)
            XCTAssertEqual(reply["type"] as? String, "error")
            if attempt < 6 {
                XCTAssertEqual(reply["code"] as? String, "INVALID_PIN")
            } else {
                XCTAssertEqual(reply["code"] as? String, "RATE_LIMITED")
            }
            XCTAssertFalse(server.isConnected)
        }
    }

    func testLiveLoopbackWebSocketTurnTimeoutReturnsFalseAndDoesNotClaimTurn() async throws {
        let server = BrowserRemoteServer(preferredPort: 0, fixedPIN: "2468")
        server.start()
        defer { server.stop() }

        let port = try await waitForListeningPort(server: server)
        let ws = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        let hello = #"{"type":"hello","pin":"2468","clientName":"Chrome · macOS","pageTitle":"Timeout Test","pageUrl":"https://example.com/t","progress":0.1}"#
        try await ws.send(.string(hello))
        _ = try await receiveJSON(from: ws)
        try await waitUntil { server.isConnected }

        let exp = expectation(description: "turn timeout")
        var snapshotResult: BrowserRemoteSnapshot?
        // Client intentionally never sends status reply -> must time out with ok=false, didTurnPage=false.
        server.sendTurnCommand(.next, source: "iphone", timeout: 0.35) { snapshot in
            snapshotResult = snapshot
            exp.fulfill()
        }
        _ = try await receiveJSON(from: ws) // consume outgoing turn command

        await fulfillment(of: [exp], timeout: 2.0)
        XCTAssertEqual(snapshotResult?.ok, false)
        XCTAssertEqual(snapshotResult?.didTurnPage, false)
        XCTAssertEqual(snapshotResult?.errorCode, "RELAY_TIMEOUT")
    }

    func testLiveLoopbackWebSocketTurnAndSendPageFlow() async throws {
        let server = BrowserRemoteServer(preferredPort: 0, fixedPIN: "2468")
        var capturedPageURL: URL?
        var capturedHTML: String?
        server.onReceivePageFromBrowser = { url, title, html, ack in
            capturedPageURL = url
            capturedHTML = html
            ack(true, title.isEmpty ? "Imported" : title, nil)
        }
        server.start()
        defer { server.stop() }

        let port = try await waitForListeningPort(server: server)
        let ws = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        // 1. Pair with valid PIN
        let hello = #"{"type":"hello","pin":"2468","clientName":"Chrome · macOS","pageTitle":"The Art of Reading","pageUrl":"https://example.com/art","progress":0.25}"#
        try await ws.send(.string(hello))

        let welcome = try await receiveJSON(from: ws)
        XCTAssertEqual(welcome["type"] as? String, "welcome")
        XCTAssertEqual(welcome["ok"] as? Bool, true)

        try await waitUntil { server.isConnected && server.currentPageTitle == "The Art of Reading" }
        XCTAssertEqual(server.connectedClientName, "Chrome · macOS")
        XCTAssertEqual(server.currentProgress, 0.25, accuracy: 0.001)

        // 2. Send a turn command from iPhone -> verify browser receives it and replies with didTurnPage=true
        let turnExp = expectation(description: "turn completion")
        var receivedSnapshot: BrowserRemoteSnapshot?
        server.sendTurnCommand(.next, source: "iphone", timeout: 4.0) { snapshot in
            receivedSnapshot = snapshot
            turnExp.fulfill()
        }

        let turnMsg = try await receiveJSON(from: ws)
        XCTAssertEqual(turnMsg["type"] as? String, "turn")
        XCTAssertEqual(turnMsg["direction"] as? String, "next")
        XCTAssertEqual(turnMsg["source"] as? String, "iphone")
        let cmdID = try XCTUnwrap(turnMsg["id"] as? String)

        let statusReply = try JSONSerialization.data(withJSONObject: [
            "type": "status",
            "replyTo": cmdID,
            "ok": true,
            "didTurnPage": true,
            "pageTitle": "The Art of Reading",
            "pageUrl": "https://example.com/art",
            "progress": 0.55,
            "mode": "scroll"
        ])
        try await ws.send(.string(String(decoding: statusReply, as: UTF8.self)))

        await fulfillment(of: [turnExp], timeout: 3.0)
        XCTAssertEqual(receivedSnapshot?.ok, true)
        XCTAssertEqual(receivedSnapshot?.didTurnPage, true)
        XCTAssertEqual(receivedSnapshot?.progress ?? 0, 0.55, accuracy: 0.001)
        try await waitUntil { abs(server.currentProgress - 0.55) < 0.001 }

        // 3. Push a web page from browser with requestId -> verify requestId echoed in send_page_ack
        let sendPagePayload = try JSONSerialization.data(withJSONObject: [
            "type": "send_page",
            "requestId": "import-req-77",
            "url": "https://example.com/art",
            "title": "The Art of Reading",
            "html": "<html><body><article><h1>The Art of Reading</h1><p>Long paragraph content here for testing.</p></article></body></html>"
        ])
        try await ws.send(.string(String(decoding: sendPagePayload, as: UTF8.self)))

        let ack = try await receiveJSON(from: ws)
        XCTAssertEqual(ack["type"] as? String, "send_page_ack")
        XCTAssertEqual(ack["requestId"] as? String, "import-req-77")
        XCTAssertEqual(ack["ok"] as? Bool, true)
        XCTAssertEqual(ack["title"] as? String, "The Art of Reading")
        XCTAssertEqual(capturedPageURL?.absoluteString, "https://example.com/art")
        XCTAssertTrue(capturedHTML?.contains("Long paragraph content") == true)
        try await waitUntil { server.lastImportedPageTitle == "The Art of Reading" }

        // 4. Stream continuous scroll delta & browser utility actions (zoom + auto-scroll)
        server.sendScrollDelta(145.4, smooth: false, source: "iphone")
        let scrollMsg = try await receiveJSON(from: ws)
        XCTAssertEqual(scrollMsg["type"] as? String, "scroll")
        XCTAssertEqual(scrollMsg["deltaY"] as? Int, 145)
        XCTAssertEqual(scrollMsg["smooth"] as? Bool, false)

        let zoomExp = expectation(description: "zoom action completion")
        server.sendAction(.zoomIn, source: "iphone") { snapshot in
            XCTAssertTrue(snapshot.ok)
            zoomExp.fulfill()
        }
        let zoomMsg = try await receiveJSON(from: ws)
        XCTAssertEqual(zoomMsg["type"] as? String, "action")
        XCTAssertEqual(zoomMsg["action"] as? String, "zoom_in")
        let zoomCmdID = try XCTUnwrap(zoomMsg["id"] as? String)

        let zoomReply = try JSONSerialization.data(withJSONObject: [
            "type": "status",
            "replyTo": zoomCmdID,
            "ok": true,
            "didTurnPage": false,
            "pageTitle": "The Art of Reading",
            "pageUrl": "https://example.com/art",
            "progress": 0.62,
            "mode": "scroll",
            "scrollRatio": 0.45,
            "zoom": 1.25,
            "tabIndex": 2,
            "tabCount": 4,
            "autoScrollSpeed": 1
        ])
        try await ws.send(.string(String(decoding: zoomReply, as: UTF8.self)))
        await fulfillment(of: [zoomExp], timeout: 3.0)
        try await waitUntil {
            abs(server.currentZoom - 1.25) < 0.001
                && server.currentTabIndex == 2
                && server.currentTabCount == 4
                && server.autoScrollSpeed == 1
                && abs(server.currentScrollRatio - 0.45) < 0.001
        }
    }

    func testConvertPreFetchedHTMLProducesOfflineEPUBAndRespectsFallbackTitle() async throws {
        let html = """
        <!doctype html>
        <html lang="en">
        <head><title>Authenticated Member Essay</title></head>
        <body>
          <article>
            <h1>Authenticated Member Essay</h1>
            <p>Reading behind a desktop browser login works offline once pushed into PagePilot as an EPUB book.</p>
            <p>Second paragraph adds enough clean body copy to pass readability extraction thresholds cleanly.</p>
          </article>
        </body>
        </html>
        """
        let sourceURL = try XCTUnwrap(URL(string: "https://members.example.com/essays/offline"))
        let result = try await WebArticleToEPUBConverter.convertPreFetchedHTML(
            html,
            url: sourceURL,
            fallbackTitle: "Fallback Title"
        )
        defer { try? FileManager.default.removeItem(at: result.epubURL) }

        XCTAssertEqual(result.title, "Authenticated Member Essay")
        XCTAssertEqual(result.sourceHost, "members.example.com")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.epubURL.path))

        // When page HTML has no <title> or <h1>, browser fallbackTitle must beat bare hostname.
        let untitledHTML = """
        <!doctype html>
        <html lang="en">
        <body>
          <article>
            <p>This single-page app article sets its title dynamically in the browser tab instead of inside static HTML tags.</p>
            <p>Second paragraph ensures readability extraction succeeds reliably with substantial body copy.</p>
          </article>
        </body>
        </html>
        """
        let fallbackResult = try await WebArticleToEPUBConverter.convertPreFetchedHTML(
            untitledHTML,
            url: sourceURL,
            fallbackTitle: "Dynamic Tab Title"
        )
        defer { try? FileManager.default.removeItem(at: fallbackResult.epubURL) }
        XCTAssertEqual(fallbackResult.title, "Dynamic Tab Title")
    }

    func testBrowserRemoteLocalizationKeysExistAcrossAllLocales() throws {
        let requiredKeys = [
            "done_button",
            "phone_control_mode_device",
            "phone_control_mode_browser",
            "phone_control_mode_device_short",
            "phone_control_mode_browser_short",
            "browser_remote_connected_default",
            "browser_remote_disconnect",
            "browser_remote_waiting_title",
            "browser_remote_refresh_pin",
            "browser_remote_address_label",
            "browser_remote_pin_label",
            "browser_remote_setup_hint",
            "browser_remote_ready_title",
            "browser_remote_imported_toast_format",
            "browser_remote_zoom_reset",
            "browser_remote_action_back",
            "browser_remote_action_prev_tab",
            "browser_remote_action_next_tab",
            "browser_remote_action_zoom_out",
            "browser_remote_action_zoom_in",
            "browser_remote_action_auto_scroll",
            "browser_remote_action_save_book",
            "browser_remote_action_save_shelf",
            "browser_remote_action_tabs",
            "browser_remote_action_top",
            "browser_remote_action_stop",
            "browser_remote_auto_scroll_running",
            "browser_remote_trackpad_hint",
            "browser_remote_trackpad_a11y_label",
            "browser_remote_fine_scrolling_format",
            "browser_remote_flip_auto",
            "browser_remote_flip_scroll",
            "browser_remote_flip_keys",
            "browser_remote_step_half",
            "browser_remote_step_full",
            "browser_remote_free_pill_format",
            "browser_remote_menu_more",
            "browser_remote_menu_flip_mode",
            "browser_remote_menu_scroll_step",
            "browser_remote_menu_disconnect",
            "browser_remote_menu_refresh_pin",
            "browser_remote_rotate_pin_confirm_title",
            "browser_remote_rotate_pin_confirm_message"
        ]
        let bundle = Bundle(for: BrowserRemoteServer.self)
        for locale in ["en", "zh-Hans", "de", "es", "fr"] {
            guard let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "\(locale).lproj"),
                  let dict = NSDictionary(contentsOfFile: path) as? [String: String] else {
                XCTFail("Missing Localizable.strings for \(locale)")
                continue
            }
            for key in requiredKeys {
                XCTAssertNotNil(dict[key], "Missing key \(key) in \(locale)")
                XCTAssertFalse(dict[key]?.isEmpty ?? true, "Empty value for \(key) in \(locale)")
            }
        }
    }

    // MARK: - Helpers

    private func waitForListeningPort(server: BrowserRemoteServer) async throws -> UInt16 {
        try await waitUntil { server.isListening && server.port > 0 }
        return server.port
    }

    private func waitUntil(timeout: TimeInterval = 4.0, condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await MainActor.run(body: condition) {
                return
            }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTFail("Timed out waiting for condition")
    }

    private func receiveJSON(from ws: URLSessionWebSocketTask) async throws -> [String: Any] {
        let message = try await ws.receive()
        let data: Data
        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let raw):
            data = raw
        @unknown default:
            throw URLError(.cannotDecodeContentData)
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
