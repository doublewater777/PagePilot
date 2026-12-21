import SwiftUI

#if os(watchOS)
import WatchKit
#endif

struct ContentView: View {
    @State private var crownValue: Double = 0.0
    @State private var crownAccumulator = WatchCrownTurnAccumulator()
    @FocusState private var isCrownFocused: Bool
    @EnvironmentObject var connectivityManager: WatchConnectivityManager
    @Environment(\.scenePhase) private var scenePhase

    private var baseThreshold: Double {
        connectivityManager.crownSensitivity
    }

    private var isConnected: Bool {
        connectivityManager.isReachable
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

    private var clampedBookProgress: Double {
        min(max(connectivityManager.bookProgress, 0.0), 1.0)
    }

    private var sessionProgressDelta: Double {
        max(0.0, clampedBookProgress - connectivityManager.readingSessionStartProgress)
    }

    var body: some View {
        ZStack {
            content

            doubleTapShortcutButton
        }
        .focusable()
        .focused($isCrownFocused)
        .onAppear {
            isCrownFocused = true
        }
        #if os(watchOS)
        .digitalCrownRotation(
            $crownValue,
            onChange: { _ in },
            onIdle: {
                crownAccumulator.reset(to: crownValue)
            }
        )
        #endif
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .active {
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
            handleCrownRotation(newValue)
        }
    }

    private var content: some View {
        GeometryReader { proxy in
            let metrics = WatchRemoteLayoutMetrics.resolve(
                containerHeight: Double(proxy.size.height)
            )
            VStack(spacing: metrics.sectionSpacing) {
                topStatusArea(height: metrics.topSlotHeight)

                pageTurnButtons(metrics: metrics)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .padding(.horizontal, 4)
    }

    private func topStatusArea(height: Double) -> some View {
        let alignment: Alignment = topSlot == .readingDashboard ? .bottom : .center
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: alignment) {
                topSlotContent
                    .frame(maxWidth: .infinity, maxHeight: height, alignment: alignment)
            }
            .clipped()
    }

    @ViewBuilder
    private var topSlotContent: some View {
        switch topSlot {
        case .actionableError(let message):
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .imageScale(.small)
                Text(message)
            }
            .font(.caption2)
            .foregroundStyle(.orange)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 4)

        case .passiveError(let message):
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "exclamationmark.circle")
                    .imageScale(.small)
                Text(message)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 4)

        case .connecting:
            HStack(alignment: .center, spacing: 4) {
                ProgressView()
                    .scaleEffect(0.55)
                    .frame(width: 12, height: 12)
                Text(LocalizedStringKey("watch.status.connecting"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

        case .disconnected:
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: "iphone.gen3")
                    .imageScale(.small)
                Text(LocalizedStringKey("watch.hint.openIPhone"))
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 4)

        case .connectedIdle:
            VStack(spacing: 2) {
                Label("watch.iphoneConnected", systemImage: "checkmark.circle.fill")
                    .fontWeight(.semibold)
                    .foregroundStyle(.green)
                    .lineLimit(1)
                Text(LocalizedStringKey(connectivityManager.isRelayConnected
                    ? "watch.hint.openBookIPad" : "watch.hint.openBookIPhone"))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .font(.caption2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.7)

        case .multiReader:
            VStack(spacing: 3) {
                Image(systemName: "ipad.and.iphone")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                if connectivityManager.shouldShowCrownHint {
                    crownHintLabel
                }
            }

        case .readingDashboard:
            readingDashboard

        case .crownHint:
            crownHintLabel

        case .empty:
            Color.clear
        }
    }

    private var crownHintLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "digitalcrown.arrow.clockwise")
                .imageScale(.small)
            Text(LocalizedStringKey("watch.crownHint"))
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var readingDashboard: some View {
        VStack(spacing: 3) {
            Text(connectivityManager.bookTitle)
                .font(.system(.caption2, design: .rounded).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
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
                    Capsule()
                        .fill(Color.accentColor.opacity(0.24))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: barProxy.size.width * clampedBookProgress)
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func sessionSummary(startedAt: Date) -> some View {
        TimelineView(.periodic(from: Date(), by: 1.0)) { context in
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                    Text(elapsedText(at: context.date, since: startedAt))
                        .monospacedDigit()
                }

                Text(String(format: "+%.1f%%", sessionProgressDelta * 100))
                    .monospacedDigit()
            }
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundColor(.secondary)
        }
    }

    private func pageTurnButtons(metrics: WatchRemoteLayoutMetrics) -> some View {
        VStack(spacing: metrics.buttonSpacing) {
            Button {
                sendPageTurn(.prev)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                    Text(LocalizedStringKey("watch.previousPage"))
                }
                .font(.system(.headline, design: .rounded).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .buttonStyle(
                WatchPageTurnButtonStyle(
                    fill: Color.white.opacity(0.22),
                    height: metrics.previousButtonHeight
                )
            )
            .accessibilityIdentifier("watch.pageTurn.previous")

            Button {
                sendPageTurn(.next)
            } label: {
                HStack(spacing: 7) {
                    Text(LocalizedStringKey("watch.nextPage"))
                    Image(systemName: "chevron.right")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                }
                .font(.system(.title3, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .buttonStyle(
                WatchPageTurnButtonStyle(
                    fill: Color(red: 53 / 255, green: 107 / 255, blue: 239 / 255),
                    height: metrics.nextButtonHeight
                )
            )
            .accessibilityIdentifier("watch.pageTurn.next")
        }
        .frame(height: metrics.buttonsTotalHeight)
    }

    private var doubleTapShortcutButton: some View {
        Button {
            sendPageTurn(.next)
        } label: {
            Color.clear
                .frame(width: 1, height: 1)
        }
        .buttonStyle(.plain)
        .opacity(0.01)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .handGestureShortcutIfEnabled(connectivityManager.doubleTapPageTurn)
    }

    private func sendPageTurn(_ command: PageCommand) {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.click)
        #endif
        if !isCrownFocused {
            isCrownFocused = true
        }
        connectivityManager.sendCommand(command)
    }

    private func elapsedText(at date: Date, since startDate: Date) -> String {
        let totalSeconds = max(0, Int(date.timeIntervalSince(startDate)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func handleCrownRotation(_ value: Double) {
        if let direction = crownAccumulator.consume(
            value: value,
            at: Date(),
            baseThreshold: baseThreshold
        ) {
            sendPageTurn(direction)
        }
    }
}

extension View {
    @ViewBuilder
    func handGestureShortcutIfEnabled(_ enabled: Bool) -> some View {
        if #available(watchOS 11, *) {
            self.handGestureShortcut(.primaryAction, isEnabled: enabled)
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
    ContentView()
        .environmentObject(WatchConnectivityManager.shared)
}
#endif

