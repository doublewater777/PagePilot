import Foundation
import WatchConnectivity

final class WatchConnectivityManager: NSObject, ObservableObject {
    static let shared = WatchConnectivityManager()

    @Published var isReachable = false
    @Published private(set) var isConnecting = true
    @Published var relayReachable = false
    @Published var crownSensitivity: Double
    @Published var bookTitle: String = ""
    @Published var bookProgress: Double = 0.0
    @Published var readerReady = false
    @Published var activeReaderCount = 0
    @Published var hasReceivedStatus = false
    @Published var doubleTapPageTurn = true
    @Published var remoteControlStyle: RemoteTurnControlStyle = .blindTap
    @Published var readingSessionStartedAt: Date?
    @Published var readingSessionStartProgress: Double = 0.0
    @Published private(set) var watchPageTurnCount: Int = 0
    @Published var lastError: String = ""
    @Published var lastStatusOK: Date? = nil

    var shouldShowCrownHint: Bool { watchPageTurnCount < 3 }
    var isRelayConnected: Bool { relayReachable || hasRecentRelaySuccess }
    var prefersIPadIdleHint: Bool { isRelayConnected && !routingState.iPhoneAppActive }

    private struct UnifiedCommandRequest {
        let message: [String: Any]
        let command: PageCommand
        let commandID: String
        let iPhoneToken: WatchResponseToken
        let iPadToken: WatchResponseToken
    }

    private let relayGraceInterval: TimeInterval = 10.0
    private let initialConnectionGraceInterval: TimeInterval = 5.0
    private let transientDisconnectGraceInterval: TimeInterval = 1.8
    private let liveReplyGraceInterval: TimeInterval = 15.0

    private var lastLiveReplyAt: Date?
    private var isAppActive = true
    private var activationResetWorkItem: DispatchWorkItem?
    private var isStatusPollInFlight = false
    private var statusPollResetWorkItem: DispatchWorkItem?
    private var inFlightCommandCount = 0
    private var statusPollTimer: Timer?
    private var connectionGraceWorkItem: DispatchWorkItem?
    private var reconnectGraceWorkItem: DispatchWorkItem?
    private var isRecoveringReachability = false
    private var hasFinishedInitialConnectionAttempt = false
    private var coldStartCommandBuffer = WatchColdStartCommandBuffer()
    private var hasAuthoritativeReadingSessionState = false
    private var activation = WatchSessionActivation()
    private var responseEpoch = WatchResponseEpoch()
    private var commandOutcomeState = WatchCommandOutcomeState()
    private var routingState = WatchReaderRoutingState()
    private var hasConnectedIPadThisSession = false
    private var bookMetadata: [WatchReaderDestination: (title: String, progress: Double)] = [:]

    private lazy var commandQueue = ThrottledCommandQueue(interval: 0.035, queue: .main) { [weak self] command, completion in
        self?.performSend(command, completion: completion)
    }

    private override init() {
        let defaults = UserDefaults.standard
        crownSensitivity = max(defaults.double(forKey: "watch_crown_sensitivity"), WatchCrownTurnAccumulator.defaultBaseThreshold)
        if let dt = defaults.object(forKey: "watch_double_tap_page_turn") as? Bool { doubleTapPageTurn = dt }
        let turnCount = defaults.integer(forKey: "watch_page_turn_count")
        watchPageTurnCount = turnCount
        let hasLegacy = defaults.object(forKey: "watch_double_tap_page_turn") != nil
            || defaults.object(forKey: "watch_crown_sensitivity") != nil
        remoteControlStyle = RemoteTurnControlStyle.resolveWatchInitialStyle(
            savedRawStyle: defaults.string(forKey: RemoteTurnControlStyle.watchContextKey),
            watchPageTurnCount: turnCount,
            hasSavedLegacyWatchSetting: hasLegacy
        )
        super.init()
        activateSession()
    }

    private var transportReachable: Bool {
        let session = WCSession.default
        return session.activationState == .activated && session.isReachable
    }

