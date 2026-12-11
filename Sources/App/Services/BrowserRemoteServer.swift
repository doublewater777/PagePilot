//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import Network
import UIKit

enum BrowserRemoteAction: String {
    case tabPrev = "tab_prev"
    case tabNext = "tab_next"
    case historyBack = "history_back"
    case historyForward = "history_forward"
    case zoomIn = "zoom_in"
    case zoomOut = "zoom_out"
    case zoomReset = "zoom_reset"
    case scrollTop = "scroll_top"
    case scrollBottom = "scroll_bottom"
    case autoScroll = "auto_scroll"
    case setMode = "set_mode"
    case requestSendPage = "request_send_page"
}

enum BrowserRemoteFlipMode: String, CaseIterable {
    case auto
    case scroll
    case keys
}

struct BrowserRemoteTabMetadata: Equatable {
    let mode: String
    let scrollRatio: Double
    let zoom: Double
    let tabIndex: Int
    let tabCount: Int
    let autoScrollSpeed: Int

    static let `default` = BrowserRemoteTabMetadata(
        mode: "auto",
        scrollRatio: 0.85,
        zoom: 1.0,
        tabIndex: 0,
        tabCount: 0,
        autoScrollSpeed: 0
    )
}

/// Wire protocol messages exchanged between iPhone PagePilot and the desktop browser extension.
enum BrowserRemoteProtocol {
    static let defaultPort: UInt16 = 8765
    static let maxFailedPINAttempts = 5
    static let pinLockoutSeconds: TimeInterval = 30
    static let handshakeTimeoutSeconds: TimeInterval = 6

    enum IncomingMessage: Equatable {
        case hello(pin: String, clientName: String, pageTitle: String, pageURL: String, progress: Double, meta: BrowserRemoteTabMetadata)
        case status(replyTo: String?, ok: Bool, didTurnPage: Bool, pageTitle: String, pageURL: String, progress: Double, mode: String, meta: BrowserRemoteTabMetadata)
        case sendPage(requestId: String?, url: String, title: String, html: String?)
        case ping
    }

