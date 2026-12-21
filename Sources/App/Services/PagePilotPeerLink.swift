import Foundation
import Network

/// iPhone <-> iPad / Mac low-latency page-turn link over Wi-Fi or AWDL peer-to-peer Wi-Fi.
enum PagePilotPeerLinkConfiguration {
    static let serviceType = "_pagepilot-peer._tcp"

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableFastOpen = true
        tcp.connectionTimeout = 3
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 2
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        parameters.serviceClass = .interactiveVideo
        return parameters
    }
}

struct PagePilotPeerAdvertisement: Equatable {
    var name: String
    var bookTitle: String
    var platform = "ipad"

    var txtRecord: NWTXTRecord {
        NWTXTRecord(["name": String(name.prefix(40)), "book": String(bookTitle.prefix(40)), "platform": platform])
    }
}

struct PagePilotPeerHostState: Equatable {
    var isListening = false
    var connectedPeerCount = 0
    var lastRequestAt: Date?
}

private func scheduleWork(on queue: DispatchQueue, after delay: TimeInterval, _ body: @escaping () -> Void) -> DispatchWorkItem {
    let item = DispatchWorkItem(block: body)
    queue.asyncAfter(deadline: .now() + delay, execute: item)
    return item
}

private func cancelWork(_ item: inout DispatchWorkItem?) {
    item?.cancel()
    item = nil
}

// MARK: - iPad / Mac host

final class PagePilotPeerHost {
    static let shared = PagePilotPeerHost()

    typealias RequestHandler = (PagePilotPeerRequest, @escaping ([String: Any]) -> Void) -> Void

    var onStateChange: ((PagePilotPeerHostState) -> Void)?
    var onPeerReady: (() -> Void)?

    private final class Peer {
        let connection: NWConnection
        var decoder = PagePilotPeerFrameDecoder()
        var isReady = false
        var waitingTimeout: DispatchWorkItem?
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private let serviceType: String
    private let localIdentifier: () -> String
    private let queue: DispatchQueue
    private let restartDelay: TimeInterval
    private let waitingGraceInterval: TimeInterval = 2.5

    private var isWanted = false
    private var listener: NWListener?
    private var isListening = false
    private var restartWorkItem: DispatchWorkItem?
    private var advertisement = PagePilotPeerAdvertisement(name: "iPad", bookTitle: "")
    private var hasProAccess: () -> Bool = { false }
    private var findPro: ((@escaping () -> Void) -> Void)?
    private var lastProSearch = Date.distantPast
    private var handler: RequestHandler?
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var lastRequestAt: Date?
    private var acceptedConnectionCount = 0

    var totalAcceptedConnections: Int { queue.sync { acceptedConnectionCount } }

    init(
        serviceType: String = PagePilotPeerLinkConfiguration.serviceType,
        localIdentifier: @escaping () -> String = { PagePilotRelayIdentity.localIdentifier() },
        queue: DispatchQueue = DispatchQueue(label: "PagePilot.PeerHost", qos: .userInteractive),
        restartDelay: TimeInterval = 0.25
    ) {
        self.serviceType = serviceType
        self.localIdentifier = localIdentifier
        self.queue = queue
        self.restartDelay = restartDelay
    }

    func start(
        advertisement: PagePilotPeerAdvertisement,
        hasProAccess: @escaping () -> Bool,
        findPro: ((@escaping () -> Void) -> Void)? = nil,
        handler: @escaping RequestHandler
    ) {
        queue.async {
            self.isWanted = true
            self.hasProAccess = hasProAccess
            self.findPro = findPro
            self.handler = handler
            self.applyAdvertisement(advertisement)
            self.startListenerIfNeeded()
        }
    }

    func update(advertisement: PagePilotPeerAdvertisement) {
        queue.async { self.applyAdvertisement(advertisement) }
    }

