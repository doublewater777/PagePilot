import Foundation
import ReadiumNavigator
import ReadiumShared
import UIKit
import WatchConnectivity

enum WatchPageTurnRoute {
    static let direct = "direct"
    static let iPhoneRelay = "iPhoneRelay"
}

enum WatchPageTurnErrorCode {
    static let iPadNotFound = "IPAD_NOT_FOUND"
    static let iPadNotSelected = "IPAD_NOT_SELECTED"
    static let relayTimeout = "RELAY_TIMEOUT"
    static let navigatorNotReady = "NAVIGATOR_NOT_READY"
    static let invalidCommand = "INVALID_COMMAND"
    static let proRequired = "PRO_REQUIRED"
}

enum WatchPageTurnOrigin {
    case direct, iPadRelay
}

enum WatchAvailability {
    case unsupported, checking, connectionFailed, unpaired, appNotInstalled, unreachable, ready

    var hasKnownInstallation: Bool {
        self != .checking && self != .connectionFailed && self != .unsupported
    }

    // WCSession.isWatchAppInstalled can cache a stale `false` while the Watch app is actively reachable.
    static func effectiveInstalled(
        reportedInstalled: Bool,
        reachable: Bool,
        hasReceivedLiveWatchTraffic: Bool
    ) -> Bool {
        reportedInstalled || reachable || hasReceivedLiveWatchTraffic
    }

    static func resolve(
        activation: WCSessionActivationState,
        pending: Bool,
        paired: @autoclosure () -> Bool,
        installed: @autoclosure () -> Bool,
        reachable: @autoclosure () -> Bool
    ) -> Self {
        guard activation == .activated else {
            return pending || activation == .inactive ? .checking : .connectionFailed
        }
        guard paired() else { return .unpaired }
        guard installed() else { return .appNotInstalled }
        return reachable() ? .ready : .unreachable
    }
}

enum WatchReaderAvailabilityPolicy {
    static func isReady(hasNavigator: Bool, applicationIsActive: Bool) -> Bool {
        hasNavigator && applicationIsActive
    }

    static func isApplicationForegroundVisible(
        applicationState: UIApplication.State,
        sceneActivationStates: [UIScene.ActivationState]
    ) -> Bool {
        guard applicationState != .background else { return false }
        if sceneActivationStates.isEmpty {
            return applicationState == .active || applicationState == .inactive
        }
        return sceneActivationStates.contains { $0 == .foregroundActive || $0 == .foregroundInactive }
    }
}

enum WatchUnifiedRelayDecision: Equatable {
    case skipImmediate(errorCode: String)
    case useCachedSnapshotOrSkip
    case relayWithDeadline(TimeInterval)
}

enum WatchUnifiedRelayPolicy {
    static func statusDecision(
        hasSelectedTarget: Bool,
        hasProAccess: Bool,
        localReaderReady: Bool,
        isIPadLinkConnected: Bool,
        localAppActive: Bool = false
    ) -> WatchUnifiedRelayDecision {
        guard hasSelectedTarget else { return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotSelected) }
        if localReaderReady {
            return isIPadLinkConnected ? .useCachedSnapshotOrSkip : .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        }
        if localAppActive && !isIPadLinkConnected {
            return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        }
        return .relayWithDeadline(isIPadLinkConnected ? 0.45 : 0.55)
    }

    static func turnDecision(
        hasSelectedTarget: Bool,
        hasProAccess: Bool,
        localReaderReady: Bool,
        isIPadLinkConnected: Bool,
        iPadReaderReady: Bool = true,
        localAppActive: Bool = false
    ) -> WatchUnifiedRelayDecision {
        guard hasSelectedTarget else { return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotSelected) }
        guard hasProAccess else { return .skipImmediate(errorCode: WatchPageTurnErrorCode.proRequired) }
        if localReaderReady {
            guard isIPadLinkConnected else { return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound) }
            guard iPadReaderReady else { return .skipImmediate(errorCode: WatchPageTurnErrorCode.navigatorNotReady) }
            return .relayWithDeadline(0.25)
        }
        if localAppActive && !isIPadLinkConnected {
            return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        }
        return .relayWithDeadline(2.40)
    }
}

/// Ultra-subtle peripheral status whisper shown on the reading screen (iPad/Mac/iPhone)
/// only for high-value remote exceptions or state transitions (never for routine turns).
struct RemotePeripheralNotice: Equatable {
    let text: String
    let systemImage: String
    let isAlert: Bool
}

/// Typed status/turn snapshot returned by a nearby iPad or Mac reader to iPhone Phone Control mode.
struct PhoneControlSnapshot: Equatable {
    let ok: Bool
    let readerReady: Bool
    let bookTitle: String
    let bookProgress: Double
    let didTurnPage: Bool?
    let errorCode: String?

