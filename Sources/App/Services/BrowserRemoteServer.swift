//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import Network
import UIKit

/// Wire protocol messages exchanged between iPhone PagePilot and the desktop browser extension.
enum BrowserRemoteProtocol {
    static let defaultPort: UInt16 = 8765

    enum IncomingMessage: Equatable {
        case hello(pin: String, clientName: String, pageTitle: String, pageURL: String, progress: Double)
        case status(replyTo: String?, ok: Bool, pageTitle: String, pageURL: String, progress: Double, mode: String)
        case sendPage(url: String, title: String, html: String?)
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
            return .hello(pin: pin, clientName: clientName, pageTitle: pageTitle, pageURL: pageURL, progress: progress)

        case "status":
            let replyTo = obj["replyTo"] as? String
            let ok = obj["ok"] as? Bool ?? true
            let pageTitle = (obj["pageTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let pageURL = (obj["pageUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let progress = clampProgress(obj["progress"] as? Double ?? 0)
            let mode = obj["mode"] as? String ?? "auto"
            return .status(replyTo: replyTo, ok: ok, pageTitle: pageTitle, pageURL: pageURL, progress: progress, mode: mode)

        case "send_page":
            let url = (obj["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let html = obj["html"] as? String
            guard !url.isEmpty else { return nil }
            return .sendPage(url: url, title: title, html: html)

        case "ping":
            return .ping

        default:
            return nil
        }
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

    static func sendPageAckPayload(ok: Bool, title: String?, message: String?) -> Data? {
        var obj: [String: Any] = [
            "type": "send_page_ack",
            "ok": ok,
        ]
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
/// so users can flip web pages hands-free from Phone Control or Apple Watch.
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
    @Published private(set) var lastImportedPageTitle: String?

    var connectionAddressDisplay: String {
        guard port > 0 else { return "" }
        let host = localHostAddress.isEmpty ? "127.0.0.1" : localHostAddress
        return "\(host):\(port)"
    }

    /// Optional hook for importing a page sent from the desktop browser extension.
    /// Defaults to posting `.browserRemotePageReceived` for AppModule to consume.
    var onReceivePageFromBrowser: ((_ url: URL, _ title: String, _ html: String?, _ ack: @escaping (Bool, String?, String?) -> Void) -> Void)?

    private let queue = DispatchQueue(label: "com.pagepilot.browser-remote.server", qos: .userInteractive)
    private var listener: NWListener?
    private var activeClient: ClientConnection?
    private var pendingReplies: [String: (BrowserRemoteSnapshot) -> Void] = [:]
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
            self.startListener(port: self.preferredPort, allowFallback: true)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.dropActiveClient(notify: false)
            self.failAllPending(code: "DISCONNECTED")
            DispatchQueue.main.async {
                self.isListening = false
                self.isConnected = false
                self.port = 0
                self.connectedClientName = ""
                self.currentPageTitle = ""
                self.currentPageURL = ""
                self.currentProgress = 0
            }
        }
    }

    func regeneratePIN() {
        let newPIN = fixedPIN ?? BrowserRemoteProtocol.generatePIN()
        queue.async { [weak self] in
            guard let self else { return }
            self.activePIN = newPIN
            self.dropActiveClient(notify: true)
            DispatchQueue.main.async {
                self.pairingPIN = newPIN
            }
        }
    }

    func clearLastImportedPageTitle() {
        DispatchQueue.main.async {
            self.lastImportedPageTitle = nil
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
                    ok: true,
                    pageTitle: self.cachedPageTitle,
                    pageURL: self.cachedPageURL,
                    progress: self.cachedProgress,
                    clientName: self.cachedClientName,
                    errorCode: nil
                )
                DispatchQueue.main.async {
                    cb(snapshot)
                }
            }
        }
    }

    // MARK: - Listener Lifecycle