    private var hasRecentLiveReply: Bool {
        lastLiveReplyAt.map { Date().timeIntervalSince($0) < liveReplyGraceInterval } ?? false
    }

    private var effectiveTransportReachable: Bool {
        let session = WCSession.default
        return session.activationState == .activated && (session.isReachable || hasRecentLiveReply)
    }

    private var hasRecentRelaySuccess: Bool {
        lastStatusOK.map { Date().timeIntervalSince($0) < relayGraceInterval } ?? false
    }

    private var unavailableHint: String {
        let session = WCSession.default
        if session.activationState == .activated {
            if session.iOSDeviceNeedsUnlockAfterRebootForReachability { return localized("watch.error.unlockIPhone") }
            if !session.isCompanionAppInstalled { return localized("watch.error.installOnIPhone") }
        }
        return localized("watch.error.openIPhone")
    }

    private func markLiveReplyReceived() {
        lastLiveReplyAt = Date()
        completeInitialConnection()
    }

    private func scheduleWork(_ slot: inout DispatchWorkItem?, after delay: TimeInterval, _ action: @escaping (WatchConnectivityManager) -> Void) {
        slot?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            action(self)
        }
        slot = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelWork(_ slot: inout DispatchWorkItem?) {
        slot?.cancel()
        slot = nil
    }

    private func recordPageTurnCount() {
        guard watchPageTurnCount < 3 else { return }
        watchPageTurnCount += 1
        UserDefaults.standard.set(watchPageTurnCount, forKey: "watch_page_turn_count")
    }

    private func applyCrownSensitivity(_ value: Double) {
        let clamped = max(value, WatchCrownTurnAccumulator.defaultBaseThreshold)
        crownSensitivity = clamped
        UserDefaults.standard.set(clamped, forKey: "watch_crown_sensitivity")
    }

