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
    case direct
    case iPadRelay
}

enum WatchAvailability {
    case unsupported
    case checking
    case connectionFailed
    case unpaired
    case appNotInstalled
    case unreachable
    case ready

    var hasKnownInstallation: Bool {
        self != .checking && self != .connectionFailed && self != .unsupported
    }

    // Pairing, installation and reachability are only valid after activation.
    // On iOS/watchOS (especially with WKRunsIndependentlyOfCompanionApp = true or
    // TestFlight installs), WCSession.isWatchAppInstalled can cache a stale `false`
    // even while the Watch app is actively reachable or sending live messages.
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
        return sceneActivationStates.contains {
            $0 == .foregroundActive || $0 == .foregroundInactive
        }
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
        isIPadLinkConnected: Bool
    ) -> WatchUnifiedRelayDecision {
        guard hasSelectedTarget else {
            return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotSelected)
        }
        if localReaderReady {
            return isIPadLinkConnected
                ? .useCachedSnapshotOrSkip
                : .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
        }
        return .relayWithDeadline(isIPadLinkConnected ? 0.45 : 0.55)
    }

    static func turnDecision(
        hasSelectedTarget: Bool,
        hasProAccess: Bool,
        localReaderReady: Bool,
        isIPadLinkConnected: Bool,
        iPadReaderReady: Bool = true
    ) -> WatchUnifiedRelayDecision {
        guard hasSelectedTarget else {
            return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotSelected)
        }
        guard hasProAccess else {
            return .skipImmediate(errorCode: WatchPageTurnErrorCode.proRequired)
        }
        if localReaderReady {
            guard isIPadLinkConnected else {
                return .skipImmediate(errorCode: WatchPageTurnErrorCode.iPadNotFound)
            }
            guard iPadReaderReady else {
                return .skipImmediate(errorCode: WatchPageTurnErrorCode.navigatorNotReady)
            }
            return .relayWithDeadline(0.25)
        }
        return .relayWithDeadline(2.40)
    }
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
        self.ok = payload["ok"] as? Bool ?? false
        self.readerReady = payload["readerReady"] as? Bool ?? false
        self.bookTitle = (payload["bookTitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawProgress = payload["bookProgress"] as? Double ?? 0.0
        self.bookProgress = min(max(rawProgress, 0.0), 1.0)
        self.didTurnPage = payload["didTurnPage"] as? Bool
        self.errorCode = payload["errorCode"] as? String
    }

    static func error(_ code: String) -> PhoneControlSnapshot {
        PhoneControlSnapshot(payload: ["ok": false, "errorCode": code])
    }
}

/// Handles Watch session and page turn commands from Apple Watch
final class WatchPageTurnService: NSObject, ObservableObject {
    static let shared = WatchPageTurnService()

    @Published private(set) var watchAvailability: WatchAvailability = WCSession.isSupported() ? .checking : .unsupported

    /// iPad: page-turn host state, surfaced on the iPad diagnostics page.
    @Published private(set) var peerHostState = PagePilotPeerHostState()
    /// iPhone: whether the link to the selected iPad is open right now.
    @Published private(set) var isIPadLinkConnected = false
    /// iPhone: latest live status pushed or fetched from the selected iPad / Mac.
    @Published private(set) var latestIPadSnapshot: PhoneControlSnapshot?
    /// Recent page turns from the Watch or the iPhone buttons, newest first.
    @Published private(set) var activityLog = WatchPageTurnActivityLog()

    /// Weak reference to the currently active VisualNavigator
    weak var activeNavigator: VisualNavigator? {
        didSet {
            if oldValue !== activeNavigator { turnGeneration += 1 }
        }
    }
    private var turnGeneration = 0
    @MainActor private var turnTail: Task<Void, Never>?
    @MainActor private var scheduledTurns = 0
    private var pageTurnSuppressionToken: UUID?
    private var isPageTurnSuppressed: Bool { pageTurnSuppressionToken != nil }

    @Published var currentBookTitle: String = ""
    @Published var currentBookProgress: Double = 0.0

    var isReaderReady: Bool {
        WatchReaderAvailabilityPolicy.isReady(
            hasNavigator: activeNavigator != nil,
            applicationIsActive: readerApplicationIsActive
        )
    }

    private var readerApplicationIsActive: Bool {
        let states = UIApplication.shared.connectedScenes.map(\.activationState)
        return WatchReaderAvailabilityPolicy.isApplicationForegroundVisible(
            applicationState: UIApplication.shared.applicationState,
            sceneActivationStates: states
        )
    }

