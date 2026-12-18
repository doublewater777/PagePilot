import Foundation
import Network

/// iPhone <-> iPad / Mac low-latency page-turn link.
///
/// One transport for every network situation: Network.framework with
/// peer-to-peer enabled uses a shared Wi-Fi network when there is one and
/// direct peer-to-peer Wi-Fi (AWDL) when there is not. The iPhone keeps a
/// single pre-warmed, heartbeat-monitored connection to the selected reader,
/// pushes live status updates in real time, and recovers stale sockets in
/// hundreds of milliseconds instead of waiting for multi-second TCP timeouts.
enum PagePilotPeerLinkConfiguration {
    static let serviceType = "_pagepilot-peer._tcp"

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableFastOpen = true
        tcp.connectionTimeout = 3
        // Kernel-level backup behind the 2s application-level ping/pong probe.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 2
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        // Low-latency Wi-Fi WMM / AWDL scheduling so taps wake sleeping radios promptly.
        parameters.serviceClass = .interactiveVideo
        return parameters
    }
}

struct PagePilotPeerAdvertisement: Equatable {
    var name: String
    var bookTitle: String
    var platform = "ipad"

    var txtRecord: NWTXTRecord {
        NWTXTRecord([
            "name": String(name.prefix(40)),
            "book": String(bookTitle.prefix(40)),
            "platform": platform
        ])
    }
}

struct PagePilotPeerHostState: Equatable {
    var isListening = false
    var connectedPeerCount = 0
    var lastRequestAt: Date?
}

// MARK: - iPad / Mac host

final class PagePilotPeerHost {
    static let shared = PagePilotPeerHost()

    typealias RequestHandler = (PagePilotPeerRequest, @escaping ([String: Any]) -> Void) -> Void

    /// Delivered on the main queue.
    var onStateChange: ((PagePilotPeerHostState) -> Void)?

    private final class Peer {
        let connection: NWConnection
        var decoder = PagePilotPeerFrameDecoder()
        var isReady = false
        var waitingTimeout: DispatchWorkItem?

        init(_ connection: NWConnection) {
            self.connection = connection
        }
    }

    private let serviceType: String
    private let localIdentifier: () -> String
    private let queue: DispatchQueue
    private let restartDelay: TimeInterval
    private let waitingGraceInterval: TimeInterval = 1.8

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

    /// Total connections accepted since creation; lets tests prove reuse.
    var totalAcceptedConnections: Int {
        queue.sync { acceptedConnectionCount }
    }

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

    /// Safe to call repeatedly; later calls only refresh the advertisement.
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
        queue.async {
            self.applyAdvertisement(advertisement)
        }
    }

    /// Broadcasts a real-time reader status snapshot to every connected iPhone (<3ms LAN/AWDL)
    /// so iPhone Remote and Apple Watch never have to wait on multi-second polling loops.
    func broadcastStatus(_ payload: [String: Any]) {
        queue.async {
            guard !self.peers.isEmpty,
                  let data = try? PagePilotPeerFrame.encode(PagePilotPeerPush.status(payload)) else {
                return
            }
            for peer in self.peers.values where peer.isReady {
                peer.connection.send(content: data, completion: .contentProcessed { _ in })
            }
        }
    }

    func stop() {
        queue.async {
            self.isWanted = false
            self.handler = nil
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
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
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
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
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restartWorkItem = nil
            self.startListenerIfNeeded()
        }
        restartWorkItem = work
        queue.asyncAfter(deadline: .now() + restartDelay, execute: work)
    }

    private func accept(_ connection: NWConnection) {
        let peer = Peer(connection)
        peers[ObjectIdentifier(connection)] = peer
        acceptedConnectionCount += 1

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, let peer = self.peers[ObjectIdentifier(connection)] else { return }
            switch state {
            case .ready:
                peer.waitingTimeout?.cancel()
                peer.waitingTimeout = nil
                peer.isReady = true
                self.publishState()
            case .waiting:
                // AWDL peer-to-peer links briefly enter .waiting while waking the radio.
                guard peer.waitingTimeout == nil else { break }
                let timer = DispatchWorkItem { [weak self, weak connection] in
                    guard let self, let connection else { return }
                    self.drop(connection)
                }
                peer.waitingTimeout = timer
                self.queue.asyncAfter(deadline: .now() + self.waitingGraceInterval, execute: timer)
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
                    for frame in try peer.decoder.append(data) {
                        self.handle(frame, on: connection)
                    }
                } catch {
                    self.drop(connection)
                    return
                }
            }
            if isComplete || error != nil {
                self.drop(connection)
                return
            }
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
            for: request,
            localIdentifier: localIdentifier(),
            hasProAccess: hasProAccess()
        ) {
            if rejection == .proRequired, let findPro, Date().timeIntervalSince(lastProSearch) > 5 {
                // The iPhone at the other end has Pro. Its owner may have bought it there a moment ago.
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
                        action,
                        commandID: request.commandID,
                        source: source,
                        destination: .thisDevice,
                        payload: ["ok": false, "errorCode": WatchPageTurnErrorCode.proRequired]
                    )
                }
            }
            return
        }

        // Answer liveness probes directly on the transport queue in <1ms, even while
        // the main actor or StoreKit entitlement check is busy.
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
        DispatchQueue.main.async { [weak self] in
            self?.onStateChange?(state)
        }
    }
}