    private func activateSession() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        startInitialConnectionGracePeriod()
        startPolling()
        activateIfNeeded()
        if session.activationState == .activated {
            updateSettings(from: session.receivedApplicationContext)
        }
    }

    private func activateIfNeeded() {
        let session = WCSession.default
        guard activation.beginIfNeeded(session.activationState) else { return }
        scheduleWork(&activationResetWorkItem, after: 4.0) {
            $0.activationResetWorkItem = nil
            $0.activation.finish()
        }
        session.activate()
    }

    func handleScenePhaseChange(isActive: Bool) {
        isAppActive = isActive
        if isActive {
            activateIfNeeded()
            refreshConnectionStatus()
        } else {
            stopPolling()
            cancelTransientReconnectGrace()
        }
    }

    func refreshConnectionStatus() {
        refreshStatusPolling()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.60) { [weak self] in
            guard let self, !self.hasReceivedStatus, !self.isStatusPollInFlight, self.inFlightCommandCount == 0 else { return }
            self.pollStatus()
        }
    }

    private func updateSettings(from context: [String: Any]) {
        if let sensitivity = context["watch_crown_sensitivity"] as? Double { applyCrownSensitivity(sensitivity) }
        if let doubleTap = context["watch_double_tap_page_turn"] as? Bool {
            doubleTapPageTurn = doubleTap
            UserDefaults.standard.set(doubleTap, forKey: "watch_double_tap_page_turn")
        }
        if let rawStyle = context[RemoteTurnControlStyle.watchContextKey] as? String,
           let style = RemoteTurnControlStyle(rawValue: rawStyle) {
            remoteControlStyle = style
            UserDefaults.standard.set(style.rawValue, forKey: RemoteTurnControlStyle.watchContextKey)
        }
        if let title = context["currentBookTitle"] as? String {
            bookMetadata[.iPhone, default: ("", 0.0)].title = title
        }
        if let progress = context["currentBookProgress"] as? Double {
            bookMetadata[.iPhone, default: ("", 0.0)].progress = progress
        }
        _ = applyReadingSessionContext(context)
        recomputeAggregateReaderState()
        refreshVisibleError()
        refreshStatusPolling()
    }

    func sendCommand(_ command: PageCommand) {
        let session = WCSession.default
        guard session.activationState == .activated else {
            activateIfNeeded()
            coldStartCommandBuffer.storeIfEmpty(command)
            lastError = ""
            startInitialConnectionGracePeriod()
            return
        }
        guard session.isCompanionAppInstalled else {
            beginTransientReconnectGrace(buffering: command)
            return
        }
        if !effectiveTransportReachable {
            isRecoveringReachability = true
            lastError = ""
        }
        cancelTransientReconnectGrace()
        commandQueue.enqueue(command)
        recordPageTurnCount()
    }

    private func beginTransientReconnectGrace(buffering command: PageCommand? = nil) {
        if let command { coldStartCommandBuffer.storeIfEmpty(command) }
        guard reconnectGraceWorkItem == nil else {
            nudgeCompanionWake()
            return
        }
        isRecoveringReachability = true
        lastError = ""
        nudgeCompanionWake()

        scheduleWork(&reconnectGraceWorkItem, after: transientDisconnectGraceInterval) { manager in
            manager.reconnectGraceWorkItem = nil
            manager.isRecoveringReachability = false
            if manager.effectiveTransportReachable {
                manager.completeInitialConnection()
                manager.refreshConnectionStatus()
                return
            }
            manager.coldStartCommandBuffer.clear()
            manager.invalidateTransportState(error: manager.unavailableHint)
        }
    }

    private func cancelTransientReconnectGrace() {
        cancelWork(&reconnectGraceWorkItem)
        isRecoveringReachability = false
    }

    private func dispatchUnifiedReply(
        _ reply: [String: Any],
        onIPhone: ([String: Any]) -> Void,
        onIPad: ([String: Any]) -> Void,
        legacyIPadFallback: () -> Void = {},
        legacyBothFallback: () -> Void = {}
    ) {
        switch WatchUnifiedReplyResolution.resolve(reply) {
        case .unified:
            if let ip = reply["iphone"] as? [String: Any] { onIPhone(ip) }
            if let pd = reply["ipad"] as? [String: Any] { onIPad(pd) }
        case .legacyIPhoneHandledOnlyFanOutIPad:
            onIPhone(reply)
            legacyIPadFallback()
        case .legacyIgnoredFanOutBoth:
            legacyBothFallback()
        }
    }

    private func nudgeCompanionWake() {
        guard isAppActive, !isStatusPollInFlight, inFlightCommandCount == 0 else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isCompanionAppInstalled else { return }
        session.sendMessage(["action": "status", "target": "auto"], replyHandler: { [weak self] reply in
            DispatchQueue.main.async {
                guard let self else { return }
                self.markLiveReplyReceived()
                self.dispatchUnifiedReply(
                    reply,
                    onIPhone: { self.handleStatusReply($0, from: .iPhone) },
                    onIPad: { self.handleStatusReply($0, from: .iPad) }
                )
            }
        }, errorHandler: { _ in })
    }

    private func startInitialConnectionGracePeriod() {
        guard !hasFinishedInitialConnectionAttempt, connectionGraceWorkItem == nil else { return }
        isConnecting = true
        lastError = ""
        scheduleWork(&connectionGraceWorkItem, after: initialConnectionGraceInterval) { manager in
            if manager.effectiveTransportReachable {
                manager.completeInitialConnection()
                manager.refreshConnectionStatus()
                return
            }
            manager.connectionGraceWorkItem = nil
            manager.hasFinishedInitialConnectionAttempt = true
            manager.isConnecting = false
            manager.coldStartCommandBuffer.clear()
            manager.invalidateTransportState(error: manager.unavailableHint)
        }
    }

    private func completeInitialConnection() {
        cancelTransientReconnectGrace()
        hasFinishedInitialConnectionAttempt = true
        isReachable = true
        isConnecting = false
        cancelWork(&connectionGraceWorkItem)

        if let command = coldStartCommandBuffer.takeIfReachable(true) {
            commandQueue.enqueue(command)
            recordPageTurnCount()
        }
    }

    private func performSend(_ command: PageCommand, completion: @escaping () -> Void) {
        let commandID = UUID().uuidString
        commandOutcomeState.begin(commandID: commandID)
        refreshVisibleError()

        var message = command.message
        message["target"] = "auto"
        message["commandId"] = commandID
        if readerReady, let originKey = RemotePositionKey.make(title: bookTitle, progress: bookProgress) {
            message["originPositionKey"] = originKey
        }
        let request = UnifiedCommandRequest(
            message: message,
            command: command,
            commandID: commandID,
            iPhoneToken: responseEpoch.beginRequest(to: .iPhone, kind: .command),
            iPadToken: responseEpoch.beginRequest(to: .iPad, kind: .command)
        )
        inFlightCommandCount += 1
        sendUnifiedCommandMessage(request, retryDelays: [0.20, 0.45])
        completion()
    }

    private func sendUnifiedCommandMessage(_ request: UnifiedCommandRequest, retryDelays: [TimeInterval]) {
        var settled = false
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, !settled else { return }
            settled = true
            self.handleUnifiedCommandFailure(request, retryDelays: retryDelays)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: watchdog)

        WCSession.default.sendMessage(
            request.message,
            replyHandler: { [weak self] reply in
                DispatchQueue.main.async {
                    guard let self, !settled else { return }
                    settled = true
                    watchdog.cancel()
                    self.inFlightCommandCount = max(0, self.inFlightCommandCount - 1)
                    self.markLiveReplyReceived()
                    self.dispatchUnifiedReply(
                        reply,
                        onIPhone: { self.handleWatchConnectivityReply($0, from: .iPhone, token: request.iPhoneToken, commandID: request.commandID) },
                        onIPad: { self.handleWatchConnectivityReply($0, from: .iPad, token: request.iPadToken, commandID: request.commandID) },
                        legacyIPadFallback: { self.send(request.command, to: .iPad, commandID: request.commandID) },
                        legacyBothFallback: {
                            self.send(request.command, to: .iPhone, commandID: request.commandID)
                            self.send(request.command, to: .iPad, commandID: request.commandID)
                        }
                    )
                }
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, !settled else { return }
                    settled = true
                    watchdog.cancel()
                    self.handleUnifiedCommandFailure(request, retryDelays: retryDelays)
                }
            }
        )
    }

    private func isCurrent(_ request: UnifiedCommandRequest) -> Bool {
        responseEpoch.accepts(request.iPhoneToken, transportReachable: true)
            || responseEpoch.accepts(request.iPadToken, transportReachable: true)
    }

    private func handleUnifiedCommandFailure(_ request: UnifiedCommandRequest, retryDelays: [TimeInterval]) {
        if let nextDelay = retryDelays.first, WCSession.default.activationState == .activated, isCurrent(request) {
            let remaining = Array(retryDelays.dropFirst())
            DispatchQueue.main.asyncAfter(deadline: .now() + nextDelay) { [weak self] in
                guard let self else { return }
                guard self.isCurrent(request), WCSession.default.activationState == .activated else {
                    self.inFlightCommandCount = max(0, self.inFlightCommandCount - 1)
                    return
                }
                self.sendUnifiedCommandMessage(request, retryDelays: remaining)
            }
            return
        }
        inFlightCommandCount = max(0, inFlightCommandCount - 1)
        if !transportReachable { lastLiveReplyAt = nil }
        applySendFailure(to: .iPhone, token: request.iPhoneToken, commandID: request.commandID)
        applySendFailure(to: .iPad, token: request.iPadToken, commandID: request.commandID)
    }

    private func send(_ command: PageCommand, to destination: WatchReaderDestination, commandID: String) {
        var message = command.message
        message["target"] = destination.rawValue
        message["commandId"] = commandID
        let token = responseEpoch.beginRequest(to: destination, kind: .command)
        WCSession.default.sendMessage(
            message,
            replyHandler: { [weak self] reply in
                self?.handleWatchConnectivityReply(reply, from: destination, token: token, commandID: commandID)
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    self?.applySendFailure(to: destination, token: token, commandID: commandID)
                }
            }
        )
    }

    private func invalidateTransportState(error: String) {
        responseEpoch.invalidateTransport()
        commandOutcomeState.reset()
        lastLiveReplyAt = nil
        isStatusPollInFlight = false
        cancelWork(&statusPollResetWorkItem)
        inFlightCommandCount = 0
        routingState.invalidateForTransportFailure(error: error)
        hasConnectedIPadThisSession = false
        isReachable = false
        hasReceivedStatus = false
        relayReachable = false
        lastStatusOK = nil
        recomputeAggregateReaderState()
        refreshVisibleError()
    }

    private func applySendFailure(to destination: WatchReaderDestination, token: WatchResponseToken, commandID: String) {
        if !transportReachable {
            guard responseEpoch.belongsToCurrentTransport(token) else { return }
            invalidateTransportState(error: localized("watch.error.sendFailed"))
            return
        }
        guard responseEpoch.accepts(token, transportReachable: true) else { return }
        commandOutcomeState.recordFailure(commandID: commandID, destination: destination, error: localized("watch.error.sendFailed"))
        if destination == .iPad { markRelayFailure() }
        if transportReachable && inFlightCommandCount == 0 { pollStatus(for: destination) }
        refreshVisibleError()
    }

    private func startPolling() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.statusPollTimer == nil else { return }
            self.statusPollTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
                self?.pollStatus()
            }
        }
    }

    private func stopPolling() {
        DispatchQueue.main.async {
            self.statusPollTimer?.invalidate()
            self.statusPollTimer = nil
        }
    }

    private func refreshStatusPolling() {
        DispatchQueue.main.async {
            self.startPolling()
            self.pollStatus()
        }
    }

    private func finishStatusPoll() {
        isStatusPollInFlight = false
        cancelWork(&statusPollResetWorkItem)
    }

    private func pollStatus() {
        activateIfNeeded()
        guard isAppActive, !isStatusPollInFlight, inFlightCommandCount == 0 else { return }

        let session = WCSession.default
        let canAttemptWakePoll = session.activationState == .activated && session.isCompanionAppInstalled
        guard effectiveTransportReachable || canAttemptWakePoll else {
            if isConnecting || isRecoveringReachability { return }
            invalidateTransportState(error: unavailableHint)
            return
        }

        if transportReachable && (!isReachable || isConnecting || isRecoveringReachability) {
            completeInitialConnection()
        }

        isStatusPollInFlight = true
        scheduleWork(&statusPollResetWorkItem, after: 2.5) {
            $0.isStatusPollInFlight = false
            $0.statusPollResetWorkItem = nil
        }

        let iPhoneToken = responseEpoch.beginRequest(to: .iPhone, kind: .status)
        let iPadToken = responseEpoch.beginRequest(to: .iPad, kind: .status)
        WCSession.default.sendMessage(
            ["action": "status", "target": "auto"],
            replyHandler: { [weak self] reply in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.finishStatusPoll()
                    self.markLiveReplyReceived()
                    self.dispatchUnifiedReply(
                        reply,
                        onIPhone: { self.handleWatchConnectivityReply($0, from: .iPhone, token: iPhoneToken) },
                        onIPad: { self.handleWatchConnectivityReply($0, from: .iPad, token: iPadToken) },
                        legacyIPadFallback: { self.pollStatus(for: .iPad) },
                        legacyBothFallback: {
                            self.pollStatus(for: .iPhone)
                            self.pollStatus(for: .iPad)
                        }
                    )
                }
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.finishStatusPoll()
                    if !self.transportReachable {
                        self.lastLiveReplyAt = nil
                        guard self.responseEpoch.belongsToCurrentTransport(iPhoneToken) else { return }
                        self.beginTransientReconnectGrace()
                        return
                    }
                    if self.responseEpoch.accepts(iPhoneToken, transportReachable: true) { self.routingState.iPhoneReady = false }
                    if self.responseEpoch.accepts(iPadToken, transportReachable: true) {
                        self.markRelayFailure()
                        self.routingState.iPadReady = false
                    }
                    self.recomputeAggregateReaderState()
                    self.refreshVisibleError()
                }
            }
        )
    }

    private func pollStatus(for destination: WatchReaderDestination) {
        let token = responseEpoch.beginRequest(to: destination, kind: .status)
        WCSession.default.sendMessage(
            ["action": "status", "target": destination.rawValue],
            replyHandler: { [weak self] reply in
                self?.handleWatchConnectivityReply(reply, from: destination, token: token)
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !self.effectiveTransportReachable {
                        guard self.responseEpoch.belongsToCurrentTransport(token) else { return }
                        self.invalidateTransportState(error: self.unavailableHint)
                        return
                    }
                    guard self.responseEpoch.accepts(token, transportReachable: true) else { return }
                    switch destination {
                    case .iPhone: self.routingState.iPhoneReady = false
                    case .iPad:
                        self.markRelayFailure()
                        self.routingState.iPadReady = false
                    }
                    self.recomputeAggregateReaderState()
                    self.refreshVisibleError()
                }
            }
        )
    }

    private func handleWatchConnectivityReply(
        _ reply: [String: Any],
        from destination: WatchReaderDestination,
        token: WatchResponseToken,
        commandID: String? = nil
    ) {
        DispatchQueue.main.async {
            self.markLiveReplyReceived()
            guard self.responseEpoch.accepts(token, transportReachable: true) else { return }
            if token.kind == .command {
                guard let commandID else { return }
                self.handleCommandReply(reply, from: destination, commandID: commandID)
            } else {
                self.handleStatusReply(reply, from: destination)
            }
        }
    }

    private func handleCommandReply(_ reply: [String: Any], from destination: WatchReaderDestination, commandID: String) {
        if let error = reply["error"] as? String {
            let errorCode = reply["errorCode"] as? String
            let shouldSuppressIPadError = destination == .iPad
                && isRelayConnectivityError(errorCode)
                && !WatchReaderRoutingState.shouldSurfaceIPadRelayError(
                    iPhoneAppActive: routingState.iPhoneAppActive,
                    hasConnectedIPadThisSession: hasConnectedIPadThisSession
                )
            commandOutcomeState.recordFailure(
                commandID: commandID,
                destination: destination,
                error: shouldSuppressIPadError ? "" : errorMessage(code: errorCode, error: error),
                code: shouldSuppressIPadError ? "NAVIGATOR_NOT_READY" : errorCode
            )
            switch (destination, errorCode) {
            case (.iPhone, "NAVIGATOR_NOT_READY"):
                routingState.iPhoneReady = false
                routingState.iPhoneError = ""
                recomputeAggregateReaderState()
            case (.iPhone, _):
                pollStatus(for: .iPhone)
            case (.iPad, "NAVIGATOR_NOT_READY"):
                routingState.iPadReady = false
                markRelaySuccess(clearError: false)
                recomputeAggregateReaderState()
            case (.iPad, "IPAD_NOT_SELECTED"):
                routingState.iPadReady = false
                hasConnectedIPadThisSession = false
                lastStatusOK = nil
                relayReachable = false
                routingState.iPadError = ""
                recomputeAggregateReaderState()
            case (.iPad, "PRO_REQUIRED"):
                routingState.iPadReady = false
                routingState.iPadError = ""
                markRelayFailure()
                recomputeAggregateReaderState()
            case (.iPad, _) where isRelayConnectivityError(errorCode):
                routingState.iPadReady = false
                if shouldSuppressIPadError { routingState.iPadError = "" }
                markRelayFailure()
                recomputeAggregateReaderState()
            case (.iPad, _):
                pollStatus(for: .iPad)
            }
            refreshVisibleError()
            return
        }

        commandOutcomeState.recordSuccess(commandID: commandID, destination: destination)
        hasReceivedStatus = true
        if destination == .iPad { markRelaySuccess(clearError: false) }
        applyStatusPayload(reply, from: destination)
        refreshVisibleError()
    }

    private func handleStatusReply(_ reply: [String: Any], from destination: WatchReaderDestination) {
        hasReceivedStatus = true
        if let error = reply["error"] as? String {
            let errorCode = reply["errorCode"] as? String
            switch (destination, errorCode) {
            case (.iPhone, "NAVIGATOR_NOT_READY"):
                routingState.iPhoneReady = false
                routingState.iPhoneError = ""
            case (.iPhone, _):
                routingState.iPhoneReady = false
                routingState.iPhoneError = errorMessage(code: errorCode, error: error)
            case (.iPad, "NAVIGATOR_NOT_READY"):
                routingState.iPadReady = false
                markRelaySuccess()
            case (.iPad, "IPAD_NOT_SELECTED"):
                routingState.iPadReady = false
                hasConnectedIPadThisSession = false
                lastStatusOK = nil
                relayReachable = false
                routingState.iPadError = ""
            case (.iPad, "PRO_REQUIRED"):
                routingState.iPadReady = false
                routingState.iPadError = ""
                markRelayFailure()
            case (.iPad, _) where isRelayConnectivityError(errorCode):
                routingState.iPadReady = false
                let shouldShow = WatchReaderRoutingState.shouldSurfaceIPadRelayError(
                    iPhoneAppActive: routingState.iPhoneAppActive,
                    hasConnectedIPadThisSession: hasConnectedIPadThisSession
                )
                routingState.iPadError = shouldShow ? errorMessage(code: errorCode, error: error) : ""
                markRelayFailure()
            case (.iPad, _):
                routingState.iPadReady = false
                routingState.iPadError = errorMessage(code: errorCode, error: error)
            }
            recomputeAggregateReaderState()
            refreshVisibleError()
            return
        }

        switch destination {
        case .iPhone: routingState.iPhoneError = ""
        case .iPad:
            routingState.iPadError = ""
            markRelaySuccess()
        }
        applyStatusPayload(reply, from: destination)
        refreshVisibleError()
    }

    private func markRelaySuccess(clearError: Bool = true) {
        relayReachable = true
        hasConnectedIPadThisSession = true
        lastStatusOK = Date()
        if clearError { routingState.iPadError = "" }
    }

    private func markRelayFailure() {
        guard !hasRecentRelaySuccess else { return }
        relayReachable = false
    }

    private func isRelayConnectivityError(_ errorCode: String?) -> Bool {
        errorCode == "IPAD_NOT_FOUND" || errorCode == "RELAY_TIMEOUT"
    }

    private func errorMessage(code: String?, error: String) -> String {
        if let hint = WatchReaderRoutingState.relayHintKey(for: code) { return localized(hint) }
        switch code {
        case "INVALID_COMMAND": return localized("watch.error.generic")
        case "NAVIGATOR_NOT_READY", "PRO_REQUIRED": return ""
        default: return error.localizedCaseInsensitiveContains("reader") ? "" : localized("watch.error.generic")
        }
    }

    private func applyStatusPayload(_ json: [String: Any], from destination: WatchReaderDestination) {
        let wasReaderReady = readerReady
        let ready = (json["readerReady"] as? Bool) ?? ((json["bookTitle"] as? String)?.isEmpty == false)
        switch destination {
        case .iPhone:
            routingState.iPhoneReady = ready
            if let appActive = json["appActive"] as? Bool {
                routingState.iPhoneAppActive = appActive
                if appActive {
                    routingState.iPadError = ""
                    if commandOutcomeState.allRoutesFailed { commandOutcomeState.reset() }
                }
            }
            if ready {
                // User is actively reading on iPhone: clear stale iPad relay state so exiting the book never flashes an iPad warning.
                hasConnectedIPadThisSession = false
                routingState.iPadError = ""
                if !routingState.iPadReady {
                    relayReachable = false
                    lastStatusOK = nil
                }
            }
            _ = applyReadingSessionContext(json)
        case .iPad:
            routingState.iPadReady = ready
        }
        if routingState.readerReady {
            // Once any reader is ready, clear latched failure from an earlier idle tap so the book header shows immediately.
            commandOutcomeState.reset()
        }
        if let title = json["bookTitle"] as? String { bookMetadata[destination, default: ("", 0.0)].title = title }
        if let progress = json["bookProgress"] as? Double { bookMetadata[destination, default: ("", 0.0)].progress = progress }
        if let sensitivity = json["crownSensitivity"] as? Double { applyCrownSensitivity(sensitivity) }
        recomputeAggregateReaderState(wasReaderReady: wasReaderReady)
    }

    private func recomputeAggregateReaderState(wasReaderReady: Bool? = nil) {
        let previousReady = wasReaderReady ?? readerReady
        activeReaderCount = routingState.activeReaderCount
        readerReady = routingState.readerReady
        let activeBook: (title: String, progress: Double)? =
            routingState.iPhoneReady ? bookMetadata[.iPhone] :
            routingState.iPadReady ? bookMetadata[.iPad] : nil
        bookTitle = activeBook?.title ?? ""
        bookProgress = activeBook?.progress ?? 0.0
        updateFallbackReadingSession(wasReaderReady: previousReady)
    }

    private func refreshVisibleError() {
        lastError = commandOutcomeState.visibleError(
            fallback: routingState.visibleError,
            defaultCommandError: localized("watch.error.generic")
        )
    }

    @discardableResult
    private func applyReadingSessionContext(_ payload: [String: Any]) -> Bool {
        guard let active = payload["readingSessionActive"] as? Bool else { return false }
        hasAuthoritativeReadingSessionState = true
        guard active else {
            readingSessionStartedAt = nil
            readingSessionStartProgress = bookProgress
            return true
        }
        let timestamp = payload["readingSessionStartedAt"] as? Double ?? 0.0
        readingSessionStartedAt = timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : Date()
        readingSessionStartProgress = clampProgress(payload["readingSessionStartProgress"] as? Double ?? bookProgress)
        return true
    }

    private func updateFallbackReadingSession(wasReaderReady: Bool) {
        guard !hasAuthoritativeReadingSessionState else { return }
        if readerReady {
            if !wasReaderReady || readingSessionStartedAt == nil {
                readingSessionStartedAt = Date()
                readingSessionStartProgress = clampProgress(bookProgress)
            }
        } else {
            readingSessionStartedAt = nil
            readingSessionStartProgress = clampProgress(bookProgress)
        }
    }

    private func clampProgress(_ value: Double) -> Double { min(max(value, 0.0), 1.0) }
    private func localized(_ key: String) -> String { NSLocalizedString(key, comment: "") }
}