    init(payload: [String: Any]) {
        ok = payload["ok"] as? Bool ?? false
        readerReady = payload["readerReady"] as? Bool ?? false
        bookTitle = (payload["bookTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        bookProgress = min(max(payload["bookProgress"] as? Double ?? 0.0, 0.0), 1.0)
        didTurnPage = payload["didTurnPage"] as? Bool
        errorCode = payload["errorCode"] as? String
    }

    static func error(_ code: String) -> PhoneControlSnapshot {
        PhoneControlSnapshot(payload: ["ok": false, "errorCode": code])
    }
}

/// Handles Watch session and page turn commands from Apple Watch.
final class WatchPageTurnService: NSObject, ObservableObject {
    static let shared = WatchPageTurnService()

    @Published private(set) var watchAvailability: WatchAvailability = WCSession.isSupported() ? .checking : .unsupported
    @Published private(set) var peerHostState = PagePilotPeerHostState()
    @Published private(set) var isIPadLinkConnected = false
    @Published private(set) var latestIPadSnapshot: PhoneControlSnapshot?
    @Published private(set) var activityLog = WatchPageTurnActivityLog()
    @Published var currentBookTitle = ""
    @Published var currentBookProgress = 0.0

    weak var activeNavigator: VisualNavigator? {
        didSet { if oldValue !== activeNavigator { turnGeneration += 1 } }
    }

    var isReaderReady: Bool {
        WatchReaderAvailabilityPolicy.isReady(hasNavigator: activeNavigator != nil, applicationIsActive: readerApplicationIsActive)
    }

    private var readerApplicationIsActive: Bool {
        WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
            applicationState: UIApplication.shared.applicationState,
            sceneActivationStates: UIApplication.shared.connectedScenes.map(\.activationState)
        )
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var turnGeneration = 0
    @MainActor private var turnTail: Task<Void, Never>?
    @MainActor private var scheduledTurns = 0
    private var pageTurnSuppressionToken: UUID?
    private var isPageTurnSuppressed: Bool { pageTurnSuppressionToken != nil }

    private static let liveWatchTrafficDefaultsKey = "watch_has_received_live_traffic_v1"
    private static let verifiedWatchTurnDefaultsKey = "watch_has_verified_page_turn_v1"
    private var watchActivation = WatchSessionActivation()
    private var canRetryWatchActivation = false
    private let commandDedupWindow: TimeInterval = 8.0
    private var recentCommandIDs: [String: Date] = [:]
    private var positionIdempotencyGate = ServerPositionIdempotencyGate()
    private var lastPrewarmAt: Date = .distantPast
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var progressBroadcastWorkItem: DispatchWorkItem?
    private var lastProgressBroadcastAt: ContinuousClock.Instant = .now - .seconds(5)
    private let backgroundKeepWarmDuration: TimeInterval = 15.0
    private var relayKeepWarmTask: UIBackgroundTaskIdentifier = .invalid
    private var relayKeepWarmExpiryWorkItem: DispatchWorkItem?

    private override init() {
        super.init()
        PagePilotPeerHost.shared.onStateChange = { [weak self] newState in
            self?.peerHostState = newState
        }
        PagePilotPeerHost.shared.onPeerReady = { [weak self] in
            DispatchQueue.main.async { self?.broadcastLocalReaderState() }
        }
        PagePilotPeerClient.shared.onConnectionChange = { [weak self] connected in
            guard let self else { return }
            self.isIPadLinkConnected = connected
            if !connected { self.latestIPadSnapshot = nil }
        }
        PagePilotPeerClient.shared.onStatusPush = { [weak self] payload in
            guard let self else { return }
            var enriched = payload
            enriched["route"] = WatchPageTurnRoute.iPhoneRelay
            self.latestIPadSnapshot = PhoneControlSnapshot(payload: enriched)
            self.pushLiveStatusToWatch(target: WatchPageTurnSettings.ControlTarget.iPad.rawValue, payload: enriched)
        }
        observeAppLifecycle()
    }

    private func observeAppLifecycle() {
        let center = NotificationCenter.default
        let pairs: [(Notification.Name, (WatchPageTurnService) -> Void)] = [
            (UIApplication.didEnterBackgroundNotification, { service in
                service.turnGeneration += 1
                service.broadcastLocalReaderState()
                guard service.isPhone else { return }
                if PagePilotNearbySelectionStore.selectedTarget() != nil {
                    service.extendBackgroundRelayLease()
                } else {
                    PagePilotPeerClient.shared.reset()
                }
            }),
            (UIApplication.didBecomeActiveNotification, { service in
                service.endBackgroundRelayLease(resetClient: false)
                service.refreshWatchConnection()
                service.broadcastLocalReaderState()
            }),
            (UIApplication.willEnterForegroundNotification, { service in
                service.endBackgroundRelayLease(resetClient: false)
                if PagePilotReaderHost.isSupported { service.enableIPadRelay() } else { service.prepareIPadRelay() }
            })
        ]
        lifecycleObservers = pairs.map { name, action in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if let self { action(self) }
            }
        }
    }

    /// Holds a rolling background lease on iPhone so consecutive Watch turns reuse the warm TCP link.
    private func extendBackgroundRelayLease() {
        guard isPhone, UIApplication.shared.applicationState != .active else { return }
        if relayKeepWarmTask == .invalid {
            relayKeepWarmTask = UIApplication.shared.beginBackgroundTask(withName: "PagePilot.WatchRelayKeepWarm") { [weak self] in
                if Thread.isMainThread {
                    self?.endBackgroundRelayLease(resetClient: true)
                } else {
                    DispatchQueue.main.sync { self?.endBackgroundRelayLease(resetClient: true) }
                }
            }
        }
        relayKeepWarmExpiryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.endBackgroundRelayLease(resetClient: true) }
        relayKeepWarmExpiryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + backgroundKeepWarmDuration, execute: work)
    }

    private func endBackgroundRelayLease(resetClient: Bool) {
        relayKeepWarmExpiryWorkItem?.cancel()
        relayKeepWarmExpiryWorkItem = nil
        if resetClient, isPhone, UIApplication.shared.applicationState != .active {
            PagePilotPeerClient.shared.reset()
        }
        if relayKeepWarmTask != .invalid {
            let task = relayKeepWarmTask
            relayKeepWarmTask = .invalid
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func broadcastLocalReaderState(throttled: Bool = false) {
        if throttled, ContinuousClock.now - lastProgressBroadcastAt < .milliseconds(120) {
            guard progressBroadcastWorkItem == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.progressBroadcastWorkItem = nil
                self?.emitLocalReaderStateNow()
            }
            progressBroadcastWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
            return
        }
        progressBroadcastWorkItem?.cancel()
        progressBroadcastWorkItem = nil
        emitLocalReaderStateNow()
    }

    private func emitLocalReaderStateNow() {
        lastProgressBroadcastAt = .now
        let payload = localStatusPayload(route: WatchPageTurnRoute.direct)
        if PagePilotReaderHost.isSupported {
            PagePilotPeerHost.shared.update(advertisement: currentAdvertisement)
            PagePilotPeerHost.shared.broadcastStatus(payload)
        } else if isPhone {
            pushLiveStatusToWatch(target: WatchPageTurnSettings.ControlTarget.iPhone.rawValue, payload: payload)
        }
    }

    private func pushLiveStatusToWatch(target: String, payload: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["action": "pushStatus", "target": target, "payload": payload], replyHandler: nil, errorHandler: nil)
    }

    func refreshWatchConnection(allowRetry: Bool = true) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate !== self { session.delegate = self }
        if watchActivation.beginIfNeeded(session.activationState) {
            canRetryWatchActivation = allowRetry
            session.activate()
        }
        updateWatchAvailability(session)
    }

    var hasReceivedLiveWatchTraffic: Bool {
        UserDefaults.standard.bool(forKey: Self.liveWatchTrafficDefaultsKey)
    }

    var hasVerifiedWatchTurn: Bool {
        UserDefaults.standard.bool(forKey: Self.verifiedWatchTurnDefaultsKey)
            || UserDefaults.standard.integer(forKey: "review_watchPageTurnCount") > 0
            || OnboardingProgressStore().load(platform: .iPhone).isWatchSetupComplete
    }

    private func recordLiveWatchTraffic() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.liveWatchTrafficDefaultsKey) {
            defaults.set(true, forKey: Self.liveWatchTrafficDefaultsKey)
        }
        if WCSession.isSupported() { updateWatchAvailability(WCSession.default) }
    }

    @MainActor
    func markWatchTurnCompleted(origin: WatchPageTurnOrigin) {
        UserDefaults.standard.set(true, forKey: Self.liveWatchTrafficDefaultsKey)
        UserDefaults.standard.set(true, forKey: Self.verifiedWatchTurnDefaultsKey)
        let store = OnboardingProgressStore()
        var flow = store.load(platform: .iPhone)
        if !flow.isWatchSetupComplete || flow.step != .completed {
            flow.didCompleteWatchPageTurn()
            store.save(flow)
        }
        recordSuccessfulWatchPageTurn(origin: origin)
        if WCSession.isSupported() { updateWatchAvailability(WCSession.default) }
    }

    private func isWatchAppEffectivelyInstalled(_ session: WCSession) -> Bool {
        WatchAvailability.effectiveInstalled(
            reportedInstalled: session.isWatchAppInstalled,
            reachable: session.isReachable,
            hasReceivedLiveWatchTraffic: hasReceivedLiveWatchTraffic
        )
    }

    private func updateWatchAvailability(_ session: WCSession) {
        if session.activationState == .activated {
            if !session.isPaired {
                UserDefaults.standard.removeObject(forKey: Self.liveWatchTrafficDefaultsKey)
            } else if session.isReachable {
                UserDefaults.standard.set(true, forKey: Self.liveWatchTrafficDefaultsKey)
            }
        }
        let next = WatchAvailability.resolve(
            activation: session.activationState, pending: watchActivation.isPending,
            paired: session.isPaired, installed: isWatchAppEffectivelyInstalled(session), reachable: session.isReachable
        )
        guard next != watchAvailability else { return }
        watchAvailability = next
        guard next == .ready || next == .unreachable else { return }
        syncWatchApplicationContext(
            title: activeNavigator == nil ? "" : currentBookTitle,
            progress: activeNavigator == nil ? 0.0 : currentBookProgress
        )
    }

    func activate() {
        refreshWatchConnection()
        if PagePilotReaderHost.isSupported {
            enableIPadRelay()
        } else {
            prepareIPadRelay()
            #if DEBUG
            PagePilotPeerSoakTest.startIfRequested()
            #endif
        }
    }

    // MARK: - iPad host

    func enableIPadRelay() {
        switch PagePilotRelayEntitlementLifecyclePolicy.action(
            isIPad: PagePilotReaderHost.isSupported,
            hasProAccess: ProPurchaseManager.shared.hasProAccess
        ) {
        case .start:
            PagePilotPeerHost.shared.start(
                advertisement: currentAdvertisement,
                hasProAccess: { ProPurchaseManager.shared.hasProAccess },
                findPro: { done in
                    Task {
                        await ProPurchaseManager.shared.verifyCurrentEntitlements()
                        done()
                    }
                },
                handler: { request, reply in
                    DispatchQueue.main.async { WatchPageTurnService.shared.handlePeerRequest(request, reply: reply) }
                }
            )
        case .stop:
            disableIPadRelay()
        case .noOp:
            return
        }
    }

    func disableIPadRelay() {
        guard PagePilotReaderHost.isSupported else { return }
        recentCommandIDs.removeAll()
        positionIdempotencyGate.reset()
        PagePilotPeerHost.shared.stop()
    }

    private var currentAdvertisement: PagePilotPeerAdvertisement {
        PagePilotPeerAdvertisement(
            name: PagePilotReaderHost.isMac ? ProcessInfo.processInfo.hostName : UIDevice.current.name,
            bookTitle: activeNavigator == nil ? "" : currentBookTitle,
            platform: PagePilotReaderHost.isMac ? "mac" : "ipad"
        )
    }

    @MainActor
    private func handlePeerRequest(_ request: PagePilotPeerRequest, reply: @escaping ([String: Any]) -> Void) {
        switch request.kind {
        case .ping:
            reply(["ok": true, "pong": true])
        case .status:
            reply(localStatusPayload(route: WatchPageTurnRoute.direct))
        case .notice:
            if isReaderReady {
                switch request.noticeCode {
                case "slumber_armed":
                    postPeripheralNotice(
                        messageKey: "remote_peripheral_slumber",
                        icon: "bookmark.fill",
                        isAlert: false
                    )
                case "remote_ready":
                    postPeripheralNotice(
                        messageKey: "remote_peripheral_connected",
                        icon: "iphone.radiowaves.left.and.right",
                        isAlert: false
                    )
                default:
                    break
                }
            }
            reply(["ok": true])
        case .command:
            guard let command = request.action else {
                reply(Self.errorPayload(route: WatchPageTurnRoute.direct, code: WatchPageTurnErrorCode.invalidCommand, message: "invalid page command"))
                return
            }
            let currentPosKey = RemotePositionKey.make(title: currentBookTitle, progress: currentBookProgress)
            guard shouldProcessCommand(id: request.commandID),
                  positionIdempotencyGate.shouldExecute(
                    direction: command,
                    originPositionKey: request.originPositionKey,
                    currentPositionKey: currentPosKey,
                    at: Date()
                  ) else {
                reply(duplicateReply(for: command))
                return
            }
            let source: WatchPageTurnActivity.Source = request.source == .iPhone ? .iPhone : .watch
            handleCommand(command, origin: .iPadRelay) { [weak self] payload in
                MainActor.assumeIsolated {
                    self?.recordActivity(command, commandID: request.commandID, source: source, destination: .thisDevice, payload: payload)
                }
                reply(payload)
            }
        }
    }

    private func postPeripheralNotice(messageKey: String, icon: String, isAlert: Bool) {
        let notice = RemotePeripheralNotice(
            text: NSLocalizedString(messageKey, comment: ""),
            systemImage: icon,
            isAlert: isAlert
        )
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .remotePeripheralNotice, object: notice)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .remotePeripheralNotice, object: notice)
            }
        }
    }

    @MainActor
    func recordActivity(
        _ direction: PageCommand,
        commandID: String?,
        source: WatchPageTurnActivity.Source,
        destination: WatchPageTurnActivity.Destination,
        payload: [String: Any]
    ) {
        guard let outcome = WatchPageTurnOutcome(payload: payload),
              WatchPageTurnActivityLog.shouldRecord(
                source: source, destination: destination, outcome: outcome,
                hasSelectedIPad: PagePilotNearbySelectionStore.selectedTarget() != nil
              ) else { return }
        activityLog.record(commandID: commandID, direction: direction, source: source, destination: destination, outcome: outcome)
        PostHogAnalytics.shared.capture("watch_page_turn", properties: [
            "direction": direction.rawValue,
            "source": source == .watch ? "watch" : "iphone",
            "destination": destination == .iPhone ? "iphone" : (destination == .iPad ? "ipad" : "this_device"),
            "outcome": "\(outcome)",
            "reader_ready": isReaderReady,
            "has_navigator": activeNavigator != nil,
            "application_state": Self.applicationStateName(UIApplication.shared.applicationState)
        ])
    }

    static func applicationStateName(_ state: UIApplication.State) -> String {
        switch state {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }

    private func shouldProcessCommand(id: String?) -> Bool {
        guard let id, !id.isEmpty else { return true }
        let now = Date()
        recentCommandIDs = recentCommandIDs.filter { now.timeIntervalSince($0.value) < commandDedupWindow }
        if recentCommandIDs[id] != nil { return false }
        recentCommandIDs[id] = now
        return true
    }

    // MARK: - iPhone client

    func stopIPadRelayDiscovery() {
        guard isPhone else { return }
        PagePilotPeerClient.shared.cancelDiscovery()
        PagePilotPeerClient.shared.connect(to: nil)
    }

    func forgetSelectedNearbyIPad() {
        guard isPhone else { return }
        PagePilotNearbySelectionStore.clear()
        PagePilotPeerClient.shared.reset()
        isIPadLinkConnected = false
        latestIPadSnapshot = nil
    }

    func prepareIPadRelay() {
        guard isPhone, let target = PagePilotNearbySelectionStore.selectedTarget() else { return }
        PagePilotPeerClient.shared.connect(to: target.id)
    }

    func connectNearbyIPad(_ target: PagePilotNearbyTarget, completion: @escaping (Bool) -> Void) {
        guard isPhone else { completion(false); return }
        PagePilotPeerClient.shared.send(to: target.id, kind: .status) { result in
            guard case .success(let payload) = result, payload["ok"] as? Bool == true else {
                completion(false)
                return
            }
            PagePilotNearbySelectionStore.remember(target)
            completion(true)
        }
    }

    func fetchSelectedIPadStatus(completion: @escaping (PhoneControlSnapshot) -> Void) {
        guard isPhone else { completion(.error(WatchPageTurnErrorCode.iPadNotFound)); return }
        relayToSelectedIPad(.status, source: .iPhone) { completion(PhoneControlSnapshot(payload: $0)) }
    }

    func prewarmIPadLink() {
        guard isPhone, let target = PagePilotNearbySelectionStore.selectedTarget() else { return }
        let now = Date()
        guard now.timeIntervalSince(lastPrewarmAt) >= 1.2 else { return }
        lastPrewarmAt = now
        PagePilotPeerClient.shared.prewarm(target: target.id)
    }

    func sendRemoteNoticeToSelectedIPad(_ noticeCode: String) {
        guard isPhone, let target = PagePilotNearbySelectionStore.selectedTarget() else { return }
        PagePilotPeerClient.shared.send(to: target.id, kind: .notice, noticeCode: noticeCode, source: .iPhone) { _ in }
    }

    func sendPhoneControlCommand(
        _ command: PageCommand,
        originPositionKey: String? = nil,
        completion: @escaping (PhoneControlSnapshot) -> Void
    ) {
        guard isPhone else { completion(.error(WatchPageTurnErrorCode.iPadNotFound)); return }
        relayToSelectedIPad(.command, action: command, originPositionKey: originPositionKey, source: .iPhone) { [weak self] payload in
            MainActor.assumeIsolated {
                self?.recordActivity(command, commandID: nil, source: .iPhone, destination: .iPad, payload: payload)
            }
            completion(PhoneControlSnapshot(payload: payload))
        }
    }

    fileprivate func relayToSelectedIPad(
        _ kind: PagePilotPeerRequestKind,
        action: PageCommand? = nil,
        commandID: String? = nil,
        originPositionKey: String? = nil,
        source: PagePilotPeerRequestSource = .watch,
        replyHandler: (([String: Any]) -> Void)? = nil
    ) {
        if kind == .command, !ProPurchaseManager.shared.hasProAccess {
            replyHandler?(Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.proRequired, message: "pro is required for remote page turn"))
            return
        }
        guard let target = PagePilotNearbySelectionStore.selectedTarget() else {
            let code = source == .watch ? WatchPageTurnErrorCode.iPadNotSelected : WatchPageTurnErrorCode.iPadNotFound
            replyHandler?(Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: code, message: "Select an iPad or Mac in iPhone Watch Page Turn settings first"))
            return
        }

        extendBackgroundRelayLease()
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }

        PagePilotPeerClient.shared.send(
            to: target.id,
            kind: kind,
            action: action,
            commandID: kind == .command ? (commandID ?? UUID().uuidString) : nil,
            originPositionKey: originPositionKey,
            source: source
        ) { [weak self] result in
            guard let self else { return }
            let payload: [String: Any]
            switch result {
            case .success(var ok):
                ok["route"] = WatchPageTurnRoute.iPhoneRelay
                payload = ok
            case .failure(let error):
                payload = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: error.watchErrorCode, message: "Reader relay failed: \(error.rawValue)")
            }
            self.latestIPadSnapshot = PhoneControlSnapshot(payload: payload)
            replyHandler?(payload)
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
    }

    @MainActor
    private func relayToSelectedIPadBounded(
        _ kind: PagePilotPeerRequestKind,
        action: PageCommand? = nil,
        commandID: String? = nil,
        originPositionKey: String? = nil,
        deadline: TimeInterval,
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        var didReply = false
        let finish: ([String: Any]) -> Void = { payload in
            guard !didReply else { return }
            didReply = true
            replyHandler(payload)
        }
        let timeoutWork = DispatchWorkItem { [weak self] in
            guard !didReply else { return }
            if kind == .status, let cached = self?.cachedIPadStatusPayload() {
                finish(cached)
                return
            }
            finish(Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.relayTimeout, message: "relay timed out"))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline, execute: timeoutWork)
        relayToSelectedIPad(kind, action: action, commandID: commandID, originPositionKey: originPositionKey) { payload in
            timeoutWork.cancel()
            finish(payload)
        }
    }

    private func cachedIPadStatusPayload() -> [String: Any]? {
        guard isIPadLinkConnected, let snap = latestIPadSnapshot, snap.ok else { return nil }
        return [
            "status": "ok", "ok": true, "route": WatchPageTurnRoute.iPhoneRelay, "target": "ipad",
            "readerReady": snap.readerReady, "bookTitle": snap.bookTitle, "bookProgress": snap.bookProgress
        ]
    }

    // MARK: - Reader

    func registerNavigator(_ navigator: VisualNavigator, publication: Publication) {
        activeNavigator = navigator
        let title = publication.metadata.title ?? ""
        let progress = navigator.currentLocation?.locations.totalProgression ?? 0.0
        currentBookTitle = title
        currentBookProgress = progress
        updateProgress(title: title, progression: progress)
        if PagePilotReaderHost.isSupported { enableIPadRelay() }
        broadcastLocalReaderState()
    }

    func unregisterNavigator(_ navigator: VisualNavigator) {
        guard let activeNavigator, activeNavigator === navigator else { return }
        self.activeNavigator = nil
        pageTurnSuppressionToken = nil
        syncWatchApplicationContext(title: "", progress: 0.0)
        broadcastLocalReaderState()
    }

    func beginPageTurnSuppression() -> UUID {
        turnGeneration += 1
        let token = UUID()
        pageTurnSuppressionToken = token
        return token
    }

    func endPageTurnSuppression(_ token: UUID) {
        guard pageTurnSuppressionToken == token else { return }
        pageTurnSuppressionToken = nil
    }

    func updateProgress(title: String, progression: Double?) {
        currentBookTitle = title
        let clamped = progression ?? 0.0
        currentBookProgress = clamped
        WatchReadingSessionContext.refreshLiveActivityIfActive(title: title, progression: clamped)
        broadcastLocalReaderState(throttled: true)
        guard watchAvailability == .ready || watchAvailability == .unreachable else { return }
        syncWatchApplicationContext(title: title, progress: clamped)
    }

    private func syncWatchApplicationContext(title: String, progress: Double) {
        var context = WatchPageTurnSettings().watchContext
        context["currentBookTitle"] = title
        context["currentBookProgress"] = progress
        updateApplicationContextSafely(context)
    }

    private func updateApplicationContextSafely(_ context: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, isWatchAppEffectivelyInstalled(session) else { return }
        do {
            try session.updateApplicationContext(context)
        } catch let error as WCError where error.code == .watchAppNotInstalled {
            if !session.isReachable {
                UserDefaults.standard.removeObject(forKey: Self.liveWatchTrafficDefaultsKey)
            }
        } catch {
            print("WatchPageTurnService: Failed to update application context: \(error)")
        }
    }

    @MainActor
    private func recordSuccessfulWatchPageTurn(origin: WatchPageTurnOrigin) {
        ReviewPromptManager.shared.recordWatchPageTurn()
        NotificationCenter.default.post(name: .watchPageTurnDidSucceed, object: origin)
    }

    @MainActor
    func handleCommand(
        _ command: PageCommand,
        origin: WatchPageTurnOrigin = .direct,
        completion: (([String: Any]) -> Void)? = nil
    ) {
        func replyWithoutTurning() {
            completion?(turnReply(for: command, didTurn: false))
        }
        guard !isPageTurnSuppressed, scheduledTurns < 5 else { replyWithoutTurning(); return }

        let generation = turnGeneration
        let deadline = ContinuousClock.now + .seconds(1)
        let previous = turnTail
        scheduledTurns += 1
        turnTail = Task { @MainActor in
            defer {
                self.scheduledTurns -= 1
                if self.scheduledTurns == 0 { self.turnTail = nil }
            }
            await previous?.value
            guard generation == self.turnGeneration, !self.isPageTurnSuppressed, ContinuousClock.now < deadline else {
                replyWithoutTurning()
                return
            }
            guard let navigator = self.activeNavigator,
                  WatchReaderAvailabilityPolicy.isReady(hasNavigator: true, applicationIsActive: readerApplicationIsActive) else {
                completion?(Self.errorPayload(route: WatchPageTurnRoute.direct, code: WatchPageTurnErrorCode.navigatorNotReady, message: "reader is not ready"))
                return
            }

            var waitSlices = 0
            while PageTurnAnimator.isTurning(navigator: navigator), waitSlices < 12,
                  generation == self.turnGeneration, !self.isPageTurnSuppressed, ContinuousClock.now < deadline {
                waitSlices += 1
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard generation == self.turnGeneration, !self.isPageTurnSuppressed,
                  ContinuousClock.now < deadline, self.activeNavigator === navigator else {
                replyWithoutTurning()
                return
            }

            var didReply = false
            @MainActor func completeOnce(_ succeeded: Bool) {
                guard !didReply else { return }
                didReply = true
                if succeeded {
                    self.markWatchTurnCompleted(origin: origin)
                } else if self.isReaderReady, !self.isPageTurnSuppressed {
                    self.postPeripheralNotice(
                        messageKey: command == .next ? "remote_peripheral_end" : "remote_peripheral_start",
                        icon: command == .next ? "book.closed" : "arrow.up.to.line",
                        isAlert: false
                    )
                }
                completion?(self.turnReply(for: command, didTurn: succeeded))
            }

            let direction: PageTurnDirection = command == .next ? .forward : .backward
            let finalSucceeded = await PageTurnAnimator.turn(navigator: navigator, direction: direction) { completeOnce($0) }
            completeOnce(finalSucceeded)
        }
    }

    private func localStatusPayload(route: String) -> [String: Any] {
        [
            "status": "ok", "ok": true, "route": route,
            "target": PagePilotReaderHost.isMac ? "mac" : (PagePilotReaderHost.isSupported ? "ipad" : "iphone"),
            "readerReady": isReaderReady, "appActive": readerApplicationIsActive,
            "bookTitle": currentBookTitle, "bookProgress": currentBookProgress,
            "crownSensitivity": WatchPageTurnSettings().crownSensitivity
        ]
    }

    private func turnReply(for command: PageCommand, didTurn: Bool, duplicate: Bool = false) -> [String: Any] {
        var payload = localStatusPayload(route: WatchPageTurnRoute.direct)
        payload["pageDirection"] = command.rawValue
        payload["didTurnPage"] = didTurn
        if duplicate { payload["duplicate"] = true }
        return payload
    }

    private func duplicateReply(for command: PageCommand) -> [String: Any] {
        turnReply(for: command, didTurn: true, duplicate: true)
    }

    private static func errorPayload(route: String, code: String, message: String) -> [String: Any] {
        ["status": "error", "ok": false, "route": route, "errorCode": code, "error": message]
    }
}