// MARK: - iPhone client

final class PagePilotPeerClient {
    static let shared = PagePilotPeerClient()

    typealias Completion = (Result<[String: Any], PagePilotPeerError>) -> Void

    /// Delivered on the main queue whenever the link becomes ready or drops.
    var onConnectionChange: ((Bool) -> Void)?
    /// Delivered on the main queue whenever the connected iPad / Mac broadcasts a live status change.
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
    private let waitingGraceInterval: TimeInterval = 1.2
    private let heartbeatInterval: TimeInterval = 2.0
    private let idleProbeThreshold: Duration = .milliseconds(1700)
    private let heartbeatProbeTimeout: TimeInterval = 0.65
    private let inlineProbeDelay: TimeInterval = 0.28
    private let inlineProbeTimeout: TimeInterval = 0.38

    // Endpoints learned from any browse, keyed by iPad identifier. Kept across
    // brief background suspensions so background Watch relays reconnect at t=0ms.
    private var knownEndpoints: [String: NWEndpoint] = [:]

    // Selection-list discovery.
    private var listBrowser: NWBrowser?
    private var listTargets: [String: PagePilotNearbyTarget] = [:]
    private var listCompletion: ((Result<[PagePilotNearbyTarget], PagePilotPeerError>) -> Void)?
    private var listTimeout: DispatchWorkItem?

    // The link to one iPad / Mac.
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

