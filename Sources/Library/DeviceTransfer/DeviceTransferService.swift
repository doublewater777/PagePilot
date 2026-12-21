//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumGCDWebServer
import ReadiumShared
import UIKit

struct TransferPeer: Identifiable, Equatable {
    let id: String          // Bonjour service name
    let name: String        // Human-readable device name
    let endpoint: URL
}

/// Manages LAN book transfer between PagePilot instances via Bonjour discovery and HTTP upload.
final class DeviceTransferService: NSObject, ObservableObject {
    static let shared = DeviceTransferService()

    @Published private(set) var discoveredPeers: [TransferPeer] = []
    @Published private(set) var isReceiving: Bool = false
    @Published private(set) var receivedCount: Int = 0

    var onFileReceived: ((URL) -> Void)?

    private let serviceType = "_pagepilot-transfer._tcp."
    private let serviceDomain = "local."
    private let port: UInt = 61483

    private var server: ReadiumGCDWebServer?
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []

    private override init() {}

    // MARK: - Receiver

    func startReceiving() {
        guard server == nil else { return }

        let webServer = ReadiumGCDWebServer()
        webServer.addHandler(forMethod: "GET", path: "/ping", request: ReadiumGCDWebServerRequest.self) { [weak self] _ in
            self?.jsonResponse(["ok": true])
        }
        webServer.addHandler(forMethod: "POST", path: "/pair", request: ReadiumGCDWebServerDataRequest.self) { [weak self] request in
            self?.handlePairing(request: request)
        }
        webServer.addHandler(forMethod: "POST", path: "/receive", request: ReadiumGCDWebServerDataRequest.self) { [weak self] request in
            self?.handleIncomingFile(request: request)
        }

        let deviceName = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let bonjourType = serviceType.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        for candidatePort in [port, 0] {
            do {
                try webServer.start(options: [
                    ReadiumGCDWebServerOption_Port: candidatePort,
                    ReadiumGCDWebServerOption_BonjourName: "PagePilot-\(deviceName)",
                    ReadiumGCDWebServerOption_BonjourType: bonjourType,
                    ReadiumGCDWebServerOption_AutomaticallySuspendInBackground: false,
                ])
                self.server = webServer
                DispatchQueue.main.async { self.isReceiving = true }
                print("DeviceTransfer: receiver started on port \(webServer.port)")
                return
            } catch {
                if candidatePort == 0 { print("DeviceTransfer: failed to start receiver: \(error)") }
            }
        }
    }

    func stopReceiving() {
        server?.stop()
        server = nil
        DispatchQueue.main.async {
            self.isReceiving = false
            self.receivedCount = 0
        }
    }

    // MARK: - Sender / Discovery

    func startDiscovery() {
        guard browser == nil else { return }
        let b = NetServiceBrowser()
        b.delegate = self
        b.searchForServices(ofType: serviceType, inDomain: serviceDomain)
        browser = b
        print("DeviceTransfer: browsing for peers")
    }

    func stopDiscovery() {
        browser?.stop()
        browser = nil
        services.removeAll()
        DispatchQueue.main.async { self.discoveredPeers.removeAll() }
    }

    func sendBook(at fileURL: URL, to peer: TransferPeer, progress: @escaping (Double) -> Void) async throws {
        do {
            try await LANPairingManager.shared.ensurePaired(with: peer.endpoint, discoveryID: peer.id)
        } catch {
            throw DeviceTransferError.sendFailed
        }

        let filename = fileURL.lastPathComponent
        var request = URLRequest(url: peer.endpoint.appendingPathComponent("receive"))
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? filename, forHTTPHeaderField: "X-Filename")
        request.timeoutInterval = 60

