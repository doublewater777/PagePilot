import SwiftUI

struct ContentView: View {
    @State private var crownValue = 0.0
    @State private var crownAccumulator = WatchCrownTurnAccumulator()
    @State private var blindGestureMachine = BlindSurfaceGestureStateMachine(config: .watch)
    @State private var idempotentTracker = IdempotentTurnTracker()
    @State private var isSwipeBackArmed = false
    @State private var turnPulse = false
    @State private var lastTurnDirection: PageCommand?
    @State private var pulseTask: Task<Void, Never>?
    @FocusState private var isCrownFocused: Bool
    @EnvironmentObject var connectivityManager: WatchConnectivityManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var isConnected: Bool { connectivityManager.isReachable }
    private var clampedBookProgress: Double { min(max(connectivityManager.bookProgress, 0.0), 1.0) }
    private var currentPositionKey: String {
        RemotePositionKey.make(title: connectivityManager.bookTitle, progress: clampedBookProgress) ?? "none"
    }

    private var topSlot: WatchRemoteTopSlot {
        WatchRemoteLayoutMetrics.resolveTopSlot(
            isConnected: isConnected,
            isConnecting: connectivityManager.isConnecting,
            readerReady: connectivityManager.readerReady,
            activeReaderCount: connectivityManager.activeReaderCount,
            bookTitle: connectivityManager.bookTitle,
            lastError: connectivityManager.lastError,
            hasReceivedStatus: connectivityManager.hasReceivedStatus,
            showCrownHint: connectivityManager.shouldShowCrownHint
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if connectivityManager.remoteControlStyle == .blindTap {
                darkroomBlindCanvas
            } else {
                darkroomClassicButtonsView
            }
            doubleTapShortcutButton
        }
        .focusable()
        .focused($isCrownFocused)
        .onAppear {
            isCrownFocused = true
        }
        .onDisappear {
            pulseTask?.cancel()
            pulseTask = nil
            blindGestureMachine.reset()
            isSwipeBackArmed = false
            idempotentTracker.clear()
        }
        #if os(watchOS)
        .digitalCrownRotation($crownValue, onChange: { _ in }, onIdle: { crownAccumulator.reset(to: crownValue) })
        #endif
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .active {
                blindGestureMachine.reset()
                isSwipeBackArmed = false
                connectivityManager.handleScenePhaseChange(isActive: false)
                return
            }
            #if DEBUG
            if CommandLine.arguments.contains("-mockReading") {
                connectivityManager.isReachable = true
                connectivityManager.readerReady = true
                connectivityManager.bookTitle = "人类简史"
                connectivityManager.bookProgress = 0.42
                connectivityManager.readingSessionStartedAt = Date().addingTimeInterval(-1800)
                connectivityManager.readingSessionStartProgress = 0.28
                connectivityManager.lastError = ""
                return
            }
            #endif
            // Clear stale coalescing state and re-anchor Crown so the very first tap or Crown turn after wake never drops.
            idempotentTracker.clear()
            crownAccumulator.reset(to: crownValue)
            isCrownFocused = true
            DispatchQueue.main.async { isCrownFocused = true }
            connectivityManager.handleScenePhaseChange(isActive: true)
        }
        .onChange(of: isLuminanceReduced) { _, reduced in
            if !reduced {
                idempotentTracker.clear()
                crownAccumulator.reset(to: crownValue)
                isCrownFocused = true
            }
        }
        .onChange(of: connectivityManager.bookProgress) { _, _ in
            idempotentTracker.acknowledge(newPositionKey: currentPositionKey)
        }
        .onChange(of: connectivityManager.bookTitle) { _, _ in
            idempotentTracker.acknowledge(newPositionKey: currentPositionKey)
        }
        .onChange(of: connectivityManager.lastStatusOK) { _, _ in
            idempotentTracker.acknowledge(newPositionKey: currentPositionKey)
        }
        .onChange(of: crownValue) { _, newValue in
            if let direction = crownAccumulator.consume(value: newValue, at: Date(), baseThreshold: connectivityManager.crownSensitivity) {
                sendPageTurn(direction, coalesceIdempotent: false)
            }
        }
    }

    // MARK: - Pure-Black Electronic Paper Blind Tap (.blindTap — Codex Study B)
    // - Pure `#000000` OLED canvas (zero glowing rings or progress clutter)
    // - Short tap anywhere -> Next Page (0ms disambiguation)
    // - Swipe down (`↓`) or swipe right (`→`) -> Previous Page
    // - Resting finger (>340ms) -> silently disarmed
    // - Always-On Display -> native Button executes 1-tap Next directly on wake
    // - 100% silent (zero haptic/audio buzz)

    private var zeroDelayBlindGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let now = Date()
                if !blindGestureMachine.isTracking {
                    blindGestureMachine.begin(
                        x: Double(value.startLocation.x),
                        y: Double(value.startLocation.y),
                        at: now
                    )
                }
                let feedback = blindGestureMachine.move(
                    x: Double(value.location.x),
                    y: Double(value.location.y),
                    at: now
                )
                switch feedback {
                case .armedPrevious: isSwipeBackArmed = true
                case .disarmedPrevious: isSwipeBackArmed = false
                case .none: break
                }
            }
            .onEnded { value in
                let outcome = blindGestureMachine.end(
                    x: Double(value.location.x),
                    y: Double(value.location.y),
                    at: Date()
                )
                isSwipeBackArmed = false
                switch outcome {
                case .next: sendPageTurn(.next)
                case .previous: sendPageTurn(.prev)
                case .none: break
                }
            }
    }

    private var darkroomBlindCanvas: some View {
        let isFamiliar = connectivityManager.watchPageTurnCount >= 3
        let showPrevGlyph = !isLuminanceReduced && ((turnPulse && lastTurnDirection == .prev) || isSwipeBackArmed)
        let isNextPulse = !isLuminanceReduced && turnPulse && lastTurnDirection == .next

        return GeometryReader { proxy in
            ZStack {
                if isLuminanceReduced {
                    // Native Button in Always-On Display lets watchOS execute 1-tap Next directly on wake.
                    Button { sendPageTurn(.next) } label: {
                        Color.black.ignoresSafeArea()
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.black.ignoresSafeArea()
                        .contentShape(Rectangle())
                        .gesture(zeroDelayBlindGesture)
                }

                VStack(spacing: 0) {
                    watchQuietTopHeader
                        .padding(.top, 10)
                        .padding(.horizontal, 12)

                    Spacer(minLength: 8)

                    Group {
                        if showPrevGlyph {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 28, weight: .medium))
                                .foregroundStyle(WatchDarkroomPalette.amber.opacity(0.92))
                                .offset(x: -2.5)
                        } else if isLuminanceReduced {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 26, weight: .regular))
                                .foregroundStyle(WatchDarkroomPalette.warmInk.opacity(0.36))
                        } else if !isFamiliar {
                            HStack(spacing: 6) {
                                Text(LocalizedStringKey("watch.nextPage"))
                                    .font(.system(size: 17, weight: .medium, design: .rounded))
                                    .foregroundStyle(WatchDarkroomPalette.warmInk.opacity(0.92))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(WatchDarkroomPalette.amber.opacity(isNextPulse ? 1.0 : 0.88))
                                    .offset(x: isNextPulse ? 2.5 : 0)
                            }
                            .scaleEffect(isNextPulse ? 1.04 : 1.0)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 28, weight: .regular))
                                .foregroundStyle(
                                    isNextPulse
                                        ? WatchDarkroomPalette.amber.opacity(0.92)
                                        : WatchDarkroomPalette.warmInk.opacity(0.42)
                                )
                                .scaleEffect(isNextPulse ? 1.08 : 1.0)
                                .offset(x: isNextPulse ? 2.5 : 0)
                        }
                    }
                    .animation(.easeOut(duration: 0.16), value: turnPulse)
                    .animation(.easeOut(duration: 0.12), value: isSwipeBackArmed)

                    Spacer(minLength: 8)

                    Text("↓ \(NSLocalizedString("watch.blindPad.secondary", comment: ""))")
                        .font(.system(size: 11.5, weight: .regular, design: .rounded))
                        .foregroundStyle(WatchDarkroomPalette.mutedInk.opacity(0.68))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                        .opacity(!isLuminanceReduced && !isFamiliar ? 1 : 0)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(LocalizedStringKey("watch.blindPad.primary")))
        .accessibilityHint(Text(LocalizedStringKey("watch.blindPad.secondary")))
        .accessibilityAction(named: Text(LocalizedStringKey("watch.nextPage"))) { sendPageTurn(.next) }
        .accessibilityAction(named: Text(LocalizedStringKey("watch.previousPage"))) { sendPageTurn(.prev) }
        .accessibilityIdentifier("watch.pageTurn.blindPad")
    }

    @ViewBuilder
    private var watchQuietTopHeader: some View {
        let quietInk = WatchDarkroomPalette.mutedInk.opacity(isLuminanceReduced ? 0.34 : 0.78)

        switch topSlot {
        case .readingDashboard:
            Text(connectivityManager.bookTitle.isEmpty ? (connectivityManager.isRelayConnected ? "iPad" : "iPhone") : connectivityManager.bookTitle)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(quietInk)
                .lineLimit(1)
                .truncationMode(.tail)

        case .actionableError(let message):
            Text(message)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(WatchDarkroomPalette.alertAmber.opacity(isLuminanceReduced ? 0.42 : 0.88))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .passiveError(let message):
            Text(message)
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .connecting:
            HStack(spacing: 4) {
                ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                Text(LocalizedStringKey("watch.status.connecting"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .font(.system(size: 11, weight: .regular, design: .rounded))
            .foregroundStyle(quietInk)

        case .disconnected:
            Text(LocalizedStringKey("watch.hint.openIPhone"))
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .connectedIdle:
            Text(LocalizedStringKey(connectivityManager.prefersIPadIdleHint ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .multiReader:
            HStack(spacing: 4) {
                Image(systemName: "ipad.and.iphone")
                    .font(.system(size: 11, weight: .medium))
                    .accessibilityHidden(true)
                Text(connectivityManager.bookTitle.isEmpty ? "iPhone · iPad" : connectivityManager.bookTitle)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(quietInk)

        case .crownHint, .empty:
            Text(connectivityManager.prefersIPadIdleHint ? "iPad" : "iPhone")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(quietInk.opacity(0.72))
        }
    }

    // MARK: - Darkroom Asymmetric Dual Buttons (.classicButtons)

    private var darkroomClassicButtonsView: some View {
        GeometryReader { proxy in
            let pillHeight = min(max(proxy.size.height * 0.27, 46), 54)

            VStack(spacing: 0) {
                Spacer(minLength: 10)

                classicTopContent
                    .padding(.horizontal, 6)

                Spacer(minLength: 16)

                sideBySideTurnButtons(height: pillHeight)
                    .opacity(connectivityManager.readerReady || isLuminanceReduced ? 1.0 : 0.45)
                    .animation(.easeOut(duration: 0.2), value: connectivityManager.readerReady)
                    .padding(.bottom, 6)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private var classicTopContent: some View {
        let quietInk = WatchDarkroomPalette.mutedInk.opacity(isLuminanceReduced ? 0.30 : 0.72)

        switch topSlot {
        case .readingDashboard:
            VStack(spacing: 10) {
                Text(connectivityManager.bookTitle)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(WatchDarkroomPalette.warmInk.opacity(isLuminanceReduced ? 0.38 : 0.90))
                    .lineLimit(1)
                    .truncationMode(.tail)

                VStack(spacing: 5) {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(isLuminanceReduced ? 0.08 : 0.12))
                            Capsule()
                                .fill(WatchDarkroomPalette.amber.opacity(isLuminanceReduced ? 0.36 : 0.74))
                                .frame(width: max(4, bar.size.width * clampedBookProgress))
                        }
                    }
                    .frame(height: 2.5)

                    Text(String(format: "%.0f%%", clampedBookProgress * 100))
                        .font(.system(size: 11, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(quietInk)
                }
                .padding(.horizontal, 4)
            }

        case .actionableError(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(WatchDarkroomPalette.alertAmber.opacity(isLuminanceReduced ? 0.40 : 0.86))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .passiveError(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .connecting:
            HStack(spacing: 5) {
                ProgressView().scaleEffect(0.55).frame(width: 12, height: 12)
                Text(LocalizedStringKey("watch.status.connecting"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .font(.caption2)
            .foregroundStyle(quietInk)

        case .disconnected:
            Text(LocalizedStringKey("watch.hint.openIPhone"))
                .font(.caption2)
                .foregroundStyle(quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .connectedIdle:
            Text(LocalizedStringKey(connectivityManager.prefersIPadIdleHint ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                .font(.caption2)
                .foregroundStyle(quietInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .multiReader:
            HStack(spacing: 4) {
                Image(systemName: "ipad.and.iphone")
                    .font(.caption)
                    .accessibilityHidden(true)
                if !connectivityManager.bookTitle.isEmpty {
                    Text(connectivityManager.bookTitle)
                        .font(.system(size: 13.5, weight: .medium, design: .rounded))
                        .foregroundStyle(WatchDarkroomPalette.warmInk.opacity(isLuminanceReduced ? 0.38 : 0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .foregroundStyle(quietInk)

        case .crownHint, .empty:
            Color.clear.frame(height: 24)
        }
    }

    private func sideBySideTurnButtons(height: Double) -> some View {
        let gap: CGFloat = 7
        return GeometryReader { row in
            let usable = max(0, row.size.width - gap)
            let prevWidth = usable * 0.38
            let nextWidth = usable - prevWidth

            HStack(spacing: gap) {
                Button { sendPageTurn(.prev) } label: {
                    HStack(spacing: 2.5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(LocalizedStringKey("watch.previousPage"))
                    }
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                    .padding(.horizontal, 5)
                }
                .buttonStyle(
                    WatchDarkroomButtonStyle(
                        fill: WatchDarkroomPalette.charcoalSurface.opacity(isLuminanceReduced ? 0.55 : (turnPulse && lastTurnDirection == .prev ? 1.0 : 0.95)),
                        rimColor: Color.white.opacity(isLuminanceReduced ? 0.08 : (turnPulse && lastTurnDirection == .prev ? 0.28 : 0.14)),
                        foreground: WatchDarkroomPalette.mutedInk.opacity(isLuminanceReduced ? 0.45 : 0.90),
                        height: height
                    )
                )
                .frame(width: prevWidth)
                .accessibilityIdentifier("watch.pageTurn.previous")

                Button { sendPageTurn(.next) } label: {
                    HStack(spacing: 4) {
                        Text(LocalizedStringKey("watch.nextPage"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WatchDarkroomPalette.amber.opacity(isLuminanceReduced ? 0.45 : 0.90))
                    }
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
                    .padding(.horizontal, 7)
                }
                .buttonStyle(
                    WatchDarkroomButtonStyle(
                        fill: WatchDarkroomPalette.espressoSurface.opacity(isLuminanceReduced ? 0.45 : 0.96),
                        rimColor: WatchDarkroomPalette.amber.opacity(isLuminanceReduced ? 0.18 : (turnPulse && lastTurnDirection == .next ? 0.65 : 0.38)),
                        foreground: WatchDarkroomPalette.warmInk.opacity(isLuminanceReduced ? 0.50 : 0.94),
                        height: height
                    )
                )
                .frame(width: nextWidth)
                .accessibilityIdentifier("watch.pageTurn.next")
            }
        }
        .frame(height: height)
    }

    // MARK: - Actions (100% Silent, Zero Haptic/Audio Noise)

    private var doubleTapShortcutButton: some View {
        Button { sendPageTurn(.next) } label: { Color.clear.frame(width: 1, height: 1) }
            .buttonStyle(.plain)
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .handGestureShortcutIfEnabled(connectivityManager.doubleTapPageTurn)
    }

    private func sendPageTurn(_ command: PageCommand, coalesceIdempotent: Bool = true) {
        if coalesceIdempotent, connectivityManager.readerReady {
            guard idempotentTracker.shouldDispatch(command, positionKey: currentPositionKey, at: Date()) else {
                triggerQuietPulse(direction: command)
                return
            }
        }
        triggerQuietPulse(direction: command)
        if !isCrownFocused { isCrownFocused = true }
        connectivityManager.sendCommand(command)
    }

    private func triggerQuietPulse(direction: PageCommand) {
        pulseTask?.cancel()
        lastTurnDirection = direction
        turnPulse = true
        pulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            turnPulse = false
        }
    }
}

// MARK: - Darkroom OLED Palette (Pure #000000 + Warm Gray + Muted Amber)

private enum WatchDarkroomPalette {
    static let warmInk = Color(red: 0.722, green: 0.682, blue: 0.627)          // #B8AEA0
    static let mutedInk = Color(red: 0.580, green: 0.545, blue: 0.502)         // #948B80
    static let amber = Color(red: 0.733, green: 0.584, blue: 0.420)            // #BB956B
    static let alertAmber = Color(red: 0.851, green: 0.549, blue: 0.322)       // #D98C52
    static let charcoalSurface = Color(red: 0.086, green: 0.078, blue: 0.071)  // #161412
    static let espressoSurface = Color(red: 0.133, green: 0.106, blue: 0.078)  // #221B14
}

extension View {
    @ViewBuilder
    func handGestureShortcutIfEnabled(_ enabled: Bool) -> some View {
        if #available(watchOS 11, *) {
            handGestureShortcut(.primaryAction, isEnabled: enabled)
        } else {
            self
        }
    }
}

private struct WatchDarkroomButtonStyle: ButtonStyle {
    let fill: Color
    let rimColor: Color
    let foreground: Color
    let height: Double

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: height, idealHeight: height, maxHeight: height)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(rimColor, lineWidth: 0.85))
            .opacity(configuration.isPressed ? 0.76 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

#if DEBUG
#Preview("Disconnected") {
    ContentView().environmentObject(WatchConnectivityManager.shared)
}
#endif