    func broadcastStatus(_ payload: [String: Any]) {
        queue.async {
            guard !self.peers.isEmpty,
                  let data = try? PagePilotPeerFrame.encode(PagePilotPeerPush.status(payload)) else { return }
            for peer in self.peers.values where peer.isReady {
                peer.connection.send(content: data, completion: .contentProcessed { _ in })
            }
        }
    }

    func stop() {
        queue.async {
            self.isWanted = false
            self.handler = nil
            cancelWork(&self.restartWorkItem)
            let listener = self.listener
            self.listener = nil
            self.isListening = false
            listener?.cancel()
            let peers = Array(self.peers.values)
            self.peers.removeAll()
            peers.forEach {
                $0.waitingTimeout?.cancel()
                $0.connection.cancel()
            }
            self.publishState()
        }
    }

    private func applyAdvertisement(_ advertisement: PagePilotPeerAdvertisement) {
        guard advertisement != self.advertisement else { return }
        self.advertisement = advertisement
        if var service = listener?.service {
            service.txtRecordObject = advertisement.txtRecord
            listener?.service = service
        }
    }

    private func startListenerIfNeeded() {
        guard isWanted, listener == nil else { return }
        do {
            let listener = try NWListener(using: PagePilotPeerLinkConfiguration.parameters())
            listener.service = NWListener.Service(
                name: PagePilotRelayIdentity.serviceName(for: localIdentifier()),
                type: serviceType,
                txtRecord: advertisement.txtRecord
            )
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.isListening = true
                    self.publishState()
                case .failed(let error):
                    print("PagePilotPeerHost: listener failed: \(error)")
                    self.listener = nil
                    self.isListening = false
                    listener.cancel()
                    self.publishState()
                    self.scheduleRestart()
                default:
                    break
                }
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            print("PagePilotPeerHost: failed to create listener: \(error)")
            scheduleRestart()
        }
    }

    private func scheduleRestart() {
        guard isWanted, restartWorkItem == nil else { return }
        restartWorkItem = scheduleWork(on: queue, after: restartDelay) { [weak self] in
            self?.restartWorkItem = nil
            self?.startListenerIfNeeded()
        }
    }

