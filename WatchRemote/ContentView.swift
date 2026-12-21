import SwiftUI

#if os(watchOS)
import WatchKit
#endif

struct ContentView: View {
    @State private var isBlindMode = false
    @State private var crownValue = 0.0
    @State private var crownAccumulator = WatchCrownTurnAccumulator()
    @State private var blindTapClassifier = WatchBlindTapClassifier()
    @State private var blindHintDimmed = false
    @State private var blindHintTask: Task<Void, Never>?
    @FocusState private var isCrownFocused: Bool
    @EnvironmentObject var connectivityManager: WatchConnectivityManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var isConnected: Bool { connectivityManager.isReachable }
    private var clampedBookProgress: Double { min(max(connectivityManager.bookProgress, 0.0), 1.0) }
    private var sessionProgressDelta: Double { max(0.0, clampedBookProgress - connectivityManager.readingSessionStartProgress) }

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
        NavigationStack {
            ZStack {
                if isBlindMode {
                    blindBlackoutView.transition(.opacity)
                } else {
                    content.transition(.opacity)
                }
                doubleTapShortcutButton
            }
            .animation(.easeInOut(duration: 0.2), value: isBlindMode)
            .toolbar {
                if !isBlindMode {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { setBlindMode(true) } label: { Image(systemName: "moon.fill") }
                            .accessibilityLabel(Text(LocalizedStringKey("watch.blindMode.enter")))
                    }
                }
            }
            .toolbar(isBlindMode ? .hidden : .automatic, for: .navigationBar)
        }
        .focusable()
        .focused($isCrownFocused)
        .onAppear {
            blindTapClassifier.setHandler { sendPageTurn($0) }
            isCrownFocused = true
            if isBlindMode { scheduleBlindHintFade() }
        }
        .onDisappear {
            blindHintTask?.cancel()
            blindHintTask = nil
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

    private var blindBlackoutView: some View {
        let exitLongPress = LongPressGesture(minimumDuration: 0.75).onEnded { _ in
            blindTapClassifier.cancelPendingTap()
            setBlindMode(false)
        }
        return ZStack {
            Color.black.ignoresSafeArea().contentShape(Rectangle())
                .gesture(exitLongPress.exclusively(before: blindTurnGesture))

            VStack(spacing: 6) {
                if case .actionableError(let message) = topSlot {
                    Text(message).font(.caption2).foregroundStyle(.orange.opacity(0.75)).lineLimit(2).minimumScaleFactor(0.75)
                } else if !isConnected {
                    Text(LocalizedStringKey("watch.notConnected")).font(.caption2).foregroundStyle(.white.opacity(0.35))
                } else if connectivityManager.readerReady, !connectivityManager.bookTitle.isEmpty {
                    Text(String(format: "%.0f%%", clampedBookProgress * 100))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                }
                Text(LocalizedStringKey("watch.blindMode.hint"))
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text(LocalizedStringKey("watch.blindMode.exitHint"))
                    .font(.system(size: 10, weight: .regular, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.white.opacity((isLuminanceReduced || blindHintDimmed) ? 0.11 : 0.30))
            .padding(.horizontal, 10)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.5), value: blindHintDimmed)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(LocalizedStringKey("watch.blindMode.enter")))
        .accessibilityHint(Text(LocalizedStringKey("watch.blindMode.hint")))
        .accessibilityAction(.escape) { setBlindMode(false) }
        .accessibilityAction(named: Text(LocalizedStringKey("watch.nextPage"))) { sendPageTurn(.next) }
        .accessibilityAction(named: Text(LocalizedStringKey("watch.previousPage"))) { sendPageTurn(.prev) }
        .accessibilityAction(named: Text(LocalizedStringKey("watch.blindMode.exitHint"))) { setBlindMode(false) }
    }

    private func setBlindMode(_ enabled: Bool) {
        blindTapClassifier.cancelPendingTap()
        isBlindMode = enabled
        #if os(watchOS)
        WKInterfaceDevice.current().play(enabled ? .start : .stop)
        #endif
        if enabled {
            scheduleBlindHintFade()
        } else {
            blindHintTask?.cancel()
            blindHintTask = nil
            blindHintDimmed = false
        }
        if !isCrownFocused { isCrownFocused = true }
    }

    private func scheduleBlindHintFade() {
        blindHintTask?.cancel()
        blindHintDimmed = false
        blindHintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, isBlindMode else { return }
            blindHintDimmed = true
        }
    }

    private var content: some View {
        GeometryReader { proxy in
            let metrics = WatchRemoteLayoutMetrics.resolve(containerHeight: Double(proxy.size.height))
            VStack(spacing: metrics.sectionSpacing) {
                topStatusArea(height: metrics.topSlotHeight)
                if connectivityManager.remoteControlStyle == .blindTap {
                    blindTapSurface(height: metrics.buttonsTotalHeight)
                } else {
                    pageTurnButtons(metrics: metrics)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .padding(.horizontal, 4)
    }

    private func blindTapSurface(height: Double) -> some View {
        let calmOpacity: Double = isLuminanceReduced ? 0.22 : (connectivityManager.watchPageTurnCount >= 3 ? 0.48 : 0.85)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return ZStack {
            shape.fill(Color.white.opacity(isLuminanceReduced ? 0.03 : 0.07))
                .overlay(shape.strokeBorder(Color.white.opacity(isLuminanceReduced ? 0.04 : 0.10), lineWidth: 0.75))
            VStack(spacing: 4) {
                Text(LocalizedStringKey("watch.blindPad.primary"))
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(calmOpacity))
                Text(LocalizedStringKey("watch.blindPad.secondary"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(calmOpacity * 0.65))
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, minHeight: height, idealHeight: height, maxHeight: height)
        .contentShape(shape)
        .gesture(blindTurnGesture)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(LocalizedStringKey("watch.blindPad.primary")))
        .accessibilityHint(Text(LocalizedStringKey("watch.blindPad.secondary")))
        .accessibilityAction(named: Text(LocalizedStringKey("watch.nextPage"))) { sendPageTurn(.next) }
        .accessibilityAction(named: Text(LocalizedStringKey("watch.previousPage"))) { sendPageTurn(.prev) }
        .accessibilityIdentifier("watch.pageTurn.blindPad")
    }

    private func topStatusArea(height: Double) -> some View {
        let alignment: Alignment = topSlot == .readingDashboard ? .bottom : .center
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: alignment) {
                topSlotContent.frame(maxWidth: .infinity, maxHeight: height, alignment: alignment)
            }
            .clipped()
    }

    private func statusRow<S: ShapeStyle>(
        systemImage: String,
        text: Text,
        alignment: VerticalAlignment = .center,
        style: S,
        minScale: CGFloat
    ) -> some View {
        HStack(alignment: alignment, spacing: 4) {
            Image(systemName: systemImage).imageScale(.small)
            text.lineLimit(2).minimumScaleFactor(minScale)
        }
        .font(.caption2)
        .foregroundStyle(style)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var topSlotContent: some View {
        switch topSlot {
        case .actionableError(let message):
            statusRow(systemImage: "exclamationmark.triangle.fill", text: Text(message), style: Color.orange, minScale: 0.7)
        case .passiveError(let message):
            statusRow(systemImage: "exclamationmark.circle", text: Text(message), alignment: .firstTextBaseline, style: .secondary, minScale: 0.75)
        case .connecting:
            HStack(alignment: .center, spacing: 4) {
                ProgressView().scaleEffect(0.55).frame(width: 12, height: 12)
                Text(LocalizedStringKey("watch.status.connecting")).lineLimit(1).minimumScaleFactor(0.72)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        case .disconnected:
            statusRow(systemImage: "iphone.gen3", text: Text(LocalizedStringKey("watch.hint.openIPhone")), style: .secondary, minScale: 0.72)
        case .connectedIdle:
            VStack(spacing: 2) {
                Label("watch.iphoneConnected", systemImage: "checkmark.circle.fill")
                    .fontWeight(.semibold).foregroundStyle(.green).lineLimit(1)
                Text(LocalizedStringKey(connectivityManager.isRelayConnected ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                    .foregroundStyle(.secondary).lineLimit(2)
            }
            .font(.caption2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
        case .multiReader:
            VStack(spacing: 3) {
                Image(systemName: "ipad.and.iphone").font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
                if connectivityManager.shouldShowCrownHint { crownHintLabel }
            }
        case .readingDashboard: readingDashboard
        case .crownHint: crownHintLabel
        case .empty: Color.clear
        }
    }

    private var crownHintLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "digitalcrown.arrow.clockwise").imageScale(.small)
            Text(LocalizedStringKey("watch.crownHint"))
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .foregroundStyle(.tertiary)
        .lineLimit(1).minimumScaleFactor(0.75)
    }

    private var readingDashboard: some View {
        VStack(spacing: 3) {
            Text(connectivityManager.bookTitle)
                .font(.system(.caption2, design: .rounded).weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .center, spacing: 6) {
                Text(String(format: "%.0f%%", clampedBookProgress * 100))
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .monospacedDigit()
                Spacer(minLength: 2)
                if let startedAt = connectivityManager.readingSessionStartedAt {
                    sessionSummary(startedAt: startedAt)
                }
            }
            .frame(minHeight: 22)
            GeometryReader { barProxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.accentColor.opacity(0.24))
                    Capsule().fill(Color.accentColor).frame(width: barProxy.size.width * clampedBookProgress)
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func sessionSummary(startedAt: Date) -> some View {
        TimelineView(.periodic(from: Date(), by: 1.0)) { context in
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                    Text(elapsedText(at: context.date, since: startedAt)).monospacedDigit()
                }
                Text(String(format: "+%.1f%%", sessionProgressDelta * 100)).monospacedDigit()
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundColor(.secondary)
        }
    }

    private func pageTurnButtons(metrics: WatchRemoteLayoutMetrics) -> some View {
        let prevFont = Font.system(.headline, design: .rounded).weight(.semibold)
        let nextFont = Font.system(.title3, design: .rounded).weight(.bold)
        return VStack(spacing: metrics.buttonSpacing) {
            Button { sendPageTurn(.prev) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(prevFont)
                    Text(LocalizedStringKey("watch.previousPage"))
                }
                .font(prevFont).lineLimit(1).minimumScaleFactor(0.8)
            }
            .buttonStyle(WatchPageTurnButtonStyle(fill: Color.white.opacity(0.22), height: metrics.previousButtonHeight))
            .accessibilityIdentifier("watch.pageTurn.previous")

            Button { sendPageTurn(.next) } label: {
                HStack(spacing: 7) {
                    Text(LocalizedStringKey("watch.nextPage"))
                    Image(systemName: "chevron.right").font(nextFont)
                }
                .font(nextFont).lineLimit(1).minimumScaleFactor(0.8)
            }
            .buttonStyle(WatchPageTurnButtonStyle(
                fill: Color(red: 53 / 255, green: 107 / 255, blue: 239 / 255).opacity(isLuminanceReduced ? 0.45 : 1.0),
                height: metrics.nextButtonHeight
            ))
            .accessibilityIdentifier("watch.pageTurn.next")
        }
        .frame(height: metrics.buttonsTotalHeight)
    }

    private var doubleTapShortcutButton: some View {
        Button { sendPageTurn(.next) } label: { Color.clear.frame(width: 1, height: 1) }
            .buttonStyle(.plain)
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .handGestureShortcutIfEnabled(connectivityManager.doubleTapPageTurn)
    }

    private func sendPageTurn(_ command: PageCommand) {
        #if os(watchOS)
        WKInterfaceDevice.current().play(command == .next ? .click : .directionDown)
        #endif
        if !isCrownFocused { isCrownFocused = true }
        connectivityManager.sendCommand(command)
    }

    private func elapsedText(at date: Date, since startDate: Date) -> String {
        let total = max(0, Int(date.timeIntervalSince(startDate)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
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
    let height: Double

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: height, idealHeight: height, maxHeight: height)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.82 : 1.0)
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