    static func parseIncoming(_ data: Data) -> IncomingMessage? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            return nil
        }

        switch type {
        case "hello":
            let pin = (obj["pin"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let clientName = (obj["clientName"] as? String ?? "Browser").trimmingCharacters(in: .whitespacesAndNewlines)
            let pageTitle = (obj["pageTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let pageURL = (obj["pageUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let progress = clampProgress(obj["progress"] as? Double ?? 0)
            let meta = parseMetadata(obj)
            return .hello(pin: pin, clientName: clientName, pageTitle: pageTitle, pageURL: pageURL, progress: progress, meta: meta)

        case "status":
            let replyTo = obj["replyTo"] as? String
            let ok = obj["ok"] as? Bool ?? true
            let didTurnPage = obj["didTurnPage"] as? Bool ?? ok
            let pageTitle = (obj["pageTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let pageURL = (obj["pageUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let progress = clampProgress(obj["progress"] as? Double ?? 0)
            let meta = parseMetadata(obj)
            return .status(
                replyTo: replyTo,
                ok: ok,
                didTurnPage: didTurnPage,
                pageTitle: pageTitle,
                pageURL: pageURL,
                progress: progress,
                mode: meta.mode,
                meta: meta
            )

        case "send_page":
            let requestId = obj["requestId"] as? String
            let url = (obj["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let html = obj["html"] as? String
            guard !url.isEmpty else { return nil }
            return .sendPage(requestId: requestId, url: url, title: title, html: html)

        case "ping":
            return .ping

        default:
            return nil
        }
    }

    private static func parseMetadata(_ obj: [String: Any]) -> BrowserRemoteTabMetadata {
        let mode = (obj["mode"] as? String ?? "auto").lowercased()
        let rawRatio = (obj["scrollRatio"] as? Double) ?? 0.85
        let ratio = rawRatio.isFinite ? min(1.0, max(0.25, rawRatio)) : 0.85
        let rawZoom = (obj["zoom"] as? Double) ?? 1.0
        let zoom = rawZoom.isFinite ? min(3.0, max(0.5, rawZoom)) : 1.0
        let tabIndex = max(0, obj["tabIndex"] as? Int ?? 0)
        let tabCount = max(0, obj["tabCount"] as? Int ?? 0)
        let autoSpeed = min(3, max(0, obj["autoScrollSpeed"] as? Int ?? 0))
        return BrowserRemoteTabMetadata(
            mode: mode,
            scrollRatio: ratio,
            zoom: zoom,
            tabIndex: tabIndex,
            tabCount: tabCount,
            autoScrollSpeed: autoSpeed
        )
    }

    static func encodeJSON(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object)
    }

    static func turnCommandPayload(id: String, direction: PageCommand, source: String) -> Data? {
        encodeJSON([
            "type": "turn",
            "id": id,
            "direction": direction.rawValue,
            "source": source,
        ])
    }

    static func scrollDeltaPayload(deltaY: Double, smooth: Bool, source: String) -> Data? {
        let clamped = deltaY.isFinite ? min(2400, max(-2400, deltaY)) : 0
        return encodeJSON([
            "type": "scroll",
            "deltaY": Int(clamped.rounded()),
            "smooth": smooth,
            "source": source,
        ])
    }

    static func actionCommandPayload(
        id: String,
        action: BrowserRemoteAction,
        params: [String: Any] = [:],
        source: String
    ) -> Data? {
        var obj = params
        obj["type"] = "action"
        obj["id"] = id
        obj["action"] = action.rawValue
        obj["source"] = source
        return encodeJSON(obj)
    }

    static func welcomePayload(deviceName: String) -> Data? {
        encodeJSON([
            "type": "welcome",
            "ok": true,
            "deviceName": deviceName,
        ])
    }

    static func errorPayload(code: String, message: String) -> Data? {
        encodeJSON([
            "type": "error",
            "ok": false,
            "code": code,
            "message": message,
        ])
    }

    static func sendPageAckPayload(requestId: String?, ok: Bool, title: String?, message: String?) -> Data? {
        var obj: [String: Any] = [
            "type": "send_page_ack",
            "ok": ok,
        ]
        if let requestId { obj["requestId"] = requestId }
        if let title { obj["title"] = title }
        if let message { obj["message"] = message }
        return encodeJSON(obj)
    }

    static func pongPayload() -> Data? {
        encodeJSON(["type": "pong"])
    }

    static func generatePIN() -> String {
        String(format: "%04d", Int.random(in: 1000...9999))
    }

    private static func clampProgress(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1.0, max(0.0, value))
    }
}

struct BrowserRemoteSnapshot: Equatable {
    let ok: Bool
    let didTurnPage: Bool
    let pageTitle: String
    let pageURL: String
    let progress: Double
    let clientName: String
    let errorCode: String?
}

extension Notification.Name {
    static let browserRemotePageReceived = Notification.Name("pagepilot.browserRemotePageReceived")
}

/// Lightweight local-network RFC 6455 WebSocket server hosted by PagePilot on iPhone.
/// Allows a desktop Chrome/Edge extension on the same Wi-Fi to connect with a 4-digit PIN
/// so users can flip/scroll webpages hands-free from Phone Control, Apple Watch, or AirPods.
final class BrowserRemoteServer: ObservableObject {
    static let shared = BrowserRemoteServer()

    @Published private(set) var isListening: Bool = false
    @Published private(set) var isConnected: Bool = false
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var localHostAddress: String = ""
    @Published private(set) var pairingPIN: String = BrowserRemoteProtocol.generatePIN()
    @Published private(set) var connectedClientName: String = ""
    @Published private(set) var currentPageTitle: String = ""
    @Published private(set) var currentPageURL: String = ""
    @Published private(set) var currentProgress: Double = 0
    @Published private(set) var currentZoom: Double = 1.0
    @Published private(set) var currentTabIndex: Int = 0
    @Published private(set) var currentTabCount: Int = 0
    @Published private(set) var autoScrollSpeed: Int = 0
    @Published private(set) var currentFlipMode: String = "auto"
    @Published private(set) var currentScrollRatio: Double = 0.85
    @Published private(set) var isPullingPage: Bool = false
    @Published private(set) var lastImportedPageTitle: String?
    @Published private(set) var lastActionError: String?

    var connectionAddressDisplay: String {
        guard port > 0 else { return "" }
        let host = localHostAddress.isEmpty ? "127.0.0.1" : localHostAddress
        return "\(host):\(port)"
    }

    /// Optional hook for importing a page sent from the desktop browser extension.
    /// Always invoked on the main queue.
    var onReceivePageFromBrowser: ((_ url: URL, _ title: String, _ html: String?, _ ack: @escaping (Bool, String?, String?) -> Void) -> Void)?

    private let queue = DispatchQueue(label: "com.pagepilot.browser-remote.server", qos: .userInteractive)
    private var listener: NWListener?
    private var listenerGeneration: UInt64 = 0
    private var allClients: [UUID: ClientConnection] = [:]
    private var activeClient: ClientConnection?
    private var pendingReplies: [String: (BrowserRemoteSnapshot) -> Void] = [:]
    private var failedPINCount: Int = 0
    private var pinLockoutUntil: Date = .distantPast
    private var isImportingPageOnServer: Bool = false
    private let preferredPort: UInt16
    private let fixedPIN: String?
    private var activePIN: String
    private var cachedClientName: String = ""
    private var cachedPageTitle: String = ""
    private var cachedPageURL: String = ""
    private var cachedProgress: Double = 0
    private var hostDeviceName: String = "iPhone"

    private final class ClientConnection {
        let id = UUID()
        let connection: NWConnection
        var isAuthenticated = false

        init(connection: NWConnection) {
            self.connection = connection
        }
    }

    init(preferredPort: UInt16 = BrowserRemoteProtocol.defaultPort, fixedPIN: String? = nil) {
        self.preferredPort = preferredPort
        self.fixedPIN = fixedPIN
        let initialPIN = fixedPIN ?? BrowserRemoteProtocol.generatePIN()
        self.activePIN = initialPIN
        self.pairingPIN = initialPIN
        if Thread.isMainThread {
            self.hostDeviceName = UIDevice.current.name
        } else {
            DispatchQueue.main.async { [weak self] in
                let name = UIDevice.current.name
                self?.queue.async {
                    self?.hostDeviceName = name
                }
            }
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.listener != nil {
                self.refreshLocalHostAddress()
                return
            }
            if self.fixedPIN == nil {
                let pin = BrowserRemoteProtocol.generatePIN()
                self.activePIN = pin
                DispatchQueue.main.async { self.pairingPIN = pin }
            }
            self.refreshLocalHostAddress()
            self.listenerGeneration &+= 1
            self.startListener(port: self.preferredPort, allowFallback: true, generation: self.listenerGeneration)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listenerGeneration &+= 1
            self.listener?.stateUpdateHandler = nil
            self.listener?.newConnectionHandler = nil
            self.listener?.cancel()
            self.listener = nil
            for client in self.allClients.values {
                client.connection.stateUpdateHandler = nil
                client.connection.cancel()
            }
            self.allClients.removeAll()
            self.activeClient = nil
            self.cachedClientName = ""
            self.cachedPageTitle = ""
            self.cachedPageURL = ""
            self.cachedProgress = 0
            self.failAllPending(code: "DISCONNECTED")
            DispatchQueue.main.async {
                self.isListening = false
                self.isConnected = false
                self.port = 0
                self.connectedClientName = ""
                self.currentPageTitle = ""
                self.currentPageURL = ""
                self.currentProgress = 0
                self.currentZoom = 1.0
                self.currentTabIndex = 0
                self.currentTabCount = 0
                self.autoScrollSpeed = 0
                self.isPullingPage = false
            }
        }
    }

    /// Disconnects the current browser session without changing the pairing PIN.
    func disconnectCurrentClient() {
        queue.async { [weak self] in
            self?.dropActiveClient(notify: true)
        }
    }

    /// Rotates the 4-digit pairing PIN and drops any connected browser.
    func regeneratePIN() {
        let newPIN = fixedPIN ?? BrowserRemoteProtocol.generatePIN()
        queue.async { [weak self] in
            guard let self else { return }
            self.activePIN = newPIN
            self.failedPINCount = 0
            self.pinLockoutUntil = .distantPast
            self.dropActiveClient(notify: true)
            DispatchQueue.main.async {
                self.pairingPIN = newPIN
            }
        }
    }

    func clearLastImportedPageTitle() {
        DispatchQueue.main.async {
            self.lastImportedPageTitle = nil
            self.lastActionError = nil
        }
    }

    /// Sends a next/prev page command to the connected desktop browser extension.
    func sendTurnCommand(
        _ direction: PageCommand,
        source: String = "iphone",
        timeout: TimeInterval = 4.0,
        completion: @escaping (BrowserRemoteSnapshot) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let client = self.activeClient, client.isAuthenticated else {
                DispatchQueue.main.async {
                    completion(BrowserRemoteSnapshot(
                        ok: false,
                        didTurnPage: false,
                        pageTitle: "",
                        pageURL: "",
                        progress: 0,
                        clientName: "",
                        errorCode: "BROWSER_NOT_CONNECTED"
                    ))
                }
                return
            }

            let commandID = UUID().uuidString
            guard let payload = BrowserRemoteProtocol.turnCommandPayload(
                id: commandID,
                direction: direction,
                source: source
            ) else {
                return
            }

            self.pendingReplies[commandID] = completion
            self.sendWebSocketText(payload, on: client.connection)

            self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let cb = self.pendingReplies.removeValue(forKey: commandID) else { return }
                let snapshot = BrowserRemoteSnapshot(
                    ok: false,
                    didTurnPage: false,
                    pageTitle: self.cachedPageTitle,
                    pageURL: self.cachedPageURL,
                    progress: self.cachedProgress,
                    clientName: self.cachedClientName,
                    errorCode: WatchPageTurnErrorCode.relayTimeout
                )
                DispatchQueue.main.async {
                    cb(snapshot)
                }
            }
        }
    }

    /// Streams fine pixel scroll deltas from the iPhone touchpad directly to the active browser scroll container.
    func sendScrollDelta(_ deltaY: Double, smooth: Bool = false, source: String = "iphone") {
        guard deltaY.isFinite, abs(deltaY) >= 1 else { return }
        queue.async { [weak self] in
            guard let self, let client = self.activeClient, client.isAuthenticated else { return }
            guard let payload = BrowserRemoteProtocol.scrollDeltaPayload(
                deltaY: deltaY,
                smooth: smooth,
                source: source
            ) else {
                return
            }
            self.sendWebSocketText(payload, on: client.connection)
        }
    }

    /// Sends a browser utility action (tab switch, history back, zoom, auto-scroll, mode sync, pull page).
    func sendAction(
        _ action: BrowserRemoteAction,
        params: [String: Any] = [:],
        source: String = "iphone",
        timeout: TimeInterval = 4.0,
        completion: ((BrowserRemoteSnapshot) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let client = self.activeClient, client.isAuthenticated else {
                if let completion {
                    DispatchQueue.main.async {
                        completion(BrowserRemoteSnapshot(
                            ok: false,
                            didTurnPage: false,
                            pageTitle: "",
                            pageURL: "",
                            progress: 0,
                            clientName: "",
                            errorCode: "BROWSER_NOT_CONNECTED"
                        ))
                    }
                }
                return
            }

            let commandID = UUID().uuidString
            guard let payload = BrowserRemoteProtocol.actionCommandPayload(
                id: commandID,
                action: action,
                params: params,
                source: source
            ) else {
                return
            }

            if let completion {
                self.pendingReplies[commandID] = completion
                self.queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, let cb = self.pendingReplies.removeValue(forKey: commandID) else { return }
                    let snapshot = BrowserRemoteSnapshot(
                        ok: false,
                        didTurnPage: false,
                        pageTitle: self.cachedPageTitle,
                        pageURL: self.cachedPageURL,
                        progress: self.cachedProgress,
                        clientName: self.cachedClientName,
                        errorCode: WatchPageTurnErrorCode.relayTimeout
                    )
                    DispatchQueue.main.async { cb(snapshot) }
                }
            }
            self.sendWebSocketText(payload, on: client.connection)
        }
    }

    /// Pulls the active desktop browser webpage directly into the PagePilot bookshelf from iPhone.
    func requestCurrentPageFromBrowser() {
        DispatchQueue.main.async {
            guard !self.isPullingPage else { return }
            self.isPullingPage = true
            self.lastActionError = nil
        }
        sendAction(.requestSendPage, timeout: 15.0) { [weak self] snapshot in
            guard let self else { return }
            if !snapshot.ok {
                DispatchQueue.main.async {
                    self.isPullingPage = false
                    self.lastActionError = snapshot.errorCode ?? "SEND_FAILED"
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25.0) { [weak self] in
            if self?.isPullingPage == true {
                self?.isPullingPage = false
            }
        }
    }

    // MARK: - Listener Lifecycle

    private func startListener(port requestedPort: UInt16, allowFallback: Bool, generation: UInt64) {
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        wsOptions.maximumMessageSize = 4 * 1024 * 1024
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        let newListener: NWListener
        do {
            if requestedPort > 0, let nwPort = NWEndpoint.Port(rawValue: requestedPort) {
                newListener = try NWListener(using: parameters, on: nwPort)
            } else {
                newListener = try NWListener(using: parameters)
            }
        } catch {
            if allowFallback {
                startListener(port: 0, allowFallback: false, generation: generation)
            }
            return
        }

        newListener.stateUpdateHandler = { [weak self] state in
            guard let self, self.listenerGeneration == generation else { return }
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue ?? requestedPort
                self.refreshLocalHostAddress()
                DispatchQueue.main.async {
                    self.port = boundPort
                    self.isListening = true
                }
            case .failed:
                newListener.stateUpdateHandler = nil
                newListener.newConnectionHandler = nil
                newListener.cancel()
                if self.listener === newListener {
                    self.listener = nil
                }
                if allowFallback && requestedPort != 0 {
                    self.startListener(port: 0, allowFallback: false, generation: generation)
                } else {
                    DispatchQueue.main.async {
                        self.isListening = false
                        self.port = 0
                    }
                }
            case .cancelled:
                DispatchQueue.main.async {
                    self.isListening = false
                }
            default:
                break
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            guard let self, self.listenerGeneration == generation else {
                connection.cancel()
                return
            }
            self.accept(connection)
        }

        self.listener = newListener
        newListener.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        let client = ClientConnection(connection: connection)
        allClients[client.id] = client

        // Drop unauthenticated sockets that fail to complete handshake within 6s.
        queue.asyncAfter(deadline: .now() + BrowserRemoteProtocol.handshakeTimeoutSeconds) { [weak self, weak client] in
            guard let self, let client, !client.isAuthenticated else { return }
            self.removeClient(client)
        }

        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .ready:
                self.receiveNextMessage(from: client)
            case .failed, .cancelled:
                self.removeClient(client)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func removeClient(_ client: ClientConnection) {
        allClients.removeValue(forKey: client.id)
        client.connection.stateUpdateHandler = nil
        client.connection.cancel()
        if activeClient?.id == client.id {
            dropActiveClient(notify: true)
        }
    }

    private func receiveNextMessage(from client: ClientConnection) {
        client.connection.receiveMessage { [weak self, weak client] content, context, isComplete, error in
            guard let self, let client else { return }
            if error != nil {
                self.removeClient(client)
                return
            }

            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                if metadata.opcode == .close {
                    self.removeClient(client)
                    return
                }
                if metadata.opcode == .text, isComplete, let content, !content.isEmpty {
                    self.handleIncoming(content, from: client)
                }
            } else if isComplete, let content, !content.isEmpty {
                self.handleIncoming(content, from: client)
            }

            if client.connection.state == .ready {
                self.receiveNextMessage(from: client)
            }
        }
    }

    private func handleIncoming(_ data: Data, from client: ClientConnection) {
        guard let message = BrowserRemoteProtocol.parseIncoming(data) else { return }

        switch message {
        case let .hello(pin, clientName, pageTitle, pageURL, progress, meta):
            let now = Date()
            if now < pinLockoutUntil {
                if let err = BrowserRemoteProtocol.errorPayload(code: "RATE_LIMITED", message: "Too many failed pairing attempts. Try again shortly.") {
                    sendWebSocketText(err, on: client.connection)
                }
                queue.asyncAfter(deadline: .now() + 0.15) { [weak self, weak client] in
                    if let client { self?.removeClient(client) }
                }
                return
            }

            guard pin == activePIN else {
                failedPINCount += 1
                if failedPINCount >= BrowserRemoteProtocol.maxFailedPINAttempts {
                    pinLockoutUntil = now.addingTimeInterval(BrowserRemoteProtocol.pinLockoutSeconds)
                    failedPINCount = 0
                }
                if let err = BrowserRemoteProtocol.errorPayload(code: "INVALID_PIN", message: "Incorrect pairing code") {
                    sendWebSocketText(err, on: client.connection)
                }
                queue.asyncAfter(deadline: .now() + 0.15) { [weak self, weak client] in
                    if let client { self?.removeClient(client) }
                }
                return
            }

            failedPINCount = 0
            pinLockoutUntil = .distantPast

            if let existing = activeClient, existing.id != client.id {
                allClients.removeValue(forKey: existing.id)
                existing.connection.stateUpdateHandler = nil
                existing.connection.cancel()
            }
            client.isAuthenticated = true
            activeClient = client
            cachedClientName = clientName
            cachedPageTitle = pageTitle
            cachedPageURL = pageURL
            cachedProgress = progress

            if let welcome = BrowserRemoteProtocol.welcomePayload(deviceName: hostDeviceName) {
                sendWebSocketText(welcome, on: client.connection)
            }

            DispatchQueue.main.async {
                self.isConnected = true
                self.connectedClientName = clientName
                self.currentPageTitle = pageTitle
                self.currentPageURL = pageURL
                self.currentProgress = progress
                self.applyMetadataOnMain(meta)
            }

        case let .status(replyTo, ok, didTurnPage, pageTitle, pageURL, progress, _, meta):
            guard client.isAuthenticated, activeClient?.id == client.id else { return }
            cachedPageTitle = pageTitle
            cachedPageURL = pageURL
            cachedProgress = progress
            let clientName = cachedClientName
            DispatchQueue.main.async {
                self.currentPageTitle = pageTitle
                self.currentPageURL = pageURL
                self.currentProgress = progress
                self.applyMetadataOnMain(meta)
            }
            if let replyTo, let cb = pendingReplies.removeValue(forKey: replyTo) {
                let snapshot = BrowserRemoteSnapshot(
                    ok: ok,
                    didTurnPage: didTurnPage,
                    pageTitle: pageTitle,
                    pageURL: pageURL,
                    progress: progress,
                    clientName: clientName,
                    errorCode: ok ? nil : "BROWSER_ACTION_FAILED"
                )
                DispatchQueue.main.async { cb(snapshot) }
            }

        case let .sendPage(requestId, urlString, title, html):
            guard client.isAuthenticated, activeClient?.id == client.id else { return }
            guard let url = WebArticleToEPUBConverter.normalizeWebURL(urlString) else {
                if let ack = BrowserRemoteProtocol.sendPageAckPayload(requestId: requestId, ok: false, title: nil, message: "Invalid URL") {
                    sendWebSocketText(ack, on: client.connection)
                }
                return
            }

            if isImportingPageOnServer {
                if let ack = BrowserRemoteProtocol.sendPageAckPayload(requestId: requestId, ok: false, title: nil, message: "IMPORT_IN_PROGRESS") {
                    sendWebSocketText(ack, on: client.connection)
                }
                return
            }
            isImportingPageOnServer = true

            let ackClosure: (Bool, String?, String?) -> Void = { [weak self, weak client] ok, importedTitle, message in
                guard let self else { return }
                self.queue.async {
                    self.isImportingPageOnServer = false
                    if let client, client.connection.state == .ready,
                       let ack = BrowserRemoteProtocol.sendPageAckPayload(requestId: requestId, ok: ok, title: importedTitle, message: message) {
                        self.sendWebSocketText(ack, on: client.connection)
                    }
                }
                DispatchQueue.main.async {
                    self.isPullingPage = false
                    if ok, let importedTitle {
                        self.lastImportedPageTitle = importedTitle
                        self.lastActionError = nil
                    } else if !ok, let message, !message.isEmpty {
                        self.lastActionError = message
                    }
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let handler = self.onReceivePageFromBrowser {
                    handler(url, title, html, ackClosure)
                } else {
                    NotificationCenter.default.post(
                        name: .browserRemotePageReceived,
                        object: nil,
                        userInfo: [
                            "url": url,
                            "title": title,
                            "html": html as Any,
                            "ack": ackClosure,
                        ]
                    )
                }
            }

        case .ping:
            guard client.isAuthenticated else { return }
            if let pong = BrowserRemoteProtocol.pongPayload() {
                sendWebSocketText(pong, on: client.connection)
            }
        }
    }

    private func sendWebSocketText(_ data: Data, on connection: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "browser-remote-text", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    private func dropActiveClient(notify: Bool) {
        if let existing = activeClient {
            allClients.removeValue(forKey: existing.id)
            existing.connection.stateUpdateHandler = nil
            existing.connection.cancel()
        }
        activeClient = nil
        cachedClientName = ""
        cachedPageTitle = ""
        cachedPageURL = ""
        cachedProgress = 0
        failAllPending(code: "BROWSER_DISCONNECTED")
        guard notify else { return }
        DispatchQueue.main.async {
            self.isConnected = false
            self.connectedClientName = ""
            self.currentPageTitle = ""
            self.currentPageURL = ""
            self.currentProgress = 0
            self.currentZoom = 1.0
            self.currentTabIndex = 0
            self.currentTabCount = 0
            self.autoScrollSpeed = 0
            self.isPullingPage = false
        }
    }

    private func applyMetadataOnMain(_ meta: BrowserRemoteTabMetadata) {
        self.currentFlipMode = meta.mode
        self.currentScrollRatio = meta.scrollRatio
        self.currentZoom = meta.zoom
        self.currentTabIndex = meta.tabIndex
        self.currentTabCount = meta.tabCount
        self.autoScrollSpeed = meta.autoScrollSpeed
    }

    private func failAllPending(code: String) {
        let callbacks = pendingReplies.values
        pendingReplies.removeAll()
        for cb in callbacks {
            DispatchQueue.main.async {
                cb(BrowserRemoteSnapshot(
                    ok: false,
                    didTurnPage: false,
                    pageTitle: "",
                    pageURL: "",
                    progress: 0,
                    clientName: "",
                    errorCode: code
                ))
            }
        }
    }

    private func refreshLocalHostAddress() {
        let addresses = LocalNetworkInfo.ipv4Addresses()
        let preferred = addresses.first(where: Self.isPrivateLANIPv4)
            ?? addresses.first(where: { !$0.hasPrefix("169.254.") })
            ?? addresses.first
            ?? "127.0.0.1"
        DispatchQueue.main.async {
            self.localHostAddress = preferred
        }
    }

    private static func isPrivateLANIPv4(_ ip: String) -> Bool {
        if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") {
            return true
        }
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, parts[0] == 172, (16...31).contains(parts[1]) {
            return true
        }
        return false
    }
}