// MARK: - WCSessionDelegate
extension WatchConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.cancelWork(&self.activationResetWorkItem)
            self.activation.finish()
            guard activationState == .activated, session.activationState == .activated else {
                if !self.isConnecting { self.invalidateTransportState(error: self.unavailableHint) }
                return
            }
            self.updateSettings(from: session.receivedApplicationContext)
        }
    }

    func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.refreshConnectionStatus() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.activationState == .activated && session.isReachable
        DispatchQueue.main.async {
            if reachable {
                self.isReachable = true
                self.completeInitialConnection()
                self.refreshConnectionStatus()
            } else if !self.isAppActive {
                return
            } else if !self.hasFinishedInitialConnectionAttempt {
                self.isReachable = false
                self.startInitialConnectionGracePeriod()
            } else if self.hasRecentLiveReply || self.inFlightCommandCount > 0 {
                return
            } else {
                self.beginTransientReconnectGrace()
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleIncomingPushMessage(message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handleIncomingPushMessage(message)
        replyHandler(["ok": true])
    }

    private func handleIncomingPushMessage(_ message: [String: Any]) {
        guard message["action"] as? String == "pushStatus",
              let targetRaw = message["target"] as? String,
              let destination = WatchReaderDestination(rawValue: targetRaw),
              let payload = message["payload"] as? [String: Any] else { return }
        DispatchQueue.main.async {
            self.markLiveReplyReceived()
            self.handleStatusReply(payload, from: destination)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async { self.updateSettings(from: applicationContext) }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif
}
