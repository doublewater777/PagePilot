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
        let bucket = Int((clampedBookProgress * 10_000).rounded())
        return "\(connectivityManager.bookTitle)|\(bucket)"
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
                quietRingBlindCanvas
            } else {
                softBlueDualButtonsView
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
            isCrownFocused = true
            connectivityManager.handleScenePhaseChange(isActive: true)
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

    // MARK: - Zero-Delay Quiet Ring Blind Tap (.blindTap)
    // - Short tap anywhere -> Next Page (0ms disambiguation)
    // - Swipe down (`↓`) or swipe right (`→`) -> Previous Page
    // - Resting finger (>340ms) -> silently disarmed
    // - Always-On Display -> native Button receives 1-tap directly on wake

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

    private var quietRingBlindCanvas: some View {
        let isFamiliar = connectivityManager.watchPageTurnCount >= 3
        let hintOpacity: Double = isLuminanceReduced ? 0.14 : (isFamiliar ? 0.24 : 0.48)
        let combinedHint = "\(NSLocalizedString("watch.blindPad.primary", comment: "")) · \(NSLocalizedString("watch.blindPad.secondary", comment: ""))"
        let showPrevArrow = !isLuminanceReduced && ((turnPulse && lastTurnDirection == .prev) || isSwipeBackArmed)
        let showNextArrow = !isLuminanceReduced && turnPulse && lastTurnDirection == .next

        return GeometryReader { proxy in
            let ringSize = min(max(min(proxy.size.width * 0.66, proxy.size.height * 0.58), 80), 116)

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
                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WatchNocturnalPalette.arcBright.opacity(showPrevArrow ? 0.90 : 0))
                            .offset(x: showPrevArrow ? -2.5 : 0)
                            .frame(width: 12)

                        quietRingCenterpiece(size: ringSize)
                            .scaleEffect(
                                isSwipeBackArmed
                                    ? 0.968
                                    : (turnPulse ? (lastTurnDirection == .prev ? 0.968 : 1.036) : 1.0)
                            )

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WatchNocturnalPalette.arcBright.opacity(showNextArrow ? 0.90 : 0))
                            .offset(x: showNextArrow ? 2.5 : 0)
                            .frame(width: 12)
                    }
                    .animation(.easeOut(duration: 0.16), value: turnPulse)
                    .animation(.easeOut(duration: 0.12), value: isSwipeBackArmed)

                    Spacer(minLength: 8)

                    Text(combinedHint)
                        .font(.system(size: 11.5, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(hintOpacity))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 6)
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
    private func quietRingCenterpiece(size: CGFloat) -> some View {
        let lineWidth: CGFloat = size >= 100 ? 4.8 : 4.0
        let mutedWhite = Color.white.opacity(isLuminanceReduced ? 0.22 : 0.62)

        switch topSlot {
        case .readingDashboard:
            ZStack {
                QuietWatchProgressRing(
                    progression: clampedBookProgress,
                    size: size,
                    lineWidth: lineWidth,
                    dimmed: isLuminanceReduced,
                    pulsing: turnPulse || isSwipeBackArmed
                )

                VStack(spacing: 2) {
                    Text(String(format: "%.0f%%", clampedBookProgress * 100))
                        .font(.system(size: size * 0.235, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.36 : 0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text(connectivityManager.bookTitle)
                        .font(.system(size: max(11, size * 0.118), weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.24 : 0.72))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, lineWidth + 10)
                }
                .frame(maxWidth: size - (lineWidth * 2 + 8))
            }
            .frame(width: size, height: size)

        case .actionableError(let message):
            quietStatusRing(size: size, lineWidth: lineWidth, accent: Color.orange.opacity(isLuminanceReduced ? 0.32 : 0.65)) {
                Text(message)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.orange.opacity(isLuminanceReduced ? 0.38 : 0.85))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
            }

        case .passiveError(let message):
            quietStatusRing(size: size, lineWidth: lineWidth, accent: nil) {
                Text(message)
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(mutedWhite)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
            }

        case .connecting:
            quietStatusRing(size: size, lineWidth: lineWidth, accent: WatchNocturnalPalette.arcBright.opacity(0.45)) {
                VStack(spacing: 5) {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 16, height: 16)
                    Text(LocalizedStringKey("watch.status.connecting"))
                        .font(.system(size: 11, weight: .regular, design: .rounded))
                        .foregroundStyle(mutedWhite)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                }
            }

        case .disconnected:
            quietStatusRing(size: size, lineWidth: lineWidth, accent: nil) {
                Text(LocalizedStringKey("watch.hint.openIPhone"))
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(mutedWhite)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
            }

        case .connectedIdle:
            quietStatusRing(size: size, lineWidth: lineWidth, accent: nil) {
                Text(LocalizedStringKey(connectivityManager.isRelayConnected ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(mutedWhite)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
            }

        case .multiReader:
            quietStatusRing(size: size, lineWidth: lineWidth, accent: WatchNocturnalPalette.arcBright.opacity(0.45)) {
                Image(systemName: "ipad.and.iphone")
                    .font(.title3)
                    .foregroundStyle(mutedWhite)
                    .accessibilityHidden(true)
            }

        case .crownHint, .empty:
            quietStatusRing(size: size, lineWidth: lineWidth, accent: WatchNocturnalPalette.arcBright.opacity(0.35)) {
                Image(systemName: "book")
                    .font(.title3)
                    .foregroundStyle(mutedWhite)
                    .accessibilityHidden(true)
            }
        }
    }

    private func quietStatusRing<Content: View>(
        size: CGFloat,
        lineWidth: CGFloat,
        accent: Color?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            Circle()
                .stroke(
                    (accent ?? .white).opacity(isLuminanceReduced ? 0.12 : (accent == nil ? 0.16 : 0.55)),
                    lineWidth: max(2.5, lineWidth - 1.5)
                )
            content()
                .padding(.horizontal, 12)
        }
        .frame(width: size, height: size)
    }

    // MARK: - Direction 2: Asymmetric Soft Blue Dual Buttons (.classicButtons)

    private var softBlueDualButtonsView: some View {
        GeometryReader { proxy in
            let pillHeight = min(max(proxy.size.height * 0.27, 46), 54)

            VStack(spacing: 0) {
                Spacer(minLength: 10)

                softBlueTopContent
                    .padding(.horizontal, 6)

                Spacer(minLength: 16)

                sideBySideTurnButtons(height: pillHeight)
                    .opacity(connectivityManager.readerReady || isLuminanceReduced ? 1.0 : 0.48)
                    .animation(.easeOut(duration: 0.2), value: connectivityManager.readerReady)
                    .padding(.bottom, 6)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private var softBlueTopContent: some View {
        let muted = Color.white.opacity(isLuminanceReduced ? 0.24 : 0.56)

        switch topSlot {
        case .readingDashboard:
            VStack(spacing: 10) {
                Text(connectivityManager.bookTitle)
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.34 : 0.94))
                    .lineLimit(1)
                    .truncationMode(.tail)

                VStack(spacing: 5) {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(.white.opacity(isLuminanceReduced ? 0.10 : 0.16))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            WatchNocturnalPalette.arcStart.opacity(isLuminanceReduced ? 0.40 : 0.92),
                                            WatchNocturnalPalette.arcBright.opacity(isLuminanceReduced ? 0.48 : 1.0),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(4, bar.size.width * clampedBookProgress))
                        }
                    }
                    .frame(height: 3)

                    Text(String(format: "%.0f%%", clampedBookProgress * 100))
                        .font(.system(size: 11.5, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(muted)
                }
                .padding(.horizontal, 4)
            }

        case .actionableError(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(Color.orange.opacity(isLuminanceReduced ? 0.40 : 0.84))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .passiveError(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(muted)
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
            .foregroundStyle(muted)

        case .disconnected:
            Text(LocalizedStringKey("watch.hint.openIPhone"))
                .font(.caption2)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .connectedIdle:
            Text(LocalizedStringKey(connectivityManager.isRelayConnected ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                .font(.caption2)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

        case .multiReader:
            Image(systemName: "ipad.and.iphone")
                .font(.body)
                .foregroundStyle(muted)
                .accessibilityHidden(true)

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
                    WatchSoftGlassButtonStyle(
                        topFill: Color.white.opacity(isLuminanceReduced ? 0.06 : (turnPulse && lastTurnDirection == .prev ? 0.22 : 0.14)),
                        bottomFill: Color.white.opacity(isLuminanceReduced ? 0.04 : 0.09),
                        rimColor: Color.white.opacity(isLuminanceReduced ? 0.10 : (turnPulse && lastTurnDirection == .prev ? 0.36 : 0.22)),
                        foreground: Color.white.opacity(isLuminanceReduced ? 0.42 : 0.86),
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
                    }
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
                    .padding(.horizontal, 7)
                }
                .buttonStyle(
                    WatchSoftGlassButtonStyle(
                        topFill: WatchNocturnalPalette.buttonBlueTop.opacity(isLuminanceReduced ? 0.36 : (turnPulse && lastTurnDirection == .next ? 1.0 : 0.92)),
                        bottomFill: WatchNocturnalPalette.buttonBlueBottom.opacity(isLuminanceReduced ? 0.28 : 0.90),
                        rimColor: WatchNocturnalPalette.arcBright.opacity(isLuminanceReduced ? 0.18 : (turnPulse && lastTurnDirection == .next ? 0.72 : 0.52)),
                        foreground: Color.white.opacity(isLuminanceReduced ? 0.54 : 0.96),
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
            try? await Task.sleep(for: .milliseconds(210))
            guard !Task.isCancelled else { return }
            turnPulse = false
        }
    }
}

// MARK: - Direction 2 Nocturnal Palette & Signature Ring

private enum WatchNocturnalPalette {
    static let arcStart = Color(red: 0.30, green: 0.50, blue: 0.86)
    static let arcBright = Color(red: 0.53, green: 0.73, blue: 1.00)
    static let endpointCore = Color(red: 0.88, green: 0.94, blue: 1.00)
    static let buttonBlueTop = Color(red: 0.19, green: 0.31, blue: 0.53)
    static let buttonBlueBottom = Color(red: 0.12, green: 0.20, blue: 0.36)
}

private struct QuietWatchProgressRing: View {
    let progression: Double
    let size: CGFloat
    let lineWidth: CGFloat
    let dimmed: Bool
    let pulsing: Bool

    private var visibleArc: Double { max(min(max(progression, 0.0), 1.0), 0.02) }
    private var radius: CGFloat { (size - lineWidth) / 2 }
    private var endAngleRadians: Double { (-90.0 + visibleArc * 360.0) * .pi / 180.0 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(dimmed ? 0.08 : 0.14), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: visibleArc)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            WatchNocturnalPalette.arcStart.opacity(dimmed ? 0.34 : 0.88),
                            WatchNocturnalPalette.arcBright.opacity(dimmed ? 0.44 : (pulsing ? 1.0 : 0.96)),
                        ]),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(max(visibleArc * 360, 12))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            if !dimmed {
                Circle()
                    .fill(WatchNocturnalPalette.endpointCore)
                    .frame(width: lineWidth * 1.15, height: lineWidth * 1.15)
                    .shadow(
                        color: WatchNocturnalPalette.arcBright.opacity(pulsing ? 1.0 : 0.78),
                        radius: pulsing ? lineWidth * 1.4 : lineWidth * 0.85
                    )
                    .offset(
                        x: CGFloat(cos(endAngleRadians)) * radius,
                        y: CGFloat(sin(endAngleRadians)) * radius
                    )
            }
        }
        .frame(width: size, height: size)
    }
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

private struct WatchSoftGlassButtonStyle: ButtonStyle {
    let topFill: Color
    let bottomFill: Color
    let rimColor: Color
    let foreground: Color
    let height: Double

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: height, idealHeight: height, maxHeight: height)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [topFill, bottomFill],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [rimColor, rimColor.opacity(0.28)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )
            )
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