    /// Lists nearby iPads / Macs for the user to choose from. Never connects.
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
                if case .failed = state {
                    client.finishListDiscovery(.failure(.unreachable))
                }
            }
            browser.browseResultsChangedHandler = { [weak client = self, weak browser] results, _ in
                guard let client, client.listBrowser === browser else { return }
                client.listTargets.removeAll()
                for result in results {
                    guard case let .service(name, _, _, _) = result.endpoint else { continue }
                    var deviceName: String?
                    var bookTitle: String?
                    var platform: String?
                    if case .bonjour(let record) = result.metadata {
                        deviceName = record["name"]
                        bookTitle = record["book"]
                        platform = record["platform"]
                    }
                    guard let target = PagePilotNearbyTarget.from(
                        serviceName: name,
                        name: deviceName,
                        bookTitle: bookTitle,
                        platform: platform
                    ) else { continue }
                    client.listTargets[target.id] = target
                    client.knownEndpoints[target.id] = result.endpoint
                }
                if let onUpdate {
                    let targets = client.listTargets.values.sorted { $0.name < $1.name }
                    DispatchQueue.main.async { onUpdate(targets) }
                }
            }
            let timeout = DispatchWorkItem { [weak client = self, weak browser] in
                guard let client, client.listBrowser === browser else { return }
                let targets = client.listTargets.values.sorted { $0.name < $1.name }
                if targets.isEmpty, case .waiting = browser?.state {
                    client.finishListDiscovery(.failure(.unreachable))
                } else {
                    client.finishListDiscovery(.success(targets))
                }
            }
            self.listTimeout = timeout
            browser.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + self.discoveryTimeout, execute: timeout)
        }
    }

    func cancelDiscovery() {
        queue.async {
            self.finishListDiscovery(.success([]))
        }
    }

    private func finishListDiscovery(_ result: Result<[PagePilotNearbyTarget], PagePilotPeerError>) {
        listTimeout?.cancel()
        listTimeout = nil
        listBrowser?.cancel()
        listBrowser = nil
        let completion = listCompletion
        listCompletion = nil
        if let completion {
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: Link

    /// Opens (or keeps) the link to `target` ahead of the first request.
    /// `nil` closes the link.
    func connect(to target: String?) {
        queue.async {
            guard let target else {
                self.switchTarget(to: nil)
                return
            }
            let normalized = target.lowercased()
            self.switchTarget(to: normalized)
            if self.isReady {
                // Verify an idle link immediately when returning to foreground.
                if ContinuousClock.now - self.lastInboundAt >= .milliseconds(800) {
                    self.sendLivenessProbe(timeout: self.inlineProbeTimeout)
                }
            } else {
                self.ensureConnection()
            }
        }
    }

    /// Drops the socket and stops browsing before iOS suspends the process, while
    /// retaining `knownEndpoints` so the next background Watch relay opens the
    /// cached endpoint immediately at t=0ms without waiting for mDNS browse.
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
        source: PagePilotPeerRequestSource = .watch,
        completion: @escaping Completion
    ) {
        let request = PagePilotPeerRequest(
            target: target,
            kind: kind,
            action: action,
            commandID: commandID,
            source: source
        )
        queue.async {
            self.perform(request, retriesLeft: 1, completion: completion)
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

        let timeout = DispatchWorkItem { [weak self] in
            guard let self, let entry = self.pending.remove(request.id) else { return }
            entry.inlineProbe?.cancel()
            self.deliver(.failure(.timedOut), to: entry.completion)
            self.tearDown(failing: .connectionLost, allowRetry: true)
        }

        // If a request is sent over an already-open socket and receives no traffic
        // within 280ms, fire an inline transport-queue ping. A live iPad answers pong
        // in <3ms (even if busy verifying StoreKit); a half-open zombie socket fails
        // the probe in 380ms and transparently retries on a fresh socket (~660ms total
        // instead of hanging 5s and failing with RELAY_TIMEOUT).
        let inlineProbe: DispatchWorkItem?
        if isReady, retriesLeft > 0 {
            let probeWork = DispatchWorkItem { [weak self] in
                guard let self, self.isReady, !self.pending.isEmpty else { return }
                if ContinuousClock.now - self.lastInboundAt >= .milliseconds(220) {
                    self.sendLivenessProbe(timeout: self.inlineProbeTimeout)
                }
            }
            inlineProbe = probeWork
            queue.asyncAfter(deadline: .now() + inlineProbeDelay, execute: probeWork)
        } else {
            inlineProbe = nil
        }

        pending.add(
            PendingRequest(
                request: request,
                retriesLeft: retriesLeft,
                completion: completion,
                timeout: timeout,
                inlineProbe: inlineProbe
            ),
            for: request.id
        )
        queue.asyncAfter(deadline: .now() + requestTimeout, execute: timeout)

        if isReady, let connection {
            connection.send(content: frame, completion: .contentProcessed { [weak self, weak connection] sendError in
                guard let self, let connection, sendError != nil else { return }
                self.queue.async {
                    guard self.connection === connection else { return }
                    self.tearDown(failing: .connectionLost, allowRetry: true)
                }
            })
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
        if newTarget == nil {
            stopPresenceBrowser()
        }
    }

    private func ensureConnection() {
        guard connection == nil, let target else { return }
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        startPresenceBrowser()
        if let endpoint = knownEndpoints[target] {
            open(endpoint)
        } else if notFoundTimer == nil, !pending.isEmpty {
            let timer = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.notFoundTimer = nil
                guard self.connection == nil else { return }
                self.tearDown(failing: .notFound, allowRetry: false)
            }
            notFoundTimer = timer
            queue.asyncAfter(deadline: .now() + discoveryTimeout, execute: timer)
        }
    }

    /// Peer-to-peer Wi-Fi stays up on iPhone only while the app browses, so
    /// without a shared network the link needs a browse running for as long
    /// as it is in use. It also detects when the iPad restarts on a new port.
    private func startPresenceBrowser() {
        guard presenceBrowser == nil else { return }
        let browser = NWBrowser(
            for: .bonjour(type: serviceType, domain: nil),
            using: PagePilotPeerLinkConfiguration.parameters()
        )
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
                self.notFoundTimer?.cancel()
                self.notFoundTimer = nil
                self.ensureConnection()
            } else if self.isReady, self.didTargetReappear(target, in: changes) {
                // Target re-advertised (e.g. iPad app relaunched); verify socket immediately.
                self.sendLivenessProbe(timeout: self.inlineProbeTimeout)
            }
        }
        browser.start(queue: queue)
    }

    private func didTargetReappear(_ target: String, in changes: Set<NWBrowser.Result.Change>) -> Bool {
        for change in changes {
            switch change {
            case .added(let res), .changed(_, let res, _):
                if case let .service(name, _, _, _) = res.endpoint,
                   PagePilotRelayIdentity.identifier(fromServiceName: name) == target {
                    return true
                }
            default:
                break
            }
        }
        return false
    }

    private func stopPresenceBrowser() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        presenceBrowser?.cancel()
        presenceBrowser = nil
    }

    /// Fast exponential reconnect (100ms -> 250ms -> 600ms -> 1.2s -> 2.0s) so
    /// transient Wi-Fi / AWDL blips heal before the user's next tap.
    private func scheduleReconnect() {
        guard target != nil, reconnectWorkItem == nil else { return }
        let delay = reconnectSchedule.nextDelay()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reconnectWorkItem = nil
            self.ensureConnection()
        }
        reconnectWorkItem = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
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
                self.waitingTimer?.cancel()
                self.waitingTimer = nil
                self.reconnectSchedule.reset()
                self.isReady = true
                self.lastInboundAt = .now
                self.startHeartbeat()
                let frames = self.outbox
                self.outbox.removeAll()
                frames.forEach { connection.send(content: $0, completion: .contentProcessed { _ in }) }
                self.publishConnection(true)
            case .waiting:
                // Give AWDL / mDNS resolution a brief window to bring up peer-to-peer Wi-Fi
                // instead of tearing down at 0ms while the radio is waking.
                guard self.waitingTimer == nil else { break }
                let timer = DispatchWorkItem { [weak self, weak connection] in
                    guard let self, let connection, self.connection === connection, !self.isReady else { return }
                    self.waitingTimer = nil
                    self.tearDown(failing: .unreachable, allowRetry: true)
                }
                self.waitingTimer = timer
                self.queue.asyncAfter(deadline: .now() + self.waitingGraceInterval, execute: timer)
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
        connection.betterPathUpdateHandler = { [weak self, weak connection] hasBetterPath in
            guard let self, let connection, self.connection === connection,
                  hasBetterPath, self.isReady, self.pending.isEmpty else { return }
            // Seamlessly upgrade to a faster Wi-Fi / AWDL interface while idle.
            self.reconnectSchedule.reset()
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
            guard let self, self.isReady else { return }
            if ContinuousClock.now - self.lastInboundAt >= self.idleProbeThreshold {
                self.sendLivenessProbe(timeout: self.heartbeatProbeTimeout)
            }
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
        let work = DispatchWorkItem { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection, self.activeProbeID == probeID else { return }
            self.activeProbeID = nil
            self.probeTimeoutWorkItem = nil
            // No bytes arrived on the socket within the probe window -> rebuild immediately.
            self.tearDown(failing: .connectionLost, allowRetry: true)
        }
        probeTimeoutWorkItem = work
        queue.asyncAfter(deadline: .now() + timeout, execute: work)
        connection.send(content: frame, completion: .contentProcessed { [weak self, weak connection] sendError in
            guard let self, let connection, sendError != nil else { return }
            self.queue.async {
                guard self.connection === connection else { return }
                self.tearDown(failing: .connectionLost, allowRetry: true)
            }
        })
    }

    private func cancelLivenessProbe() {
        activeProbeID = nil
        probeTimeoutWorkItem?.cancel()
        probeTimeoutWorkItem = nil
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
                        guard let (id, result) = PagePilotPeerResponse.parse(frame) else { continue }
                        if id.hasPrefix("ping-") {
                            continue
                        }
                        guard let entry = self.pending.remove(id) else { continue }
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

    /// Closes the link and settles every waiting request: retryable failures
    /// get one fresh connection, everything else fails now.
    private func tearDown(failing error: PagePilotPeerError, allowRetry: Bool) {
        let wasReady = isReady
        let connection = self.connection
        self.connection = nil
        isReady = false
        outbox.removeAll()
        stopHeartbeat()
        waitingTimer?.cancel()
        waitingTimer = nil
        notFoundTimer?.cancel()
        notFoundTimer = nil
        connection?.cancel()
        if wasReady {
            publishConnection(false)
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
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionChange?(connected)
        }
    }

    private func publishStatusPush(_ payload: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatusPush?(payload)
        }
    }
}