        let (_, response) = try await URLSession.shared.upload(for: request, fromFile: fileURL)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw DeviceTransferError.sendFailed
        }
        progress(1.0)
    }

    // MARK: - Incoming Handlers

    private func handlePairing(request: ReadiumGCDWebServerRequest?) -> ReadiumGCDWebServerResponse? {
        guard let dataRequest = request as? ReadiumGCDWebServerDataRequest else {
            return jsonResponse(["ok": false, "error": "Invalid pairing request"], status: 400)
        }
        do {
            let responseData = try LANPairingManager.shared.acceptOffer(dataRequest.data)
            return ReadiumGCDWebServerDataResponse(data: responseData, contentType: "application/json")
        } catch LANPairingError.alreadyPaired {
            NSLog("[Security][LAN] pairing rejected because peer is already paired")
            return jsonResponse(["ok": false, "error": "Peer is already paired"], status: 409)
        } catch {
            NSLog("[Security][LAN] invalid pairing request rejected")
            return jsonResponse(["ok": false, "error": "Invalid pairing request"], status: 400)
        }
    }

    private func handleIncomingFile(request: ReadiumGCDWebServerRequest?) -> ReadiumGCDWebServerResponse? {
        guard let dataRequest = request as? ReadiumGCDWebServerDataRequest, !dataRequest.data.isEmpty else {
            return jsonResponse(["ok": false, "error": "No data"], status: 400)
        }
        let rawFilename = request?.headers["X-Filename"] as? String ?? "book"
        let filename = rawFilename.removingPercentEncoding ?? rawFilename
        let destURL = Paths.documents.appendingUniquePathComponent(filename.sanitizedPathComponent).url

        do {
            try dataRequest.data.write(to: destURL, options: .atomic)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.receivedCount += 1
                self.onFileReceived?(destURL)
            }
            print("DeviceTransfer: received \(filename) → \(destURL.lastPathComponent)")
            return jsonResponse(["ok": true])
        } catch {
            print("DeviceTransfer: failed to save \(filename): \(error)")
            return jsonResponse(["ok": false, "error": error.localizedDescription], status: 500)
        }
    }

    private func jsonResponse(_ payload: [String: Any], status: Int = 200) -> ReadiumGCDWebServerDataResponse {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(#"{"ok":false}"#.utf8)
        let response = ReadiumGCDWebServerDataResponse(data: data, contentType: "application/json")
        response.statusCode = status
        return response
    }
}

// MARK: - NetServiceBrowserDelegate & NetServiceDelegate

extension DeviceTransferService: NetServiceBrowserDelegate {
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard service.name.hasPrefix("PagePilot-") else { return }
        print("DeviceTransfer: found \(service.name)")
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 === service }
        DispatchQueue.main.async { self.discoveredPeers.removeAll { $0.id == service.name } }
    }
}

extension DeviceTransferService: NetServiceDelegate {
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let endpoint = endpointURL(for: sender) else { return }
        let deviceName = sender.name.replacingOccurrences(of: "PagePilot-", with: "").replacingOccurrences(of: "-", with: " ")
        let peer = TransferPeer(id: sender.name, name: deviceName, endpoint: endpoint)
        print("DeviceTransfer: resolved \(sender.name) → \(endpoint)")
        DispatchQueue.main.async {
            if !self.discoveredPeers.contains(where: { $0.id == peer.id }) { self.discoveredPeers.append(peer) }
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        print("DeviceTransfer: failed to resolve \(sender.name): \(errorDict)")
    }

    private func endpointURL(for service: NetService) -> URL? {
        if let addresses = service.addresses {
            for address in addresses {
                if let url = ipv4URL(from: address, port: service.port) { return url }
            }
        }
        guard service.port > 0 else { return nil }
        let raw = service.hostName ?? "\(service.name).local"
        let host = raw.hasSuffix(".") ? String(raw.dropLast()) : raw
        return URL(string: "http://\(host):\(service.port)")
    }

    private func ipv4URL(from address: Data, port: Int) -> URL? {
        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = address.withUnsafeBytes { rawBuf -> Int32 in
            guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: sockaddr.self),
                  ptr.pointee.sa_family == sa_family_t(AF_INET) else { return EAI_FAIL }
            return getnameinfo(ptr, socklen_t(address.count), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST)
        }
        return result == 0 ? URL(string: "http://\(String(cString: hostBuffer)):\(port)") : nil
    }
}

enum DeviceTransferError: LocalizedError {
    case sendFailed, peerNotFound

    var errorDescription: String? {
        switch self {
        case .sendFailed: return "transfer_error_send_failed".localized
        case .peerNotFound: return "transfer_error_peer_not_found".localized
        }
    }
}