    private func accept(_ connection: NWConnection) {
        let peer = Peer(connection)
        peers[ObjectIdentifier(connection)] = peer
        acceptedConnectionCount += 1

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, let peer = self.peers[ObjectIdentifier(connection)] else { return }
            switch state {
            case .ready:
                cancelWork(&peer.waitingTimeout)
                peer.isReady = true
                self.publishState()
                DispatchQueue.main.async { [weak self] in self?.onPeerReady?() }
            case .waiting:
                guard peer.waitingTimeout == nil else { break }
                peer.waitingTimeout = scheduleWork(on: self.queue, after: self.waitingGraceInterval) { [weak self, weak connection] in
                    if let connection { self?.drop(connection) }
                }
            case .failed, .cancelled:
                self.drop(connection)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func drop(_ connection: NWConnection) {
        guard let peer = peers.removeValue(forKey: ObjectIdentifier(connection)) else { return }
        peer.waitingTimeout?.cancel()
        connection.cancel()
        publishState()
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection, let peer = self.peers[ObjectIdentifier(connection)] else { return }
            if let data, !data.isEmpty {
                do {
                    for frame in try peer.decoder.append(data) { self.handle(frame, on: connection) }
                } catch {
                    self.drop(connection)
                    return
                }
            }
            if isComplete || error != nil { self.drop(connection); return }
            self.receive(on: connection)
        }
    }

    private func handle(_ frame: [String: Any], on connection: NWConnection) {
        guard let request = PagePilotPeerRequest(frameObject: frame) else {
            if let id = frame["id"] as? String {
                send(PagePilotPeerResponse.failure(id: id, error: .invalidMessage), on: connection)
            }
            return
        }
        if let rejection = PagePilotPeerHostValidation.rejection(
            for: request, localIdentifier: localIdentifier(), hasProAccess: hasProAccess()
        ) {
            if rejection == .proRequired, let findPro, Date().timeIntervalSince(lastProSearch) > 5 {
                lastProSearch = Date()
                var isAnswered = false
                let answer = { [weak self, weak connection] in
                    guard !isAnswered, let self, let connection else { return }
                    isAnswered = true
                    self.handle(frame, on: connection)
                }
                findPro { [queue] in queue.async(execute: answer) }
                queue.asyncAfter(deadline: .now() + 3.5, execute: answer)
                return
            }
            send(PagePilotPeerResponse.failure(id: request.id, error: rejection), on: connection)
            if rejection == .proRequired, let action = request.action {
                let source: WatchPageTurnActivity.Source = request.source == .iPhone ? .iPhone : .watch
                DispatchQueue.main.async {
                    WatchPageTurnService.shared.recordActivity(
                        action, commandID: request.commandID, source: source, destination: .thisDevice,
                        payload: ["ok": false, "errorCode": WatchPageTurnErrorCode.proRequired]
                    )
                }
            }
            return
        }

        if request.kind == .ping {
            send(PagePilotPeerResponse.success(id: request.id, payload: ["ok": true, "pong": true]), on: connection)
            return
        }
        guard let handler else {
            send(PagePilotPeerResponse.failure(id: request.id, error: .unreachable), on: connection)
            return
        }

        lastRequestAt = Date()
        publishState()
        handler(request) { [weak self, weak connection] payload in
            self?.queue.async { [weak self, weak connection] in
                guard let self, let connection else { return }
                self.send(PagePilotPeerResponse.success(id: request.id, payload: payload), on: connection)
            }
        }
    }

    private func send(_ object: [String: Any], on connection: NWConnection) {
        guard let data = try? PagePilotPeerFrame.encode(object) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func publishState() {
        let state = PagePilotPeerHostState(
            isListening: isListening,
            connectedPeerCount: peers.values.filter(\.isReady).count,
            lastRequestAt: lastRequestAt
        )
        DispatchQueue.main.async { [weak self] in self?.onStateChange?(state) }
    }
}

// MARK: - iPhone client

final class PagePilotPeerClient {
    static let shared = PagePilotPeerClient()

    typealias Completion = (Result<[String: Any], PagePilotPeerError>) -> Void

    var onConnectionChange: ((Bool) -> Void)?
    var onStatusPush: (([String: Any]) -> Void)?

    private struct PendingRequest {
        let request: PagePilotPeerRequest
        let retriesLeft: Int
        let completion: Completion
        let timeout: DispatchWorkItem
        let inlineProbe: DispatchWorkItem?
    }

    private let serviceType: String
    private let queue: DispatchQueue
    private let discoveryTimeout: TimeInterval
    private let requestTimeout: TimeInterval
    private let waitingGraceInterval: TimeInterval = 2.0
    private let heartbeatInterval: TimeInterval = 5.0
    private let idleProbeThreshold: Duration = .milliseconds(4500)
    private let heartbeatProbeTimeout: TimeInterval = 1.8
    private let inlineProbeDelay: TimeInterval = 0.45
    private let inlineProbeTimeout: TimeInterval = 0.90

    private var knownEndpoints: [String: NWEndpoint] = [:]

    private var listBrowser: NWBrowser?
    private var listTargets: [String: PagePilotNearbyTarget] = [:]
    private var listCompletion: ((Result<[PagePilotNearbyTarget], PagePilotPeerError>) -> Void)?
    private var listTimeout: DispatchWorkItem?

    private var target: String?
    private var connection: NWConnection?
    private var isReady = false
    private var decoder = PagePilotPeerFrameDecoder()
    private var outbox: [Data] = []
    private var pending = PagePilotPeerPendingRequests<PendingRequest>()
    private var presenceBrowser: NWBrowser?
    private var notFoundTimer: DispatchWorkItem?
    private var waitingTimer: DispatchWorkItem?
    private var reconnectWorkItem: DispatchWorkItem?
    private var reconnectSchedule = PagePilotReconnectSchedule()
    private var heartbeatTimer: DispatchSourceTimer?
    private var activeProbeID: String?
    private var probeTimeoutWorkItem: DispatchWorkItem?
    private var lastInboundAt: ContinuousClock.Instant = .now

    init(
        serviceType: String = PagePilotPeerLinkConfiguration.serviceType,
        queue: DispatchQueue = DispatchQueue(label: "PagePilot.PeerClient", qos: .userInteractive),
        discoveryTimeout: TimeInterval = 5.0,
        requestTimeout: TimeInterval = 5.0
    ) {
        self.serviceType = serviceType
        self.queue = queue
        self.discoveryTimeout = discoveryTimeout
        self.requestTimeout = requestTimeout
    }

    // MARK: Selection list

    func discoverTargets(
        onUpdate: (([PagePilotNearbyTarget]) -> Void)? = nil,
        completion: @escaping (Result<[PagePilotNearbyTarget], PagePilotPeerError>) -> Void
    ) {
        queue.async {
            self.finishListDiscovery(.success([]))
            self.listTargets.removeAll()
            self.listCompletion = completion

            let browser = NWBrowser(
                for: .bonjourWithTXTRecord(type: self.serviceType, domain: nil),
                using: PagePilotPeerLinkConfiguration.parameters()
            )
            self.listBrowser = browser
            browser.stateUpdateHandler = { [weak client = self, weak browser] state in
                guard let client, client.listBrowser === browser else { return }
                if case .failed = state { client.finishListDiscovery(.failure(.unreachable)) }
            }
            browser.browseResultsChangedHandler = { [weak client = self, weak browser] results, _ in
                guard let client, client.listBrowser === browser else { return }
                client.listTargets.removeAll()
                for result in results {
                    guard case let .service(name, _, _, _) = result.endpoint else { continue }
                    let record: NWTXTRecord? = if case .bonjour(let rec) = result.metadata { rec } else { nil }
                    guard let target = PagePilotNearbyTarget.from(
                        serviceName: name, name: record?["name"], bookTitle: record?["book"], platform: record?["platform"]
                    ) else { continue }
                    client.listTargets[target.id] = target
                    client.knownEndpoints[target.id] = result.endpoint
                }
                if let onUpdate {
                    let targets = client.listTargets.values.sorted { $0.name < $1.name }
                    DispatchQueue.main.async { onUpdate(targets) }
                }
            }
            self.listTimeout = scheduleWork(on: self.queue, after: self.discoveryTimeout) { [weak client = self, weak browser] in
                guard let client, client.listBrowser === browser else { return }
                let targets = client.listTargets.values.sorted { $0.name < $1.name }
                if targets.isEmpty, case .waiting = browser?.state {
                    client.finishListDiscovery(.failure(.unreachable))
                } else {
                    client.finishListDiscovery(.success(targets))
                }
            }
            browser.start(queue: self.queue)
        }
    }

    func cancelDiscovery() {
        queue.async { self.finishListDiscovery(.success([])) }
    }

    private func finishListDiscovery(_ result: Result<[PagePilotNearbyTarget], PagePilotPeerError>) {
        cancelWork(&listTimeout)
        listBrowser?.cancel()
        listBrowser = nil
        let completion = listCompletion
        listCompletion = nil
        if let completion { DispatchQueue.main.async { completion(result) } }
    }

    // MARK: Link

    func connect(to target: String?) {
        queue.async {
            guard let target else { self.switchTarget(to: nil); return }
            self.switchTarget(to: target.lowercased())
            if self.isReady {
                if ContinuousClock.now - self.lastInboundAt >= .milliseconds(800) {
                    self.sendLivenessProbe(timeout: self.inlineProbeTimeout)
                }
            } else {
                self.ensureConnection()
            }
        }
    }

    func reset() {
        queue.async {
            self.reconnectSchedule.reset()
            self.tearDown(failing: .connectionLost, allowRetry: false)
            self.stopPresenceBrowser()
        }
    }

    func send(
        to target: String,
        kind: PagePilotPeerRequestKind,
        action: PageCommand? = nil,
        commandID: String? = nil,
        originPositionKey: String? = nil,
        noticeCode: String? = nil,
        source: PagePilotPeerRequestSource = .watch,
        completion: @escaping Completion
    ) {
        let request = PagePilotPeerRequest(
            target: target,
            kind: kind,
            action: action,
            commandID: commandID,
            originPositionKey: originPositionKey,
            noticeCode: noticeCode,
            source: source
        )
        queue.async { self.perform(request, retriesLeft: 1, completion: completion) }
    }

    /// Fire-and-forget TouchDown prewarm pulse to wake dormant Wi-Fi / AWDL TCP sockets ahead of TouchUp.
    func prewarm(target targetID: String) {
        queue.async {
            let normalized = targetID.lowercased()
            if self.target != normalized {
                self.switchTarget(to: normalized)
            }
            guard self.isReady, let connection = self.connection else {
                self.ensureConnection()
                return
            }
            // Only send a 1-frame wake ping if the link has been quiet for >1.2s
            guard ContinuousClock.now - self.lastInboundAt >= .milliseconds(1200) else { return }
            let ping = PagePilotPeerRequest(target: normalized, kind: .ping, source: .iPhone)
            if let frame = try? PagePilotPeerFrame.encode(ping.frameObject) {
                self.sendFrame(frame, on: connection)
            }
        }
    }

    private func perform(_ request: PagePilotPeerRequest, retriesLeft: Int, completion: @escaping Completion) {
        switchTarget(to: request.target)
        let frame: Data
        do {
            frame = try PagePilotPeerFrame.encode(request.frameObject)
        } catch {
            deliver(.failure(.invalidMessage), to: completion)
            return
        }

        let timeout = scheduleWork(on: queue, after: requestTimeout) { [weak self] in
            guard let self, let entry = self.pending.remove(request.id) else { return }
            entry.inlineProbe?.cancel()
            self.deliver(.failure(.timedOut), to: entry.completion)
            self.tearDown(failing: .connectionLost, allowRetry: true)
        }
        let inlineProbe: DispatchWorkItem? = (isReady && retriesLeft > 0)
            ? scheduleWork(on: queue, after: inlineProbeDelay) { [weak self] in
                guard let self, self.isReady, !self.pending.isEmpty,
                      ContinuousClock.now - self.lastInboundAt >= .milliseconds(220) else { return }
                self.sendLivenessProbe(timeout: self.inlineProbeTimeout)
            }
            : nil

        pending.add(
            PendingRequest(request: request, retriesLeft: retriesLeft, completion: completion, timeout: timeout, inlineProbe: inlineProbe),
            for: request.id
        )

        if isReady, let connection {
            sendFrame(frame, on: connection)
        } else {
            outbox.append(frame)
            ensureConnection()
        }
    }

    private func switchTarget(to newTarget: String?) {
        guard newTarget != target else { return }
        reconnectSchedule.reset()
        tearDown(failing: .wrongTarget, allowRetry: false)
        target = newTarget
        if newTarget == nil { stopPresenceBrowser() }
    }

    private func ensureConnection() {
        guard connection == nil, let target else { return }
        cancelWork(&reconnectWorkItem)
        startPresenceBrowser()
        if let endpoint = knownEndpoints[target] {
            open(endpoint)
        } else if notFoundTimer == nil, !pending.isEmpty {
            notFoundTimer = scheduleWork(on: queue, after: discoveryTimeout) { [weak self] in
                guard let self else { return }
                self.notFoundTimer = nil
                guard self.connection == nil else { return }
                self.tearDown(failing: .notFound, allowRetry: false)
            }
        }
    }

    private func startPresenceBrowser() {
        guard presenceBrowser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: PagePilotPeerLinkConfiguration.parameters())
        presenceBrowser = browser
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard let self, self.presenceBrowser === browser else { return }
            if case .failed(let error) = state {
                print("PagePilotPeerClient: presence browser failed: \(error)")
                self.presenceBrowser = nil
                browser?.cancel()
                self.scheduleReconnect()
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, changes in
            guard let self, self.presenceBrowser === browser else { return }
            var endpoints: [String: NWEndpoint] = [:]
            for result in results {
                guard case let .service(name, _, _, _) = result.endpoint,
                      let identifier = PagePilotRelayIdentity.identifier(fromServiceName: name) else { continue }
                endpoints[identifier] = result.endpoint
            }
            self.knownEndpoints.merge(endpoints) { _, latest in latest }

            guard let target = self.target else { return }
            if endpoints[target] != nil, self.connection == nil {
                cancelWork(&self.notFoundTimer)
                self.ensureConnection()
            } else if self.isReady, self.didTargetReappear(target, in: changes) {
                self.sendLivenessProbe(timeout: self.inlineProbeTimeout)
            }
        }
        browser.start(queue: queue)
    }

    private func didTargetReappear(_ target: String, in changes: Set<NWBrowser.Result.Change>) -> Bool {
        changes.contains {
            guard case .added(let res) = $0, case let .service(name, _, _, _) = res.endpoint else { return false }
            return PagePilotRelayIdentity.identifier(fromServiceName: name) == target
        }
    }

    private func stopPresenceBrowser() {
        cancelWork(&reconnectWorkItem)
        presenceBrowser?.cancel()
        presenceBrowser = nil
    }

    private func scheduleReconnect() {
        guard target != nil, reconnectWorkItem == nil else { return }
        reconnectWorkItem = scheduleWork(on: queue, after: reconnectSchedule.nextDelay()) { [weak self] in
            self?.reconnectWorkItem = nil
            self?.ensureConnection()
        }
    }

    private func open(_ endpoint: NWEndpoint) {
        guard connection == nil else { return }
        let connection = NWConnection(to: endpoint, using: PagePilotPeerLinkConfiguration.parameters())
        self.connection = connection
        decoder = PagePilotPeerFrameDecoder()

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready:
                cancelWork(&self.waitingTimer)
                self.reconnectSchedule.reset()
                self.isReady = true
                self.lastInboundAt = .now
                self.startHeartbeat()
                let frames = self.outbox
                self.outbox.removeAll()
                frames.forEach { connection.send(content: $0, completion: .contentProcessed { _ in }) }
                self.publishConnection(true)
            case .waiting:
                guard self.waitingTimer == nil else { break }
                self.waitingTimer = scheduleWork(on: self.queue, after: self.waitingGraceInterval) { [weak self, weak connection] in
                    guard let self, let connection, self.connection === connection, !self.isReady else { return }
                    self.waitingTimer = nil
                    self.tearDown(failing: .unreachable, allowRetry: true)
                }
            case .failed:
                self.tearDown(failing: .connectionLost, allowRetry: true)
            default:
                break
            }
        }
        connection.viabilityUpdateHandler = { [weak self, weak connection] isViable in
            guard let self, let connection, self.connection === connection, !isViable else { return }
            self.tearDown(failing: .connectionLost, allowRetry: true)
        }
        connection.start(queue: queue)
        receive(on: connection)
    }

    // MARK: Heartbeat & Liveness Probe

    private func startHeartbeat() {
        stopHeartbeat()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + heartbeatInterval, repeating: heartbeatInterval, leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            guard let self, self.isReady, ContinuousClock.now - self.lastInboundAt >= self.idleProbeThreshold else { return }
            self.sendLivenessProbe(timeout: self.heartbeatProbeTimeout)
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func stopHeartbeat() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        cancelLivenessProbe()
    }

    private func sendLivenessProbe(timeout: TimeInterval) {
        guard isReady, activeProbeID == nil, let connection, let target else { return }
        let probeID = "ping-\(UUID().uuidString)"
        let probe = PagePilotPeerRequest(id: probeID, target: target, kind: .ping)
        guard let frame = try? PagePilotPeerFrame.encode(probe.frameObject) else { return }

        activeProbeID = probeID
        probeTimeoutWorkItem = scheduleWork(on: queue, after: timeout) { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection, self.activeProbeID == probeID else { return }
            self.activeProbeID = nil
            self.probeTimeoutWorkItem = nil
            self.tearDown(failing: .connectionLost, allowRetry: true)
        }
        sendFrame(frame, on: connection)
    }

    private func cancelLivenessProbe() {
        activeProbeID = nil
        cancelWork(&probeTimeoutWorkItem)
    }

    private func sendFrame(_ frame: Data, on connection: NWConnection) {
        connection.send(content: frame, completion: .contentProcessed { [weak self, weak connection] sendError in
            guard let self, let connection, sendError != nil else { return }
            self.queue.async {
                guard self.connection === connection else { return }
                self.tearDown(failing: .connectionLost, allowRetry: true)
            }
        })
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection, self.connection === connection else { return }
            if let data, !data.isEmpty {
                self.lastInboundAt = .now
                self.cancelLivenessProbe()
                do {
                    for frame in try self.decoder.append(data) {
                        if let pushPayload = PagePilotPeerPush.parseStatus(frame) {
                            self.publishStatusPush(pushPayload)
                            continue
                        }
                        guard let (id, result) = PagePilotPeerResponse.parse(frame), !id.hasPrefix("ping-"),
                              let entry = self.pending.remove(id) else { continue }
                        entry.timeout.cancel()
                        entry.inlineProbe?.cancel()
                        self.deliver(result, to: entry.completion)
                    }
                } catch {
                    self.tearDown(failing: .connectionLost, allowRetry: true)
                    return
                }
            }
            if isComplete || error != nil {
                self.tearDown(failing: .connectionLost, allowRetry: true)
                return
            }
            self.receive(on: connection)
        }
    }

    private func tearDown(failing error: PagePilotPeerError, allowRetry: Bool) {
        let wasReady = isReady
        let connection = self.connection
        self.connection = nil
        isReady = false
        outbox.removeAll()
        stopHeartbeat()
        cancelWork(&waitingTimer)
        cancelWork(&notFoundTimer)
        connection?.cancel()
        if wasReady {
            publishConnection(false)
        } else if let target, error == .connectionLost || error == .unreachable {
            knownEndpoints.removeValue(forKey: target)
        }

        var retriedAny = false
        for entry in pending.removeAll() {
            entry.timeout.cancel()
            entry.inlineProbe?.cancel()
            if allowRetry, error.isRetryable, entry.retriesLeft > 0, entry.request.target == target {
                retriedAny = true
                perform(entry.request, retriesLeft: entry.retriesLeft - 1, completion: entry.completion)
            } else {
                deliver(.failure(error), to: entry.completion)
            }
        }
        if !retriedAny, connection != nil, error == .connectionLost || error == .unreachable {
            scheduleReconnect()
        }
    }

    private func deliver(_ result: Result<[String: Any], PagePilotPeerError>, to completion: @escaping Completion) {
        DispatchQueue.main.async { completion(result) }
    }

    private func publishConnection(_ connected: Bool) {
        DispatchQueue.main.async { [weak self] in self?.onConnectionChange?(connected) }
    }

    private func publishStatusPush(_ payload: [String: Any]) {
        DispatchQueue.main.async { [weak self] in self?.onStatusPush?(payload) }
    }
}