extension WatchPageTurnService: WCSessionDelegate {
    func sessionWatchStateDidChange(_ session: WCSession) { DispatchQueue.main.async { self.updateWatchAvailability(session) } }
    func sessionDidBecomeInactive(_ session: WCSession) { DispatchQueue.main.async { self.updateWatchAvailability(session) } }
    func sessionReachabilityDidChange(_ session: WCSession) { DispatchQueue.main.async { self.updateWatchAvailability(session) } }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { handleMessage(message, replyHandler: nil) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handleMessage(message, replyHandler: replyHandler)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.watchActivation.finish()
            self.updateWatchAvailability(session)
            PostHogAnalytics.shared.capture("watch_session_activated", properties: [
                "activation_state": activationState.rawValue,
                "is_paired": session.activationState == .activated && session.isPaired,
                "is_watch_app_installed": session.activationState == .activated && session.isWatchAppInstalled
            ])
            if self.watchAvailability == .connectionFailed, self.canRetryWatchActivation {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.watchAvailability == .connectionFailed else { return }
                    self.refreshWatchConnection(allowRetry: false)
                }
            } else if activationState == .activated {
                self.prepareIPadRelay()
            }
        }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        DispatchQueue.main.async {
            self.watchActivation.finish()
            self.refreshWatchConnection()
        }
    }

    private func handleMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        DispatchQueue.main.async { self.handleMessageOnMain(message, replyHandler: replyHandler) }
    }

    @MainActor
    private func executeLocalWatchTurn(
        _ command: PageCommand,
        commandID: String?,
        originPositionKey: String? = nil,
        recordDestination: WatchPageTurnActivity.Destination?,
        completion: (([String: Any]) -> Void)?
    ) {
        guard isReaderReady else {
            let payload = Self.errorPayload(route: WatchPageTurnRoute.direct, code: WatchPageTurnErrorCode.navigatorNotReady, message: "reader is not ready")
            if let recordDestination {
                recordActivity(command, commandID: commandID, source: .watch, destination: recordDestination, payload: payload)
            }
            completion?(payload)
            return
        }
        let currentPosKey = RemotePositionKey.make(title: currentBookTitle, progress: currentBookProgress)
        guard shouldProcessCommand(id: commandID),
              positionIdempotencyGate.shouldExecute(
                direction: command,
                originPositionKey: originPositionKey,
                currentPositionKey: currentPosKey,
                at: Date()
              ) else {
            completion?(duplicateReply(for: command))
            return
        }
        handleCommand(command) { [weak self] payload in
            if let recordDestination {
                MainActor.assumeIsolated {
                    self?.recordActivity(command, commandID: commandID, source: .watch, destination: recordDestination, payload: payload)
                }
            }
            completion?(payload)
        }
    }

    @MainActor
    private func recordWatchIPadRelayTurn(_ command: PageCommand, commandID: String?, payload: [String: Any]) {
        if payload["didTurnPage"] as? Bool == true {
            markWatchTurnCompleted(origin: .iPadRelay)
        }
        recordActivity(command, commandID: commandID, source: .watch, destination: .iPad, payload: payload)
    }

    @MainActor
    private func handleMessageOnMain(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        recordLiveWatchTraffic()
        guard let action = message["action"] as? String else {
            replyHandler?(["status": "ignored", "reason": "invalid message"])
            return
        }
        if isPhone, ExternalReaderBLEHIDService.shared.isActiveForWatchRelay {
            handleExternalReaderWatchRelay(action: action, message: message, replyHandler: replyHandler)
            return
        }
        let targetRawValue = message["target"] as? String
        if targetRawValue == "auto", isPhone {
            handleUnifiedWatchMessage(action: action, message: message, replyHandler: replyHandler)
            return
        }
        let target = targetRawValue.flatMap(WatchPageTurnSettings.ControlTarget.init(rawValue:)) ?? .iPhone

        switch action {
        case "status":
            switch target {
            case .iPad where isPhone:
                relayToSelectedIPad(.status, replyHandler: replyHandler)
            case .iPhone where isPhone, .iPad where PagePilotReaderHost.isSupported:
                replyHandler?(localStatusPayload(route: WatchPageTurnRoute.direct))
            default:
                replyHandler?(["status": "ignored", "reason": "unsupported target"])
            }

        case "turnPage":
            guard let directionString = message["direction"] as? String,
                  let command = PageCommand(rawValue: directionString) else {
                replyHandler?(["status": "ignored", "reason": "invalid page command"])
                return
            }
            let commandID = message["commandId"] as? String
            let originPositionKey = message["originPositionKey"] as? String
            switch target {
            case .iPad where isPhone:
                relayToSelectedIPad(.command, action: command, commandID: commandID, originPositionKey: originPositionKey) { [weak self] payload in
                    MainActor.assumeIsolated { self?.recordWatchIPadRelayTurn(command, commandID: commandID, payload: payload) }
                    replyHandler?(payload)
                }
            case .iPhone where isPhone:
                executeLocalWatchTurn(command, commandID: commandID, originPositionKey: originPositionKey, recordDestination: .iPhone, completion: replyHandler)
            case .iPad where PagePilotReaderHost.isSupported:
                executeLocalWatchTurn(command, commandID: commandID, originPositionKey: originPositionKey, recordDestination: nil, completion: replyHandler)
            default:
                replyHandler?(["status": "ignored", "reason": "unsupported target"])
            }

        default:
            replyHandler?(["status": "ignored", "reason": "unknown action"])
        }
    }

    @MainActor
    private func handleExternalReaderWatchRelay(
        action: String,
        message: [String: Any],
        replyHandler: (([String: Any]) -> Void)?
    ) {
        let ble = ExternalReaderBLEHIDService.shared
        let deviceName = ble.selectedPreset.displayName
        let readyPayload: [String: Any] = [
            "status": "ok",
            "ready": true,
            "route": WatchPageTurnRoute.direct,
            "bookTitle": "\(NSLocalizedString("external_reader_title", comment: "")) · \(deviceName)",
            "progressText": ble.statusBadgeText,
            "hasPro": true,
        ]
        let isUnified = (message["target"] as? String) == "auto"

        switch action {
        case "status":
            if isUnified {
                let skipped = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.iPadNotSelected, message: WatchPageTurnErrorCode.iPadNotSelected)
                replyHandler?(["unified": true, "iphone": readyPayload, "ipad": skipped])
            } else {
                replyHandler?(readyPayload)
            }
        case "turnPage":
            guard let directionString = message["direction"] as? String,
                  let command = PageCommand(rawValue: directionString) else {
                replyHandler?(["status": "ignored", "reason": "invalid page command"])
                return
            }
            if let commandID = message["commandId"] as? String, !shouldProcessCommand(id: commandID) {
                var dupPayload = readyPayload
                dupPayload["didTurnPage"] = false
                if isUnified {
                    let skipped = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.iPadNotSelected, message: WatchPageTurnErrorCode.iPadNotSelected)
                    replyHandler?(["unified": true, "iphone": dupPayload, "ipad": skipped])
                } else {
                    replyHandler?(dupPayload)
                }
                return
            }
            ble.sendPageTurn(command == .next ? .next : .previous)
            var turnedPayload = readyPayload
            turnedPayload["didTurnPage"] = true
            if isUnified {
                let skipped = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.iPadNotSelected, message: WatchPageTurnErrorCode.iPadNotSelected)
                replyHandler?(["unified": true, "iphone": turnedPayload, "ipad": skipped])
            } else {
                replyHandler?(turnedPayload)
            }
        default:
            replyHandler?(["status": "ignored", "reason": "unknown action"])
        }
    }

    /// Single-packet Watch <-> iPhone handler ("target": "auto") executing local iPhone and remote iPad turns concurrently.
    @MainActor
    private func handleUnifiedWatchMessage(action: String, message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        switch action {
        case "status":
            let local = localStatusPayload(route: WatchPageTurnRoute.direct)
            let decision = WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: PagePilotNearbySelectionStore.selectedTarget() != nil,
                hasProAccess: ProPurchaseManager.shared.hasProAccess,
                localReaderReady: isReaderReady,
                isIPadLinkConnected: isIPadLinkConnected,
                localAppActive: readerApplicationIsActive
            )
            switch decision {
            case .skipImmediate(let code):
                if !isReaderReady, PagePilotNearbySelectionStore.selectedTarget() != nil { prepareIPadRelay() }
                let skipped = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: code, message: code)
                replyHandler?(["unified": true, "iphone": local, "ipad": skipped])
            case .useCachedSnapshotOrSkip:
                let ipadPayload = cachedIPadStatusPayload()
                    ?? Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.iPadNotFound, message: WatchPageTurnErrorCode.iPadNotFound)
                replyHandler?(["unified": true, "iphone": local, "ipad": ipadPayload])
            case .relayWithDeadline(let seconds):
                relayToSelectedIPadBounded(.status, deadline: seconds) { [weak self] ipadPayload in
                    let latestLocal = self?.localStatusPayload(route: WatchPageTurnRoute.direct) ?? local
                    replyHandler?(["unified": true, "iphone": latestLocal, "ipad": ipadPayload])
                }
            }

        case "turnPage":
            guard let directionString = message["direction"] as? String,
                  let command = PageCommand(rawValue: directionString) else {
                replyHandler?(["status": "ignored", "reason": "invalid page command"])
                return
            }
            let commandID = message["commandId"] as? String
            let originPositionKey = message["originPositionKey"] as? String
            let group = DispatchGroup()
            var iPhoneReply: [String: Any] = [:]
            var iPadReply: [String: Any] = [:]

            group.enter()
            executeLocalWatchTurn(command, commandID: commandID, originPositionKey: originPositionKey, recordDestination: .iPhone) { payload in
                iPhoneReply = payload
                group.leave()
            }

            group.enter()
            let turnDecision = WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: PagePilotNearbySelectionStore.selectedTarget() != nil,
                hasProAccess: ProPurchaseManager.shared.hasProAccess,
                localReaderReady: isReaderReady,
                isIPadLinkConnected: isIPadLinkConnected,
                iPadReaderReady: latestIPadSnapshot?.readerReady == true,
                localAppActive: readerApplicationIsActive
            )
            switch turnDecision {
            case .skipImmediate(let code):
                if !isReaderReady, code == WatchPageTurnErrorCode.iPadNotFound { prepareIPadRelay() }
                iPadReply = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: code, message: code)
                group.leave()
            case .useCachedSnapshotOrSkip:
                iPadReply = Self.errorPayload(route: WatchPageTurnRoute.iPhoneRelay, code: WatchPageTurnErrorCode.navigatorNotReady, message: WatchPageTurnErrorCode.navigatorNotReady)
                group.leave()
            case .relayWithDeadline(let seconds):
                relayToSelectedIPadBounded(.command, action: command, commandID: commandID, originPositionKey: originPositionKey, deadline: seconds) { [weak self] payload in
                    DispatchQueue.main.async {
                        self?.recordWatchIPadRelayTurn(command, commandID: commandID, payload: payload)
                        iPadReply = payload
                        group.leave()
                    }
                }
            }

            group.notify(queue: .main) {
                replyHandler?(["unified": true, "iphone": iPhoneReply, "ipad": iPadReply])
            }

        default:
            replyHandler?(["status": "ignored", "reason": "unknown action"])
        }
    }
}