    private func startListener(port requestedPort: UInt16, allowFallback: Bool) {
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
                startListener(port: 0, allowFallback: false)
            }
            return
        }

        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let boundPort = newListener.port?.rawValue ?? requestedPort
                self.refreshLocalHostAddress()
                DispatchQueue.main.async {
                    self.port = boundPort
                    self.isListening = true
                }
            case .failed:
                newListener.cancel()
                if self.listener === newListener {
                    self.listener = nil
                }
                if allowFallback && requestedPort != 0 {
                    self.startListener(port: 0, allowFallback: false)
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
            self?.accept(connection)
        }

        self.listener = newListener
        newListener.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        let client = ClientConnection(connection: connection)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receiveNextMessage(from: client)
            case .failed, .cancelled:
                if self.activeClient?.id == client.id {
                    self.dropActiveClient(notify: true)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receiveNextMessage(from client: ClientConnection) {
        client.connection.receiveMessage { [weak self] content, context, isComplete, error in
            guard let self else { return }
            if let error {
                _ = error
                if self.activeClient?.id == client.id {
                    self.dropActiveClient(notify: true)
                } else {
                    client.connection.cancel()
                }
                return
            }

            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                if metadata.opcode == .close {
                    if self.activeClient?.id == client.id {
                        self.dropActiveClient(notify: true)
                    } else {
                        client.connection.cancel()
                    }
                    return
                }
            }

            if let content, !content.isEmpty {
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
        case let .hello(pin, clientName, pageTitle, pageURL, progress):
            guard pin == activePIN else {
                if let err = BrowserRemoteProtocol.errorPayload(code: "INVALID_PIN", message: "Incorrect pairing code") {
                    sendWebSocketText(err, on: client.connection)
                }
                queue.asyncAfter(deadline: .now() + 0.15) {
                    client.connection.cancel()
                }
                return
            }

            if let existing = activeClient, existing.id != client.id {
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
            }

        case let .status(replyTo, ok, pageTitle, pageURL, progress, _):
            guard client.isAuthenticated, activeClient?.id == client.id else { return }
            cachedPageTitle = pageTitle
            cachedPageURL = pageURL
            cachedProgress = progress
            let clientName = cachedClientName
            DispatchQueue.main.async {
                self.currentPageTitle = pageTitle
                self.currentPageURL = pageURL
                self.currentProgress = progress
            }
            if let replyTo, let cb = pendingReplies.removeValue(forKey: replyTo) {
                let snapshot = BrowserRemoteSnapshot(
                    ok: ok,
                    pageTitle: pageTitle,
                    pageURL: pageURL,
                    progress: progress,
                    clientName: clientName,
                    errorCode: ok ? nil : "BROWSER_ACTION_FAILED"
                )
                DispatchQueue.main.async { cb(snapshot) }
            }

        case let .sendPage(urlString, title, html):
            guard client.isAuthenticated, activeClient?.id == client.id else { return }
            guard let url = WebArticleToEPUBConverter.normalizeWebURL(urlString) else {
                if let ack = BrowserRemoteProtocol.sendPageAckPayload(ok: false, title: nil, message: "Invalid URL") {
                    sendWebSocketText(ack, on: client.connection)
                }
                return
            }

            let ackClosure: (Bool, String?, String?) -> Void = { [weak self, weak client] ok, importedTitle, message in
                guard let self, let client else { return }
                self.queue.async {
                    if let ack = BrowserRemoteProtocol.sendPageAckPayload(ok: ok, title: importedTitle, message: message) {
                        self.sendWebSocketText(ack, on: client.connection)
                    }
                }
                if ok, let importedTitle {
                    DispatchQueue.main.async {
                        self.lastImportedPageTitle = importedTitle
                    }
                }
            }

            if let handler = onReceivePageFromBrowser {
                DispatchQueue.main.async {
                    handler(url, title, html, ackClosure)
                }
            } else {
                DispatchQueue.main.async {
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
        activeClient?.connection.cancel()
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
        }
    }

    private func failAllPending(code: String) {
        let callbacks = pendingReplies.values
        pendingReplies.removeAll()
        for cb in callbacks {
            DispatchQueue.main.async {
                cb(BrowserRemoteSnapshot(
                    ok: false,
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