    private static let liveWatchTrafficDefaultsKey = "watch_has_received_live_traffic_v1"
    private static let verifiedWatchTurnDefaultsKey = "watch_has_verified_page_turn_v1"
    private var watchActivation = WatchSessionActivation()
    private var canRetryWatchActivation = false
    private let commandDedupWindow: TimeInterval = 8.0
    private var recentCommandIDs: [String: Date] = [:]
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var progressBroadcastWorkItem: DispatchWorkItem?
    private var lastProgressBroadcastAt: ContinuousClock.Instant = .now - .seconds(5)
    private let backgroundKeepWarmDuration: TimeInterval = 15.0
    private var relayKeepWarmTask: UIBackgroundTaskIdentifier = .invalid
    private var relayKeepWarmExpiryWorkItem: DispatchWorkItem?

    private override init() {
        super.init()
        PagePilotPeerHost.shared.onStateChange = { [weak self] state in
            self?.peerHostState = state
        }
        PagePilotPeerHost.shared.onPeerReady = { [weak self] in
            DispatchQueue.main.async {
                self?.broadcastLocalReaderState()
            }
        }
        PagePilotPeerClient.shared.onConnectionChange = { [weak self] connected in
            guard let self else { return }
            self.isIPadLinkConnected = connected
            if !connected {
                self.latestIPadSnapshot = nil
            }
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
        lifecycleObservers = [
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.turnGeneration += 1
                self.broadcastLocalReaderState()
                if UIDevice.current.userInterfaceIdiom == .phone {
                    if PagePilotNearbySelectionStore.selectedTarget() != nil {
                        // Keep the selected iPad link warm for active bedside Watch turns;
                        // cleanly tear down before iOS suspension if idle for 22s.
                        self.extendBackgroundRelayLease()
                    } else {
                        PagePilotPeerClient.shared.reset()
                    }
                }
            },
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.endBackgroundRelayLease(resetClient: false)
                self.refreshWatchConnection()
                self.broadcastLocalReaderState()
            },
            center.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.endBackgroundRelayLease(resetClient: false)
                if PagePilotReaderHost.isSupported {
                    self.enableIPadRelay()
                } else {
                    self.prepareIPadRelay()
                }
            }
        ]
    }

    /// Holds a rolling 22-second background lease on iPhone while relaying Watch commands
    /// to an iPad / Mac so consecutive turns reuse the hot <2ms TCP connection even when
    /// the iPhone screen is locked.
    private func extendBackgroundRelayLease() {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              UIApplication.shared.applicationState != .active else {
            return
        }
        if relayKeepWarmTask == .invalid {
            relayKeepWarmTask = UIApplication.shared.beginBackgroundTask(withName: "PagePilot.WatchRelayKeepWarm") { [weak self] in
                if Thread.isMainThread {
                    self?.endBackgroundRelayLease(resetClient: true)
                } else {
                    DispatchQueue.main.sync {
                        self?.endBackgroundRelayLease(resetClient: true)
                    }
                }
            }
        }
        relayKeepWarmExpiryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.endBackgroundRelayLease(resetClient: true)
        }
        relayKeepWarmExpiryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + backgroundKeepWarmDuration, execute: work)
    }

    private func endBackgroundRelayLease(resetClient: Bool) {
        relayKeepWarmExpiryWorkItem?.cancel()
        relayKeepWarmExpiryWorkItem = nil
        if resetClient, UIDevice.current.userInterfaceIdiom == .phone,
           UIApplication.shared.applicationState != .active {
            PagePilotPeerClient.shared.reset()
        }
        if relayKeepWarmTask != .invalid {
            let task = relayKeepWarmTask
            relayKeepWarmTask = .invalid
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func broadcastLocalReaderState(throttled: Bool = false) {
        if throttled {
            let elapsed = ContinuousClock.now - lastProgressBroadcastAt
            if elapsed < .milliseconds(120) {
                guard progressBroadcastWorkItem == nil else { return }
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.progressBroadcastWorkItem = nil
                    self.emitLocalReaderStateNow()
                }
                progressBroadcastWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
                return
            }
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
        } else if UIDevice.current.userInterfaceIdiom == .phone {
            pushLiveStatusToWatch(target: WatchPageTurnSettings.ControlTarget.iPhone.rawValue, payload: payload)
        }
    }

    private func pushLiveStatusToWatch(target: String, payload: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(
            ["action": "pushStatus", "target": target, "payload": payload],
            replyHandler: nil,
            errorHandler: nil
        )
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
        let wasRecorded = defaults.bool(forKey: Self.liveWatchTrafficDefaultsKey)
        if !wasRecorded {
            defaults.set(true, forKey: Self.liveWatchTrafficDefaultsKey)
        }
        if WCSession.isSupported() {
            updateWatchAvailability(WCSession.default)
        }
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
        if WCSession.isSupported() {
            updateWatchAvailability(WCSession.default)
        }
    }

    private func updateWatchAvailability(_ session: WCSession) {
        if session.activationState == .activated, !session.isPaired {
            UserDefaults.standard.removeObject(forKey: Self.liveWatchTrafficDefaultsKey)
        }
        if session.activationState == .activated, session.isReachable {
            UserDefaults.standard.set(true, forKey: Self.liveWatchTrafficDefaultsKey)
        }
        let installed = WatchAvailability.effectiveInstalled(
            reportedInstalled: session.isWatchAppInstalled,
            reachable: session.isReachable,
            hasReceivedLiveWatchTraffic: hasReceivedLiveWatchTraffic
        )
        let next = WatchAvailability.resolve(
            activation: session.activationState, pending: watchActivation.isPending,
            paired: session.isPaired, installed: installed, reachable: session.isReachable
        )
        guard next != watchAvailability else { return }
        watchAvailability = next
        guard next == .ready || next == .unreachable else { return }

        // A book may have opened before activation, or the Watch app may just have been installed.
        var context = WatchPageTurnSettings().watchContext
        context["currentBookTitle"] = activeNavigator == nil ? "" : currentBookTitle
        context["currentBookProgress"] = activeNavigator == nil ? 0.0 : currentBookProgress
        updateApplicationContextSafely(context)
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

    /// Advertises iPad and Mac readers. Commands enforce Pro access separately.
    /// Safe to call repeatedly; no-ops on iPhone.
    func enableIPadRelay() {
        switch PagePilotRelayEntitlementLifecyclePolicy.action(
            isIPad: PagePilotReaderHost.isSupported,
            hasProAccess: ProPurchaseManager.shared.hasProAccess
        ) {
        case .start:
            PagePilotPeerHost.shared.start(
                advertisement: currentAdvertisement,
                hasProAccess: {
                    ProPurchaseManager.shared.hasProAccess
                },
                findPro: { done in
                    Task {
                        await ProPurchaseManager.shared.verifyCurrentEntitlements()
                        done()
                    }
                },
                handler: { request, reply in
                    DispatchQueue.main.async {
                        WatchPageTurnService.shared.handlePeerRequest(request, reply: reply)
                    }
                }
            )
        case .stop:
            disableIPadRelay()
        case .noOp:
            return
        }
    }

    /// Stops iPad advertising when Pro access is no longer valid.
    func disableIPadRelay() {
        guard PagePilotReaderHost.isSupported else { return }
        recentCommandIDs.removeAll()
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
        case .command:
            guard let command = request.action else {
                reply(errorPayload(
                    route: WatchPageTurnRoute.direct,
                    code: WatchPageTurnErrorCode.invalidCommand,
                    message: "invalid page command"
                ))
                return
            }
            guard shouldProcessCommand(id: request.commandID) else {
                var payload = localStatusPayload(route: WatchPageTurnRoute.direct)
                payload["pageDirection"] = command.rawValue
                payload["didTurnPage"] = true
                payload["duplicate"] = true
                reply(payload)
                return
            }
            let source: WatchPageTurnActivity.Source = request.source == .iPhone ? .iPhone : .watch
            handleCommand(command, origin: .iPadRelay) { [weak self] payload in
                MainActor.assumeIsolated {
                    self?.recordActivity(
                        command, commandID: request.commandID, source: source, destination: .thisDevice, payload: payload
                    )
                }
                reply(payload)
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
                source: source,
                destination: destination,
                outcome: outcome,
                hasSelectedIPad: PagePilotNearbySelectionStore.selectedTarget() != nil
              ) else { return }
        activityLog.record(
            commandID: commandID, direction: direction, source: source, destination: destination, outcome: outcome
        )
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
        case .active:
            return "active"
        case .inactive:
            return "inactive"
        case .background:
            return "background"
        @unknown default:
            return "unknown"
        }
    }

    private func shouldProcessCommand(id: String?) -> Bool {
        guard let id, !id.isEmpty else { return true }
        let now = Date()
        recentCommandIDs = recentCommandIDs.filter {
            now.timeIntervalSince($0.value) < commandDedupWindow
        }
        if recentCommandIDs[id] != nil {
            return false
        }
        recentCommandIDs[id] = now
        return true
    }

    // MARK: - iPhone client

    /// Stops the iPhone-side link and discovery. Safe to call on entitlement revoke.
    func stopIPadRelayDiscovery() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        PagePilotPeerClient.shared.cancelDiscovery()
        PagePilotPeerClient.shared.connect(to: nil)
    }

    /// Opens the link to the selected iPad ahead of the first page turn.
    func prepareIPadRelay() {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let target = PagePilotNearbySelectionStore.selectedTarget() else {
            return
        }
        PagePilotPeerClient.shared.connect(to: target.id)
    }

    /// Verifies a user-chosen iPad and remembers it only if it answers.
    func connectNearbyIPad(_ target: PagePilotNearbyTarget, completion: @escaping (Bool) -> Void) {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            completion(false)
            return
        }
        PagePilotPeerClient.shared.send(to: target.id, kind: .status) { result in
            guard case .success(let payload) = result,
                  payload["ok"] as? Bool == true else {
                completion(false)
                return
            }
            PagePilotNearbySelectionStore.remember(target)
            completion(true)
        }
    }

    /// Queries live reader status (book title, progress, readiness) from the selected iPad / Mac.
    func fetchSelectedIPadStatus(completion: @escaping (PhoneControlSnapshot) -> Void) {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            completion(.error(WatchPageTurnErrorCode.iPadNotFound))
            return
        }
        relayToSelectedIPad(.status, source: .iPhone) { payload in
            completion(PhoneControlSnapshot(payload: payload))
        }
    }

    /// Turns a page on the selected iPad / Mac from Phone Control mode and returns the refreshed snapshot.
    func sendPhoneControlCommand(_ command: PageCommand, completion: @escaping (PhoneControlSnapshot) -> Void) {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            completion(.error(WatchPageTurnErrorCode.iPadNotFound))
            return
        }
        relayToSelectedIPad(.command, action: command, source: .iPhone) { [weak self] payload in
            MainActor.assumeIsolated {
                self?.recordActivity(command, commandID: nil, source: .iPhone, destination: .iPad, payload: payload)
            }
            completion(PhoneControlSnapshot(payload: payload))
        }
    }

    /// Sends one request to the selected iPad and replies on the main queue
    /// with the same payload shape the Watch has always received.
    fileprivate func relayToSelectedIPad(
        _ kind: PagePilotPeerRequestKind,
        action: PageCommand? = nil,
        commandID: String? = nil,
        source: PagePilotPeerRequestSource = .watch,
        replyHandler: (([String: Any]) -> Void)? = nil
    ) {
        if kind == .command {
            guard ProPurchaseManager.shared.hasProAccess else {
                replyHandler?(errorPayload(
                    route: WatchPageTurnRoute.iPhoneRelay,
                    code: WatchPageTurnErrorCode.proRequired,
                    message: "pro is required for remote page turn"
                ))
                return
            }
        }
        guard let target = PagePilotNearbySelectionStore.selectedTarget() else {
            replyHandler?(errorPayload(
                route: WatchPageTurnRoute.iPhoneRelay,
                code: source == .watch ? WatchPageTurnErrorCode.iPadNotSelected : WatchPageTurnErrorCode.iPadNotFound,
                message: "Select an iPad or Mac in iPhone Watch Page Turn settings first"
            ))
            return
        }

        // A Watch command may wake a suspended iPhone; finish the relay and keep
        // the iPad TCP link warm across consecutive bedside page turns.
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
            source: source
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(var payload):
                payload["route"] = WatchPageTurnRoute.iPhoneRelay
                self.latestIPadSnapshot = PhoneControlSnapshot(payload: payload)
                replyHandler?(payload)
            case .failure(let error):
                let errPayload = self.errorPayload(
                    route: WatchPageTurnRoute.iPhoneRelay,
                    code: error.watchErrorCode,
                    message: "Reader relay failed: \(error.rawValue)"
                )
                self.latestIPadSnapshot = PhoneControlSnapshot(payload: errPayload)
                replyHandler?(errPayload)
            }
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
            if kind == .status,
               let self,
               self.isIPadLinkConnected,
               let snap = self.latestIPadSnapshot,
               snap.ok {
                finish([
                    "status": "ok",
                    "ok": true,
                    "route": WatchPageTurnRoute.iPhoneRelay,
                    "target": "ipad",
                    "readerReady": snap.readerReady,
                    "bookTitle": snap.bookTitle,
                    "bookProgress": snap.bookProgress
                ])
                return
            }
            let payload = self?.errorPayload(
                route: WatchPageTurnRoute.iPhoneRelay,
                code: WatchPageTurnErrorCode.relayTimeout,
                message: "relay timed out"
            ) ?? [
                "status": "error",
                "ok": false,
                "route": WatchPageTurnRoute.iPhoneRelay,
                "errorCode": WatchPageTurnErrorCode.relayTimeout,
                "error": "relay timed out"
            ]
            finish(payload)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline, execute: timeoutWork)

        relayToSelectedIPad(kind, action: action, commandID: commandID) { payload in
            timeoutWork.cancel()
            finish(payload)
        }
    }

    // MARK: - Reader

    /// Call this from VisualReaderViewController when it appears/loads.
    func registerNavigator(_ navigator: VisualNavigator, publication: Publication) {
        self.activeNavigator = navigator
        let title = publication.metadata.title ?? ""
        let progress = navigator.currentLocation?.locations.totalProgression ?? 0.0
        self.currentBookTitle = title
        self.currentBookProgress = progress
        updateProgress(title: title, progression: progress)

        // Also (re)starts the host when Pro was granted after activate(), and
        // advertises + broadcasts the open book immediately to connected peers.
        if PagePilotReaderHost.isSupported {
            enableIPadRelay()
        }
        broadcastLocalReaderState()
    }

    /// Call this from VisualReaderViewController when it disappears.
    func unregisterNavigator(_ navigator: VisualNavigator) {
        guard let activeNavigator, activeNavigator === navigator else { return }
        self.activeNavigator = nil
        pageTurnSuppressionToken = nil
        var context = WatchPageTurnSettings().watchContext
        context["currentBookTitle"] = ""
        context["currentBookProgress"] = 0.0
        updateApplicationContextSafely(context)
        // Keep the host running so the iPhone link survives; commands return
        // NAVIGATOR_NOT_READY until another Reader opens, and connected remotes
        // receive the closed-book push immediately.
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

    /// Update reading progress on the watch and connected remotes
    func updateProgress(title: String, progression: Double?) {
        self.currentBookTitle = title
        self.currentBookProgress = progression ?? 0.0
        broadcastLocalReaderState(throttled: true)

        guard watchAvailability == .ready || watchAvailability == .unreachable else { return }
        var context = WatchPageTurnSettings().watchContext
        context["currentBookTitle"] = title
        context["currentBookProgress"] = progression ?? 0.0

        updateApplicationContextSafely(context)
    }

    private func updateApplicationContextSafely(_ context: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        let installed = WatchAvailability.effectiveInstalled(
            reportedInstalled: session.isWatchAppInstalled,
            reachable: session.isReachable,
            hasReceivedLiveWatchTraffic: hasReceivedLiveWatchTraffic
        )
        guard session.activationState == .activated, session.isPaired, installed else { return }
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
        NotificationCenter.default.post(
            name: .watchPageTurnDidSucceed,
            object: origin
        )
    }

    @MainActor
    func handleCommand(
        _ command: PageCommand,
        origin: WatchPageTurnOrigin = .direct,
        completion: (([String: Any]) -> Void)? = nil
    ) {
        func replyWithoutTurning() {
            var payload = localStatusPayload(route: WatchPageTurnRoute.direct)
            payload["pageDirection"] = command.rawValue
            payload["didTurnPage"] = false
            completion?(payload)
        }

        // The Watch or iPhone Remote can pipeline taps before the animation finishes.
        // Allow up to four waiting taps while never replaying an unbounded crown backlog.
        guard !isPageTurnSuppressed, scheduledTurns < 5 else {
            replyWithoutTurning()
            return
        }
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
            guard generation == self.turnGeneration, !self.isPageTurnSuppressed,
                  ContinuousClock.now < deadline else {
                replyWithoutTurning()
                return
            }
            guard let navigator = self.activeNavigator,
                  WatchReaderAvailabilityPolicy.isReady(
                      hasNavigator: true,
                      applicationIsActive: readerApplicationIsActive
                  ) else {
                completion?(self.errorPayload(
                    route: WatchPageTurnRoute.direct,
                    code: WatchPageTurnErrorCode.navigatorNotReady,
                    message: "reader is not ready"
                ))
                return
            }

            var waitSlices = 0
            while PageTurnAnimator.isTurning(navigator: navigator),
                  waitSlices < 12,
                  generation == self.turnGeneration,
                  !self.isPageTurnSuppressed,
                  ContinuousClock.now < deadline {
                waitSlices += 1
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard generation == self.turnGeneration,
                  !self.isPageTurnSuppressed,
                  ContinuousClock.now < deadline,
                  self.activeNavigator === navigator else {
                replyWithoutTurning()
                return
            }

            var didReply = false
            @MainActor func completeOnce(_ succeeded: Bool) {
                guard !didReply else { return }
                didReply = true
                if succeeded {
                    self.markWatchTurnCompleted(origin: origin)
                }
                var payload = self.localStatusPayload(route: WatchPageTurnRoute.direct)
                payload["pageDirection"] = command.rawValue
                payload["didTurnPage"] = succeeded
                completion?(payload)
            }

            let direction: PageTurnDirection = command == .next ? .forward : .backward
            let finalSucceeded = await PageTurnAnimator.turn(
                navigator: navigator,
                direction: direction,
                onCommit: { succeeded in
                    completeOnce(succeeded)
                }
            )
            completeOnce(finalSucceeded)
        }
    }

    private func localStatusPayload(route: String) -> [String: Any] {
        [
            "status": "ok",
            "ok": true,
            "route": route,
            "target": PagePilotReaderHost.isMac ? "mac" : (PagePilotReaderHost.isSupported ? "ipad" : "iphone"),
            "readerReady": isReaderReady,
            "bookTitle": currentBookTitle,
            "bookProgress": currentBookProgress,
            "crownSensitivity": WatchPageTurnSettings().crownSensitivity
        ]
    }

    private func errorPayload(route: String, code: String, message: String) -> [String: Any] {
        [
            "status": "error",
            "ok": false,
            "route": route,
            "errorCode": code,
            "error": message
        ]
    }
}