extension Notification.Name {
    static let watchPageTurnDidSucceed = Notification.Name("watchPageTurnDidSucceed")
    static let remotePeripheralNotice = Notification.Name("PagePilotRemotePeripheralNotice")
}

#if DEBUG
import Network

/// Device QA helper launched with `-PagePilotPeerSoak` / `-PagePilotPeerSoakCount N` (scripts/peer-link-soak.sh).
private enum PagePilotPeerSoakTest {
    private static var started = false
    private static let pathMonitor = NWPathMonitor()
    private static var wifiJoined = false
    private static var turnCount = 120

    private static var logURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("peer-soak.log")
    }

    static func startIfRequested() {
        guard !started, ProcessInfo.processInfo.arguments.contains("-PagePilotPeerSoak") else { return }
        started = true
        let requestedCount = UserDefaults.standard.integer(forKey: "PagePilotPeerSoakCount")
        if requestedCount > 0 { turnCount = requestedCount }
        if let logURL { try? FileManager.default.removeItem(at: logURL) }
        pathMonitor.pathUpdateHandler = { path in
            let joined = path.status == .satisfied && path.usesInterfaceType(.wifi)
            DispatchQueue.main.async {
                if joined != wifiJoined { log("wifi network \(joined ? "joined" : "left")") }
                wifiJoined = joined
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "PagePilot.PeerSoak.path"))
        log("soak start target=\(PagePilotNearbySelectionStore.selectedTarget()?.id ?? "none")")
        run(iteration: 1)
    }

    private static func run(iteration: Int) {
        guard iteration <= turnCount else { log("soak done"); return }
        if iteration % 5 == 1 {
            PagePilotPeerClient.shared.discoverTargets { result in
                let found = (try? result.get())?.map { "\($0.name)/\($0.id.prefix(8))" } ?? []
                log("scan found=\(found) wifiNetwork=\(wifiJoined)")
            }
        }
        let command: PageCommand = iteration % 2 == 0 ? .prev : .next
        let started = Date()
        WatchPageTurnService.shared.relayToSelectedIPad(.command, action: command) { payload in
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let ok = payload["ok"] as? Bool == true
            let detail = ok ? "turned=\(payload["didTurnPage"] as? Bool == true)" : "error=\(payload["error"] ?? payload["errorCode"] ?? "?")"
            log("#\(iteration) \(command.rawValue) ok=\(ok) \(ms)ms linked=\(WatchPageTurnService.shared.isIPadLinkConnected) wifiNetwork=\(wifiJoined) \(detail)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { run(iteration: iteration + 1) }
        }
    }

    private static func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        print("PeerSoak: \(message)")
        guard let url = logURL, let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
#endif
