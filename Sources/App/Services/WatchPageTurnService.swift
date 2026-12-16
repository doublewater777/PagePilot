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
        // A visible Mac reader remains controllable when another app has focus.
        if PagePilotReaderHost.isMac {
            return UIApplication.shared.connectedScenes.contains {
                $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
            }
        }
        return UIApplication.shared.applicationState == .active
    }

    private var watchActivation = WatchSessionActivation()
    private var canRetryWatchActivation = false
    private let commandDedupWindow: TimeInterval = 8.0
    private var recentCommandIDs: [String: Date] = [:]
    private var lifecycleObservers: [NSObjectProtocol] = []

    private override init() {
        super.init()
        PagePilotPeerHost.shared.onStateChange = { [weak self] state in
            self?.peerHostState = state
        }
        PagePilotPeerClient.shared.onConnectionChange = { [weak self] connected in
            self?.isIPadLinkConnected = connected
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
                self?.turnGeneration += 1
                // A socket may not survive suspension. Watch commands that wake
                // the app reconnect on demand instead of waiting on a dead link.
                if UIDevice.current.userInterfaceIdiom == .phone {
                    PagePilotPeerClient.shared.reset()
                }
            },
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.refreshWatchConnection()
            },
            center.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                if PagePilotReaderHost.isSupported {
                    self?.enableIPadRelay()
                } else {
                    self?.prepareIPadRelay()
                }
            }
        ]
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

    private func updateWatchAvailability(_ session: WCSession) {
        let next = WatchAvailability.resolve(
            activation: session.activationState, pending: watchActivation.isPending,
            paired: session.isPaired, installed: session.isWatchAppInstalled, reachable: session.isReachable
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
                payload["didTurnPage"] = false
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

        // A Watch command may wake a suspended iPhone; finish the relay first.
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
                replyHandler?(payload)
            case .failure(let error):
                replyHandler?(self.errorPayload(
                    route: WatchPageTurnRoute.iPhoneRelay,
                    code: error.watchErrorCode,
                    message: "Reader relay failed: \(error.rawValue)"
                ))
            }
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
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
        // advertises the open book so the iPhone list can show it.
        if PagePilotReaderHost.isSupported {
            enableIPadRelay()
        }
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
        // NAVIGATOR_NOT_READY until another Reader opens.
        if PagePilotReaderHost.isSupported {
            PagePilotPeerHost.shared.update(advertisement: currentAdvertisement)
        }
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

    /// Update reading progress on the watch
    func updateProgress(title: String, progression: Double?) {
        self.currentBookTitle = title
        self.currentBookProgress = progression ?? 0.0

        guard watchAvailability == .ready || watchAvailability == .unreachable else { return }
        var context = WatchPageTurnSettings().watchContext
        context["currentBookTitle"] = title
        context["currentBookProgress"] = progression ?? 0.0

        updateApplicationContextSafely(context)
    }

    private func updateApplicationContextSafely(_ context: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext(context)
        } catch let error as WCError where error.code == .watchAppNotInstalled {
            // Expected when the Watch app is not installed; no need to log.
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

        // The Watch can send the next tap before the animation finishes.
        // Allow two waiting taps, but never replay a long crown backlog.
        guard !isPageTurnSuppressed, scheduledTurns < 3 else {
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
            let succeeded: Bool
            switch command {
            case .next:
                succeeded = await PageTurnAnimator.turn(navigator: navigator, direction: .forward)
            case .prev:
                succeeded = await PageTurnAnimator.turn(navigator: navigator, direction: .backward)
            }

            if succeeded {
                self.recordSuccessfulWatchPageTurn(origin: origin)
            }

            var payload = self.localStatusPayload(route: WatchPageTurnRoute.direct)
            payload["pageDirection"] = command.rawValue
            payload["didTurnPage"] = succeeded
            completion?(payload)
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
        guard let action = message["action"] as? String else {
            replyHandler?(["status": "ignored", "reason": "invalid message"])
            return
        }

        let targetRawValue = message["target"] as? String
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
                handleCommand(command, completion: replyHandler)
            default:
                replyHandler?(["status": "ignored", "reason": "unsupported target"])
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
