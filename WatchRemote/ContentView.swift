import SwiftUI

struct ContentView: View {
    @State private var crownValue = 0.0
    @State private var crownAccumulator = WatchCrownTurnAccumulator()
    @State private var blindTapClassifier = WatchBlindTapClassifier()
    @State private var turnPulse = false
    @State private var pulseTask: Task<Void, Never>?
    @FocusState private var isCrownFocused: Bool
    @EnvironmentObject var connectivityManager: WatchConnectivityManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var isConnected: Bool { connectivityManager.isReachable }
    private var clampedBookProgress: Double { min(max(connectivityManager.bookProgress, 0.0), 1.0) }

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
                whisperBlackCanvas
            } else {
                quietClassicContent
            }
            doubleTapShortcutButton
        }
        .focusable()
        .focused($isCrownFocused)
        .onAppear {
            blindTapClassifier.setHandler { sendPageTurn($0) }
            isCrownFocused = true
        }
        .onDisappear {
            pulseTask?.cancel()
            pulseTask = nil
            blindTapClassifier.cancelPendingTap()
        }
        #if os(watchOS)
        .digitalCrownRotation($crownValue, onChange: { _ in }, onIdle: { crownAccumulator.reset(to: crownValue) })
        #endif
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .active {
                blindTapClassifier.cancelPendingTap()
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
        .onChange(of: crownValue) { _, newValue in
            if let direction = crownAccumulator.consume(value: newValue, at: Date(), baseThreshold: connectivityManager.crownSensitivity) {
                sendPageTurn(direction)
            }
        }
    }

    // MARK: - Direction A: Whisper Black Canvas (.blindTap)

    private var blindTurnGesture: some Gesture {
        let swipe = DragGesture(minimumDistance: 24)
            .onChanged { _ in blindTapClassifier.cancelPendingTap() }
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 28, abs(dx) > abs(value.translation.height) else { return }
                sendPageTurn(dx < 0 ? .next : .prev)
            }
        return swipe.exclusively(before: TapGesture(count: 1).onEnded { blindTapClassifier.registerTap() })
    }

    private var whisperBlackCanvas: some View {
        let isFamiliar = connectivityManager.watchPageTurnCount >= 3
        let primaryOpacity: Double = isLuminanceReduced ? 0.14 : (isFamiliar ? 0.28 : 0.56)
        let secondaryOpacity: Double = isLuminanceReduced ? 0.08 : (isFamiliar ? 0.16 : 0.32)
        let ringOpacity: Double = turnPulse ? 0.55 : (isLuminanceReduced ? 0.14 : (isFamiliar ? 0.22 : 0.36))

        return ZStack {
            Color.black.ignoresSafeArea()
                .contentShape(Rectangle())
                .gesture(blindTurnGesture)

            VStack(spacing: 0) {
                quietBlindHeader
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 2)

                Spacer(minLength: 10)

                VStack(spacing: 5) {
                    Circle()
                        .stroke(.white.opacity(ringOpacity), lineWidth: 1)
                        .frame(width: 14, height: 14)
                        .scaleEffect(turnPulse ? 1.22 : 1.0)
                        .animation(.easeOut(duration: 0.14), value: turnPulse)

                    Text(LocalizedStringKey("watch.blindPad.primary"))
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(primaryOpacity))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(LocalizedStringKey("watch.blindPad.secondary"))
                        .font(.system(size: 11, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(secondaryOpacity))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(LocalizedStringKey("watch.blindPad.primary")))
        .accessibilityHint(Text(LocalizedStringKey("watch.blindPad.secondary")))
        .accessibilityAction(named: Text(LocalizedStringKey("watch.nextPage"))) { sendPageTurn(.next) }
        .accessibilityAction(named: Text(LocalizedStringKey("watch.previousPage"))) { sendPageTurn(.prev) }
        .accessibilityIdentifier("watch.pageTurn.blindPad")
    }

    @ViewBuilder
    private var quietBlindHeader: some View {
        let quietWhite = Color.white.opacity(isLuminanceReduced ? 0.16 : 0.42)
        switch topSlot {
        case .readingDashboard:
            Text("\(connectivityManager.bookTitle) · \(Int(clampedBookProgress * 100))%")
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(quietWhite)
                .lineLimit(1)
                .truncationMode(.tail)
        case .actionableError(let message):
            Text(message)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(Color.orange.opacity(isLuminanceReduced ? 0.35 : 0.72))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        case .passiveError(let message):
            Text(message)
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(quietWhite)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        case .connecting:
            HStack(spacing: 5) {
                ProgressView().scaleEffect(0.5).frame(width: 10, height: 10)
                Text(LocalizedStringKey("watch.status.connecting"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .font(.system(size: 11.5, weight: .regular, design: .rounded))
            .foregroundStyle(quietWhite)
        case .disconnected:
            Text(LocalizedStringKey("watch.hint.openIPhone"))
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(quietWhite)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        case .connectedIdle:
            Text(LocalizedStringKey(connectivityManager.isRelayConnected ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(quietWhite)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        case .multiReader:
            Image(systemName: "ipad.and.iphone")
                .font(.caption)
                .foregroundStyle(quietWhite)
                .accessibilityHidden(true)
        case .crownHint, .empty:
            EmptyView()
        }
    }

    // MARK: - Direction C: Quiet Classic Buttons (.classicButtons)

    private var quietClassicContent: some View {
        GeometryReader { proxy in
            let metrics = WatchRemoteLayoutMetrics.resolve(containerHeight: Double(proxy.size.height))
            VStack(spacing: metrics.sectionSpacing) {
                quietClassicTopArea(height: metrics.topSlotHeight)
                pageTurnButtons(metrics: metrics)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .padding(.horizontal, 6)
    }

    private func quietClassicTopArea(height: Double) -> some View {
        let alignment: Alignment = topSlot == .readingDashboard ? .bottom : .center
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: alignment) {
                quietClassicTopSlotContent
                    .frame(maxWidth: .infinity, maxHeight: height, alignment: alignment)
            }
            .clipped()
    }

    @ViewBuilder
    private var quietClassicTopSlotContent: some View {
        let muted = Color.white.opacity(isLuminanceReduced ? 0.22 : 0.48)
        switch topSlot {
        case .readingDashboard:
            VStack(spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(connectivityManager.bookTitle)
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.28 : 0.68))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(String(format: "%.0f%%", clampedBookProgress * 100))
                        .font(.system(size: 11.5, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(muted)
                }
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule()
                            .fill(.white.opacity(isLuminanceReduced ? 0.22 : 0.44))
                            .frame(width: bar.size.width * clampedBookProgress)
                    }
                }
                .frame(height: 2)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        case .actionableError(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(Color.orange.opacity(isLuminanceReduced ? 0.40 : 0.78))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 4)
        case .passiveError(let message):
            Text(message)
                .font(.caption2)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 4)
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
                .padding(.horizontal, 4)
        case .connectedIdle:
            Text(LocalizedStringKey(connectivityManager.isRelayConnected ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                .font(.caption2)
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 4)
        case .multiReader:
            Image(systemName: "ipad.and.iphone")
                .font(.body)
                .foregroundStyle(muted)
                .accessibilityHidden(true)
        case .crownHint, .empty:
            Color.clear
        }
    }

    private func pageTurnButtons(metrics: WatchRemoteLayoutMetrics) -> some View {
        let prevFont = Font.system(size: 14.5, weight: .medium, design: .rounded)
        let nextFont = Font.system(size: 16, weight: .semibold, design: .rounded)
        let nextBase = Color(red: 0.15, green: 0.23, blue: 0.37)

        return VStack(spacing: metrics.buttonSpacing) {
            Button { sendPageTurn(.prev) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    Text(LocalizedStringKey("watch.previousPage"))
                }
                .font(prevFont)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .buttonStyle(WatchPageTurnButtonStyle(
                fill: Color.white.opacity(isLuminanceReduced ? 0.08 : 0.14),
                foreground: Color.white.opacity(isLuminanceReduced ? 0.42 : 0.78),
                height: metrics.previousButtonHeight
            ))
            .accessibilityIdentifier("watch.pageTurn.previous")

            Button { sendPageTurn(.next) } label: {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey("watch.nextPage"))
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }
                .font(nextFont)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .buttonStyle(WatchPageTurnButtonStyle(
                fill: nextBase.opacity(isLuminanceReduced ? 0.42 : (turnPulse ? 0.85 : 1.0)),
                foreground: Color.white.opacity(isLuminanceReduced ? 0.55 : 0.94),
                height: metrics.nextButtonHeight
            ))
            .accessibilityIdentifier("watch.pageTurn.next")
        }
        .frame(height: metrics.buttonsTotalHeight)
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

    private func sendPageTurn(_ command: PageCommand) {
        triggerQuietPulse()
        if !isCrownFocused { isCrownFocused = true }
        connectivityManager.sendCommand(command)
    }

    private func triggerQuietPulse() {
        pulseTask?.cancel()
        turnPulse = true
        pulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            turnPulse = false
        }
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

private struct WatchPageTurnButtonStyle: ButtonStyle {
    let fill: Color
    let foreground: Color
    let height: Double

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: height, idealHeight: height, maxHeight: height)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

#if DEBUG
#Preview("Disconnected") {
    ContentView().environmentObject(WatchConnectivityManager.shared)
}
#endif