extension WatchPageTurnService: WCSessionDelegate {
    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.updateWatchAvailability(session) }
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

    func sessionDidBecomeInactive(_ session: WCSession) {
        DispatchQueue.main.async { self.updateWatchAvailability(session) }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        DispatchQueue.main.async {
            self.watchActivation.finish()
            self.refreshWatchConnection()
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.updateWatchAvailability(session) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleMessage(message, replyHandler: nil)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handleMessage(message, replyHandler: replyHandler)
    }

    private func handleMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        // WCSession delivers on a background queue; hop to main for navigator / Pro state.
        DispatchQueue.main.async {
            self.handleMessageOnMain(message, replyHandler: replyHandler)
        }
    }

    @MainActor
    private func handleMessageOnMain(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        recordLiveWatchTraffic()
        guard let action = message["action"] as? String else {
            replyHandler?(["status": "ignored", "reason": "invalid message"])
            return
        }

        let targetRawValue = message["target"] as? String
        if targetRawValue == "auto", UIDevice.current.userInterfaceIdiom == .phone {
            handleUnifiedWatchMessage(action: action, message: message, replyHandler: replyHandler)
            return
        }
        let target = targetRawValue.flatMap(WatchPageTurnSettings.ControlTarget.init(rawValue:))
            ?? .iPhone

        switch action {
        case "status":
            switch target {
            case .iPad where UIDevice.current.userInterfaceIdiom == .phone:
                relayToSelectedIPad(.status, replyHandler: replyHandler)
            case .iPhone where UIDevice.current.userInterfaceIdiom == .phone:
                replyHandler?(localStatusPayload(route: WatchPageTurnRoute.direct))
            case .iPad where PagePilotReaderHost.isSupported:
                // Watch is always paired to iPhone, but keep this path for completeness.
                replyHandler?(localStatusPayload(route: WatchPageTurnRoute.direct))
            default:
                replyHandler?(["status": "ignored", "reason": "unsupported target"])
            }

        case "turnPage":
            guard let directionString = message["direction"] as? String,
                  let command = PageCommand(rawValue: directionString)
            else {
                replyHandler?(["status": "ignored", "reason": "invalid page command"])
                return
            }
            let commandID = message["commandId"] as? String

            switch target {
            case .iPad where UIDevice.current.userInterfaceIdiom == .phone:
                relayToSelectedIPad(.command, action: command, commandID: commandID) { [weak self] payload in
                    MainActor.assumeIsolated {
                        if payload["didTurnPage"] as? Bool == true {
                            self?.markWatchTurnCompleted(origin: .iPadRelay)
                        }
                        self?.recordActivity(
                            command, commandID: commandID, source: .watch, destination: .iPad, payload: payload
                        )
                    }
                    replyHandler?(payload)
                }
            case .iPhone where UIDevice.current.userInterfaceIdiom == .phone:
                guard isReaderReady else {
                    let payload = errorPayload(
                        route: WatchPageTurnRoute.direct,
                        code: WatchPageTurnErrorCode.navigatorNotReady,
                        message: "reader is not ready"
                    )
                    MainActor.assumeIsolated {
                        recordActivity(command, commandID: commandID, source: .watch, destination: .iPhone, payload: payload)
                    }
                    replyHandler?(payload)
                    return
                }
                guard shouldProcessCommand(id: commandID) else {
                    var payload = localStatusPayload(route: WatchPageTurnRoute.direct)
                    payload["pageDirection"] = command.rawValue
                    payload["didTurnPage"] = true
                    payload["duplicate"] = true
                    replyHandler?(payload)
                    return
                }
                handleCommand(command) { [weak self] payload in
                    MainActor.assumeIsolated {
                        self?.recordActivity(
                            command, commandID: commandID, source: .watch, destination: .iPhone, payload: payload
                        )
                    }
                    replyHandler?(payload)
                }
            case .iPad where PagePilotReaderHost.isSupported:
                // LAN path is primary; WCSession on iPad is rare. Do not require Pro here —
                // Pro is enforced on the iPhone relay entry point.
                guard isReaderReady else {
                    replyHandler?(errorPayload(
                        route: WatchPageTurnRoute.direct,
                        code: WatchPageTurnErrorCode.navigatorNotReady,
                        message: "reader is not ready"
                    ))
                    return
                }
                guard shouldProcessCommand(id: commandID) else {
                    var payload = localStatusPayload(route: WatchPageTurnRoute.direct)
                    payload["pageDirection"] = command.rawValue
                    payload["didTurnPage"] = true
                    payload["duplicate"] = true
                    replyHandler?(payload)
                    return
                }
                handleCommand(command, completion: replyHandler)
            default:
                replyHandler?(["status": "ignored", "reason": "unsupported target"])
            }

        default:
            replyHandler?(["status": "ignored", "reason": "unknown action"])
        }
    }

    /// Single-packet Watch <-> iPhone handler ("target": "auto") that cuts Watch BLE
    /// radio round-trips from 6-8 packets per turn down to 2 packets (1 request + 1 reply)
    /// while executing local iPhone and remote iPad turns concurrently.
    @MainActor
    private func handleUnifiedWatchMessage(
        action: String,
        message: [String: Any],
        replyHandler: (([String: Any]) -> Void)?
    ) {
        switch action {
        case "status":
            let local = localStatusPayload(route: WatchPageTurnRoute.direct)
            let decision = WatchUnifiedRelayPolicy.statusDecision(
                hasSelectedTarget: PagePilotNearbySelectionStore.selectedTarget() != nil,
                hasProAccess: ProPurchaseManager.shared.hasProAccess,
                localReaderReady: isReaderReady,
                isIPadLinkConnected: isIPadLinkConnected
            )
            switch decision {
            case .skipImmediate(let code):
                if !isReaderReady, PagePilotNearbySelectionStore.selectedTarget() != nil {
                    prepareIPadRelay()
                }
                let skipped = errorPayload(
                    route: WatchPageTurnRoute.iPhoneRelay,
                    code: code,
                    message: code
                )
                replyHandler?(["unified": true, "iphone": local, "ipad": skipped])
                return
            case .useCachedSnapshotOrSkip:
                let ipadPayload: [String: Any]
                if isIPadLinkConnected, let snap = latestIPadSnapshot, snap.ok {
                    ipadPayload = [
                        "status": "ok",
                        "ok": true,
                        "route": WatchPageTurnRoute.iPhoneRelay,
                        "target": "ipad",
                        "readerReady": snap.readerReady,
                        "bookTitle": snap.bookTitle,
                        "bookProgress": snap.bookProgress
                    ]
                } else {
                    ipadPayload = errorPayload(
                        route: WatchPageTurnRoute.iPhoneRelay,
                        code: WatchPageTurnErrorCode.iPadNotFound,
                        message: WatchPageTurnErrorCode.iPadNotFound
                    )
                }
                replyHandler?(["unified": true, "iphone": local, "ipad": ipadPayload])
                return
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
            let group = DispatchGroup()
            var iPhoneReply: [String: Any] = [:]
            var iPadReply: [String: Any] = [:]

            group.enter()
            if isReaderReady {
                if !shouldProcessCommand(id: commandID) {
                    var payload = localStatusPayload(route: WatchPageTurnRoute.direct)
                    payload["pageDirection"] = command.rawValue
                    payload["didTurnPage"] = true
                    payload["duplicate"] = true
                    iPhoneReply = payload
                    group.leave()
                } else {
                    handleCommand(command) { [weak self] payload in
                        MainActor.assumeIsolated {
                            self?.recordActivity(command, commandID: commandID, source: .watch, destination: .iPhone, payload: payload)
                            iPhoneReply = payload
                            group.leave()
                        }
                    }
                }
            } else {
                let payload = errorPayload(
                    route: WatchPageTurnRoute.direct,
                    code: WatchPageTurnErrorCode.navigatorNotReady,
                    message: "reader is not ready"
                )
                recordActivity(command, commandID: commandID, source: .watch, destination: .iPhone, payload: payload)
                iPhoneReply = payload
                group.leave()
            }

            group.enter()
            let turnDecision = WatchUnifiedRelayPolicy.turnDecision(
                hasSelectedTarget: PagePilotNearbySelectionStore.selectedTarget() != nil,
                hasProAccess: ProPurchaseManager.shared.hasProAccess,
                localReaderReady: isReaderReady,
                isIPadLinkConnected: isIPadLinkConnected,
                iPadReaderReady: latestIPadSnapshot?.readerReady == true
            )
            switch turnDecision {
            case .skipImmediate(let code):
                if !isReaderReady, code == WatchPageTurnErrorCode.iPadNotFound {
                    prepareIPadRelay()
                }
                iPadReply = errorPayload(
                    route: WatchPageTurnRoute.iPhoneRelay,
                    code: code,
                    message: code
                )
                group.leave()
            case .useCachedSnapshotOrSkip:
                iPadReply = errorPayload(
                    route: WatchPageTurnRoute.iPhoneRelay,
                    code: WatchPageTurnErrorCode.navigatorNotReady,
                    message: WatchPageTurnErrorCode.navigatorNotReady
                )
                group.leave()
            case .relayWithDeadline(let seconds):
                relayToSelectedIPadBounded(.command, action: command, commandID: commandID, deadline: seconds) { [weak self] payload in
                    DispatchQueue.main.async {
                        if payload["didTurnPage"] as? Bool == true {
                            self?.markWatchTurnCompleted(origin: .iPadRelay)
                        }
                        self?.recordActivity(command, commandID: commandID, source: .watch, destination: .iPad, payload: payload)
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
}

#if DEBUG
import Network

/// Device QA without hands on the iPhone: launched with `-PagePilotPeerSoak`,
/// the iPhone turns the selected iPad's page every few seconds and writes one
/// line per attempt to Documents/peer-soak.log, including whether Wi-Fi had a
/// network at that moment, so links can be checked across Wi-Fi changes.
/// `-PagePilotPeerSoakCount N` sets the number of turns (default 120).
/// Driven by scripts/peer-link-soak.sh.
private enum PagePilotPeerSoakTest {
    private static var started = false
    private static let pathMonitor = NWPathMonitor()
    private static var wifiJoined = false
    private static var turnCount = 120

    private static var logURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("peer-soak.log")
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
        guard iteration <= turnCount else {
            log("soak done")
            return
        }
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
            let linked = WatchPageTurnService.shared.isIPadLinkConnected
            let ok = payload["ok"] as? Bool == true
            let detail = ok ? "turned=\(payload["didTurnPage"] as? Bool == true)" : "error=\(payload["error"] ?? payload["errorCode"] ?? "?")"
            log("#\(iteration) \(command.rawValue) ok=\(ok) \(ms)ms linked=\(linked) wifiNetwork=\(wifiJoined) \(detail)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                run(iteration: iteration + 1)
            }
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
