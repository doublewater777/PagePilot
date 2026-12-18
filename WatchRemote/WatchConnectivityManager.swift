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
    @Published var readingSessionStartedAt: Date?
    @Published var readingSessionStartProgress: Double = 0.0
    @Published private(set) var watchPageTurnCount: Int = 0

    var shouldShowCrownHint: Bool {
        watchPageTurnCount < 3
    }

    /// Last actionable error visible on the Watch. Reader/status errors and the
    /// outcome of the latest logical page-turn command have independent
    /// lifecycles; a ready status must never swallow a command that failed on
    /// every fan-out route.
    @Published var lastError: String = ""
    /// Timestamp of last successful iPad relay response.
    @Published var lastStatusOK: Date? = nil

    private let readingSessionActiveKey = "readingSessionActive"
    private let readingSessionStartedAtKey = "readingSessionStartedAt"
    private let readingSessionStartProgressKey = "readingSessionStartProgress"
    private let relayGraceInterval: TimeInterval = 10.0
    private let initialConnectionGraceInterval: TimeInterval = 5.0
    private let transientDisconnectGraceInterval: TimeInterval = 1.8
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

    private var iPhoneReaderReady = false
    private var iPadReaderReady = false
    private var iPhoneBookTitle = ""
    private var iPhoneBookProgress = 0.0
    private var iPadBookTitle = ""
    private var iPadBookProgress = 0.0
    private var iPhoneErrorMessage = ""
    private var iPadErrorMessage = ""

    private var routingState: WatchReaderRoutingState {
        get {
            WatchReaderRoutingState(
                iPhoneReady: iPhoneReaderReady,
                iPadReady: iPadReaderReady,
                iPhoneError: iPhoneErrorMessage,
                iPadError: iPadErrorMessage
            )
        }
        set {
            iPhoneReaderReady = newValue.iPhoneReady
            iPadReaderReady = newValue.iPadReady
            iPhoneErrorMessage = newValue.iPhoneError
            iPadErrorMessage = newValue.iPadError
        }
    }

    private lazy var commandQueue = ThrottledCommandQueue(interval: 0.035, queue: .main) { [weak self] command, completion in
        self?.performSend(command, completion: completion)
    }

    var isRelayConnected: Bool {
        relayReachable || hasRecentRelaySuccess
    }

    private override init() {
        let storedSensitivity = UserDefaults.standard.double(forKey: "watch_crown_sensitivity")
        self.crownSensitivity = max(storedSensitivity, WatchCrownTurnAccumulator.defaultBaseThreshold)
        if let dt = UserDefaults.standard.object(forKey: "watch_double_tap_page_turn") as? Bool {
            self.doubleTapPageTurn = dt
        }
        self.watchPageTurnCount = UserDefaults.standard.integer(forKey: "watch_page_turn_count")
        super.init()
        activateSession()
    }

    private var transportReachable: Bool {
        let session = WCSession.default
        return session.activationState == .activated && session.isReachable
    }

    private var unavailableHint: String {
        let session = WCSession.default
        if session.activationState == .activated {
            if session.iOSDeviceNeedsUnlockAfterRebootForReachability { return localized("watch.error.unlockIPhone") }
            if !session.isCompanionAppInstalled { return localized("watch.error.installOnIPhone") }
        }
        return localized("watch.error.openIPhone")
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
        if activation.beginIfNeeded(session.activationState) {
            session.activate()
        }
    }

    func refreshConnectionStatus() {
        refreshStatusPolling()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, !self.hasReceivedStatus || !self.isReachable else { return }
            self.pollStatus()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, !self.hasReceivedStatus || !self.isReachable else { return }
            self.pollStatus()
        }
    }

    private func updateSettings(from context: [String: Any]) {
        if let sensitivity = context["watch_crown_sensitivity"] as? Double {
            let clamped = max(sensitivity, WatchCrownTurnAccumulator.defaultBaseThreshold)
            crownSensitivity = clamped
            UserDefaults.standard.set(clamped, forKey: "watch_crown_sensitivity")
        }
        if let doubleTap = context["watch_double_tap_page_turn"] as? Bool {
            doubleTapPageTurn = doubleTap
            UserDefaults.standard.set(doubleTap, forKey: "watch_double_tap_page_turn")
        }

        // The application context can be cached across a WCSession outage. Keep
        // its metadata, but never let it promote Reader readiness; a fresh
        // status reply must establish that the Reader can respond now.
        if let title = context["currentBookTitle"] as? String {
            iPhoneBookTitle = title
        }
        if let progress = context["currentBookProgress"] as? Double {
            iPhoneBookProgress = progress
        }
        _ = applyReadingSessionContext(context)
        recomputeAggregateReaderState()
        refreshVisibleError()
        refreshStatusPolling()
    }

    func sendCommand(_ command: PageCommand) {
        guard transportReachable else {
            activateIfNeeded()
            if isConnecting || isRecoveringReachability {
                coldStartCommandBuffer.storeIfEmpty(command)
                lastError = ""
                // Nudge WCSession to wake the companion iPhone over BLE immediately.
                nudgeCompanionWake()
                return
            }
            // Start a brief wrist-raise recovery grace window instead of dropping the
            // very first crown roll after a screen dim.
            beginTransientReconnectGrace(buffering: command)
            return
        }
        cancelTransientReconnectGrace()
        commandQueue.enqueue(command)
        if watchPageTurnCount < 3 {
            watchPageTurnCount += 1
            UserDefaults.standard.set(watchPageTurnCount, forKey: "watch_page_turn_count")
        }
    }

    private func beginTransientReconnectGrace(buffering command: PageCommand? = nil) {
        if let command {
            coldStartCommandBuffer.storeIfEmpty(command)
        }
        guard reconnectGraceWorkItem == nil else {
            nudgeCompanionWake()
            return
        }
        isRecoveringReachability = true
        lastError = ""
        nudgeCompanionWake()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reconnectGraceWorkItem = nil
            self.isRecoveringReachability = false
            if self.transportReachable {
                self.completeInitialConnection()
                self.refreshConnectionStatus()
                return
            }
            self.coldStartCommandBuffer.clear()
            self.invalidateTransportState(error: self.unavailableHint)
        }
        reconnectGraceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + transientDisconnectGraceInterval, execute: work)
    }

    private func cancelTransientReconnectGrace() {
        reconnectGraceWorkItem?.cancel()
        reconnectGraceWorkItem = nil
        isRecoveringReachability = false
    }

    private func nudgeCompanionWake() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        session.sendMessage(["action": "status", "target": "auto"], replyHandler: { [weak self] reply in
            DispatchQueue.main.async {
                guard let self else { return }
                self.completeInitialConnection()
                if reply["unified"] as? Bool == true {
                    if let ip = reply["iphone"] as? [String: Any] { self.handleStatusReply(ip, from: .iPhone) }
                    if let pd = reply["ipad"] as? [String: Any] { self.handleStatusReply(pd, from: .iPad) }
                }
            }
        }, errorHandler: { _ in })
    }

    private func startInitialConnectionGracePeriod() {
        guard !hasFinishedInitialConnectionAttempt,
              connectionGraceWorkItem == nil
        else {
            return
        }
        isConnecting = true
        lastError = ""

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.transportReachable {
                self.completeInitialConnection()
                self.refreshConnectionStatus()
                return
            }
            self.connectionGraceWorkItem = nil
            self.hasFinishedInitialConnectionAttempt = true
            self.isConnecting = false
            self.coldStartCommandBuffer.clear()
            self.invalidateTransportState(error: self.unavailableHint)
        }
        connectionGraceWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + initialConnectionGraceInterval,
            execute: workItem
        )
    }

    private func completeInitialConnection() {
        cancelTransientReconnectGrace()
        hasFinishedInitialConnectionAttempt = true
        isReachable = true
        isConnecting = false
        connectionGraceWorkItem?.cancel()
        connectionGraceWorkItem = nil

        if let command = coldStartCommandBuffer.takeIfReachable(true) {
            commandQueue.enqueue(command)
            if watchPageTurnCount < 3 {
                watchPageTurnCount += 1
                UserDefaults.standard.set(watchPageTurnCount, forKey: "watch_page_turn_count")
            }
        }
    }

    private func performSend(_ command: PageCommand, completion: @escaping () -> Void) {
        let commandID = UUID().uuidString
        commandOutcomeState.begin(commandID: commandID)
        refreshVisibleError()

        // Send ONE unified BLE packet ("target": "auto") instead of two concurrent
        // BLE messages + two post-turn status polls (cutting 6-8 BLE packets down to 2).
        var message = command.message
        message["target"] = "auto"
        message["commandId"] = commandID
        let iPhoneToken = responseEpoch.beginRequest(to: .iPhone, kind: .command)
        let iPadToken = responseEpoch.beginRequest(to: .iPad, kind: .command)

        WCSession.default.sendMessage(
            message,
            replyHandler: { [weak self] reply in
                guard let self else { return }
                if reply["unified"] as? Bool == true {
                    if let iPhoneReply = reply["iphone"] as? [String: Any] {
                        self.handleWatchConnectivityReply(
                            iPhoneReply,
                            from: .iPhone,
                            token: iPhoneToken,
                            commandID: commandID
                        )
                    }
                    if let iPadReply = reply["ipad"] as? [String: Any] {
                        self.handleWatchConnectivityReply(
                            iPadReply,
                            from: .iPad,
                            token: iPadToken,
                            commandID: commandID
                        )
                    }
                } else {
                    // Fallback if talking to an older companion build without "auto".
                    DispatchQueue.main.async {
                        self.send(command, to: .iPhone, commandID: commandID)
                        self.send(command, to: .iPad, commandID: commandID)
                    }
                }
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    self?.applySendFailure(to: .iPhone, token: iPhoneToken, commandID: commandID)
                    self?.applySendFailure(to: .iPad, token: iPadToken, commandID: commandID)
                }
            }
        )

        // Immediately unblock the queue. Success/failure replies only refresh
        // status and must not gate the next crown/button event.
        completion()
    }

    private func send(_ command: PageCommand, to destination: WatchReaderDestination, commandID: String) {
        var message = command.message
        message["target"] = destination.rawValue
        message["commandId"] = commandID
        let token = responseEpoch.beginRequest(to: destination, kind: .command)

        WCSession.default.sendMessage(
            message,
            replyHandler: { [weak self] reply in
                self?.handleWatchConnectivityReply(
                    reply,
                    from: destination,
                    token: token,
                    commandID: commandID
                )
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    self?.applySendFailure(
                        to: destination,
                        token: token,
                        commandID: commandID
                    )
                }
            }
        )
    }

    private func invalidateTransportState(error: String) {
        responseEpoch.invalidateTransport()
        commandOutcomeState.reset()

        var state = routingState
        state.invalidateForTransportFailure(error: error)
        routingState = state

        isReachable = false
        hasReceivedStatus = false
        relayReachable = false
        lastStatusOK = nil
        recomputeAggregateReaderState()
        refreshVisibleError()
    }

    private func applySendFailure(
        to destination: WatchReaderDestination,
        token: WatchResponseToken,
        commandID: String
    ) {
        if !transportReachable {
            guard responseEpoch.belongsToCurrentTransport(token) else { return }
            invalidateTransportState(error: localized("watch.error.sendFailed"))
            return
        }

        guard responseEpoch.accepts(token, transportReachable: true) else { return }

        commandOutcomeState.recordFailure(
            commandID: commandID,
            destination: destination,
            error: localized("watch.error.sendFailed")
        )

        if destination == .iPad {
            markRelayFailure()
        }

        // Reader readiness remains status-authoritative. Polling can update the
        // Reader snapshot, but it cannot clear this command-level outcome.
        pollStatus(for: destination)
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

    private func pollStatus() {
        // An activation failure does not generate another reachability event.
        // Retry on the existing foreground refresh / polling cadence.
        activateIfNeeded()
        guard transportReachable else {
            if isConnecting || isRecoveringReachability { return }
            invalidateTransportState(error: unavailableHint)
            return
        }

        if !isReachable || isConnecting || isRecoveringReachability { completeInitialConnection() }

        let iPhoneToken = responseEpoch.beginRequest(to: .iPhone, kind: .status)
        let iPadToken = responseEpoch.beginRequest(to: .iPad, kind: .status)
        WCSession.default.sendMessage(
            ["action": "status", "target": "auto"],
            replyHandler: { [weak self] reply in
                guard let self else { return }
                if reply["unified"] as? Bool == true {
                    if let ip = reply["iphone"] as? [String: Any] {
                        self.handleWatchConnectivityReply(ip, from: .iPhone, token: iPhoneToken)
                    }
                    if let pd = reply["ipad"] as? [String: Any] {
                        self.handleWatchConnectivityReply(pd, from: .iPad, token: iPadToken)
                    }
                } else {
                    DispatchQueue.main.async {
                        self.pollStatus(for: .iPhone)
                        self.pollStatus(for: .iPad)
                    }
                }
            },
            errorHandler: { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !self.transportReachable {
                        guard self.responseEpoch.belongsToCurrentTransport(iPhoneToken) else { return }
                        self.beginTransientReconnectGrace()
                        return
                    }
                    if self.responseEpoch.accepts(iPhoneToken, transportReachable: true) {
                        self.iPhoneReaderReady = false
                    }
                    if self.responseEpoch.accepts(iPadToken, transportReachable: true) {
                        self.markRelayFailure()
                        self.iPadReaderReady = false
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
                    if !self.transportReachable {
                        guard self.responseEpoch.belongsToCurrentTransport(token) else { return }
                        self.invalidateTransportState(error: self.unavailableHint)
                        return
                    }
                    guard self.responseEpoch.accepts(token, transportReachable: true) else { return }
                    switch destination {
                    case .iPhone:
                        self.iPhoneReaderReady = false
                    case .iPad:
                        self.markRelayFailure()
                        self.iPadReaderReady = false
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
            guard self.responseEpoch.accepts(
                token,
                transportReachable: self.transportReachable
            ) else {
                return
            }

            if token.kind == .command {
                guard let commandID else { return }
                self.handleCommandReply(
                    reply,
                    from: destination,
                    commandID: commandID
                )
                return
            }

            self.handleStatusReply(reply, from: destination)
        }
    }

    private func handleCommandReply(
        _ reply: [String: Any],
        from destination: WatchReaderDestination,
        commandID: String
    ) {
        if let error = reply["error"] as? String {
            let errorCode = reply["errorCode"] as? String
            commandOutcomeState.recordFailure(
                commandID: commandID,
                destination: destination,
                error: errorMessage(code: errorCode, error: error),
                code: errorCode
            )

            switch destination {
            case .iPhone:
                if errorCode == "NAVIGATOR_NOT_READY" {
                    iPhoneReaderReady = false
                    iPhoneErrorMessage = ""
                    recomputeAggregateReaderState()
                } else {
                    pollStatus(for: .iPhone)
                }
            case .iPad:
                if errorCode == "NAVIGATOR_NOT_READY" {
                    iPadReaderReady = false
                    markRelaySuccess(clearError: false)
                    recomputeAggregateReaderState()
                } else if errorCode == "IPAD_NOT_SELECTED" {
                    iPadReaderReady = false
                    lastStatusOK = nil
                    relayReachable = false
                    iPadErrorMessage = ""
                    recomputeAggregateReaderState()
                } else if errorCode == "PRO_REQUIRED" {
                    iPadReaderReady = false
                    iPadErrorMessage = ""
                    markRelayFailure()
                    recomputeAggregateReaderState()
                } else if isRelayConnectivityError(errorCode) {
                    iPadReaderReady = false
                    markRelayFailure()
                    recomputeAggregateReaderState()
                } else {
                    pollStatus(for: .iPad)
                }
            }

            refreshVisibleError()
            return
        }

        commandOutcomeState.recordSuccess(
            commandID: commandID,
            destination: destination
        )

        // Command replies carry the authoritative fresh status snapshot directly;
        // apply it immediately instead of firing a second BLE round-trip per turn.
        hasReceivedStatus = true
        if destination == .iPad {
            markRelaySuccess(clearError: false)
        }
        applyStatusPayload(reply, from: destination)
        refreshVisibleError()
    }

    private func handleStatusReply(
        _ reply: [String: Any],
        from destination: WatchReaderDestination
    ) {
        hasReceivedStatus = true

        if let error = reply["error"] as? String {
            let errorCode = reply["errorCode"] as? String

            if errorCode == "NAVIGATOR_NOT_READY" {
                switch destination {
                case .iPhone:
                    iPhoneReaderReady = false
                    iPhoneErrorMessage = ""
                case .iPad:
                    iPadReaderReady = false
                    markRelaySuccess()
                }
                recomputeAggregateReaderState()
                refreshVisibleError()
                return
            }

            switch destination {
            case .iPad:
                iPadReaderReady = false
                if errorCode == "IPAD_NOT_SELECTED" {
                    lastStatusOK = nil
                    relayReachable = false
                    iPadErrorMessage = ""
                } else if errorCode == "PRO_REQUIRED" {
                    // A Free user should not be told that an optional iPad path
                    // failed; local iPhone page turning remains valid.
                    iPadErrorMessage = ""
                    markRelayFailure()
                } else if isRelayConnectivityError(errorCode) {
                    iPadErrorMessage = errorMessage(code: errorCode, error: error)
                    markRelayFailure()
                } else {
                    iPadErrorMessage = errorMessage(code: errorCode, error: error)
                }

            case .iPhone:
                iPhoneReaderReady = false
                iPhoneErrorMessage = errorMessage(code: errorCode, error: error)
            }

            recomputeAggregateReaderState()
            refreshVisibleError()
            return
        }

        switch destination {
        case .iPhone:
            iPhoneErrorMessage = ""
            applyStatusPayload(reply, from: destination)
        case .iPad:
            iPadErrorMessage = ""
            markRelaySuccess()
            applyStatusPayload(reply, from: destination)
        }
        refreshVisibleError()
    }

    private var hasRecentRelaySuccess: Bool {
        guard let lastStatusOK else { return false }
        return Date().timeIntervalSince(lastStatusOK) < relayGraceInterval
    }

    private func markRelaySuccess(clearError: Bool = true) {
        relayReachable = true
        lastStatusOK = Date()
        if clearError {
            iPadErrorMessage = ""
        }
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
        case "INVALID_COMMAND":
            return localized("watch.error.generic")
        case "NAVIGATOR_NOT_READY":
            return ""
        case "PRO_REQUIRED":
            return ""
        default:
            if error.localizedCaseInsensitiveContains("reader") {
                return ""
            }
            return localized("watch.error.generic")
        }
    }

    private func applyStatusPayload(_ json: [String: Any], from destination: WatchReaderDestination) {
        let wasReaderReady = readerReady
        let ready = (json["readerReady"] as? Bool) ?? ((json["bookTitle"] as? String)?.isEmpty == false)

        switch destination {
        case .iPhone:
            iPhoneReaderReady = ready
            if let title = json["bookTitle"] as? String {
                iPhoneBookTitle = title
            }
            if let progress = json["bookProgress"] as? Double {
                iPhoneBookProgress = progress
            }
            _ = applyReadingSessionContext(json)

        case .iPad:
            iPadReaderReady = ready
            if let title = json["bookTitle"] as? String {
                iPadBookTitle = title
            }
            if let progress = json["bookProgress"] as? Double {
                iPadBookProgress = progress
            }
        }

        if let sensitivity = json["crownSensitivity"] as? Double {
            let clamped = max(sensitivity, WatchCrownTurnAccumulator.defaultBaseThreshold)
            crownSensitivity = clamped
            UserDefaults.standard.set(clamped, forKey: "watch_crown_sensitivity")
        }

        recomputeAggregateReaderState(wasReaderReady: wasReaderReady)
    }

    private func recomputeAggregateReaderState(wasReaderReady: Bool? = nil) {
        let previousReady = wasReaderReady ?? readerReady
        activeReaderCount = (iPhoneReaderReady ? 1 : 0) + (iPadReaderReady ? 1 : 0)
        readerReady = activeReaderCount > 0

        if iPhoneReaderReady {
            bookTitle = iPhoneBookTitle
            bookProgress = iPhoneBookProgress
        } else if iPadReaderReady {
            bookTitle = iPadBookTitle
            bookProgress = iPadBookProgress
        } else {
            bookTitle = ""
            bookProgress = 0.0
        }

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
        guard let active = payload[readingSessionActiveKey] as? Bool else {
            return false
        }

        hasAuthoritativeReadingSessionState = true
        guard active else {
            readingSessionStartedAt = nil
            readingSessionStartProgress = bookProgress
            return true
        }

        let timestamp = payload[readingSessionStartedAtKey] as? Double ?? 0.0
        readingSessionStartedAt = timestamp > 0
            ? Date(timeIntervalSince1970: timestamp)
            : Date()
        readingSessionStartProgress = clampProgress(
            payload[readingSessionStartProgressKey] as? Double ?? bookProgress
        )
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

    private func clampProgress(_ value: Double) -> Double {
        min(max(value, 0.0), 1.0)
    }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }
}

// MARK: - WCSessionDelegate
extension WatchConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.activation.finish()
            guard activationState == .activated, session.activationState == .activated else {
                if !self.isConnecting { self.invalidateTransportState(error: self.unavailableHint) }
                return
            }
            // Cached settings are valid now. Only a live reply can mark the reader ready.
            self.updateSettings(from: session.receivedApplicationContext)
        }
    }

    func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.refreshConnectionStatus() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        // Capture at delegate-entry time. Reading session.isReachable later on
        // the main queue can miss a transient false event after a fast reconnect.
        let reachable = session.activationState == .activated && session.isReachable
        DispatchQueue.main.async {
            if reachable {
                self.isReachable = true
                self.completeInitialConnection()
                self.refreshConnectionStatus()
            } else if !self.hasFinishedInitialConnectionAttempt {
                self.isReachable = false
                self.startInitialConnectionGracePeriod()
            } else {
                // Debounce brief wrist-down BLE reachability dips for 1.8s so raising
                // the wrist to turn a page never flashes an error or drops a turn.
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
              let payload = message["payload"] as? [String: Any] else {
            return
        }
        DispatchQueue.main.async {
            self.completeInitialConnection()
            self.handleStatusReply(payload, from: destination)
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String : Any]) {
        DispatchQueue.main.async {
            self.updateSettings(from: applicationContext)
        }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {
    }

    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }
    #endif
}
