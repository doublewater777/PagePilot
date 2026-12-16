//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import SwiftUI
import UIKit

/// Bedtime sleep timer options that automatically stop Auto-Turn and let the screen sleep.
enum AutoPageTurnSleepTimer: Int, CaseIterable, Identifiable {
    case off = 0
    case minutes15 = 15
    case minutes30 = 30
    case minutes45 = 45
    case minutes60 = 60

    var id: Int { rawValue }

    var durationSeconds: TimeInterval? {
        guard rawValue > 0 else { return nil }
        return TimeInterval(rawValue * 60)
    }

    var nextOption: Self {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .off }
        return all[(idx + 1) % all.count]
    }

    var localizedTitle: String {
        switch self {
        case .off:
            return NSLocalizedString("auto_turn_sleep_off", comment: "")
        case .minutes15:
            return String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), 15)
        case .minutes30:
            return String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), 30)
        case .minutes45:
            return String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), 45)
        case .minutes60:
            return String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), 60)
        }
    }
}

/// Pure, unit-testable adaptive reading cadence estimator.
/// Learns the user's natural page dwell duration using exponential moving average (EMA)
/// while filtering out brief skims (<4s) and long idle pauses (>65s).
struct AdaptiveReadingPaceTracker {
    static let validSampleRange: ClosedRange<TimeInterval> = 4.0...65.0
    static let intervalClampRange: ClosedRange<TimeInterval> = 5.0...60.0

    private(set) var estimatedSecondsPerPage: TimeInterval?
    private(set) var sampleCount: Int = 0
    private var lastManualTurnTimestamp: TimeInterval?

    mutating func reset() {
        estimatedSecondsPerPage = nil
        sampleCount = 0
        lastManualTurnTimestamp = nil
    }

    /// Records a manual page turn timestamp and updates the smoothed reading cadence.
    /// Returns the newly computed rounded interval when at least 1 valid dwell interval has been observed.
    @discardableResult
    mutating func recordManualPageTurn(at timestamp: TimeInterval) -> TimeInterval? {
        defer { lastManualTurnTimestamp = timestamp }
        guard let previous = lastManualTurnTimestamp else { return estimatedSecondsPerPage }
        let dwell = timestamp - previous
        guard Self.validSampleRange.contains(dwell) else { return estimatedSecondsPerPage }

        let clamped = min(Self.intervalClampRange.upperBound, max(Self.intervalClampRange.lowerBound, dwell))
        if let current = estimatedSecondsPerPage {
            // Smooth with EMA (alpha = 0.35) so a single fast/slow page never jolts the cadence.
            estimatedSecondsPerPage = current * 0.65 + clamped * 0.35
        } else {
            estimatedSecondsPerPage = clamped
        }
        sampleCount += 1
        return estimatedSecondsPerPage
    }

    var suggestedIntervalSeconds: TimeInterval? {
        guard let estimate = estimatedSecondsPerPage else { return nil }
        return min(Self.intervalClampRange.upperBound, max(Self.intervalClampRange.lowerBound, estimate.rounded()))
    }
}

/// Pure, unit-testable state machine for Auto-Turn countdown, progress filament, and sleep timer.
struct AutoPageTurnStateMachine: Equatable {
    static let minInterval: TimeInterval = 5.0
    static let maxInterval: TimeInterval = 60.0
    static let defaultInterval: TimeInterval = 18.0
    static let stepSeconds: TimeInterval = 2.0

    enum TickResult: Equatable {
        case none
        case turnNextPage
        case sleepTimerExpired
    }

    private(set) var isActive: Bool = false
    private(set) var isPaused: Bool = false
    private(set) var intervalSeconds: TimeInterval = defaultInterval
    private(set) var elapsedInCurrentPage: TimeInterval = 0
    private(set) var sleepTimer: AutoPageTurnSleepTimer = .off
    private(set) var sleepRemainingSeconds: TimeInterval?

    var progress: Double {
        guard isActive, intervalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, elapsedInCurrentPage / intervalSeconds))
    }

    var shouldKeepScreenAwake: Bool {
        isActive && !isPaused
    }

    init(
        intervalSeconds: TimeInterval = defaultInterval,
        sleepTimer: AutoPageTurnSleepTimer = .off
    ) {
        self.intervalSeconds = Self.clamp(intervalSeconds)
        self.sleepTimer = sleepTimer
    }

    static func clamp(_ seconds: TimeInterval) -> TimeInterval {
        min(maxInterval, max(minInterval, seconds.rounded()))
    }

    mutating func start(intervalSeconds: TimeInterval? = nil, sleepTimer: AutoPageTurnSleepTimer? = nil) {
        if let intervalSeconds {
            self.intervalSeconds = Self.clamp(intervalSeconds)
        }
        if let sleepTimer {
            self.sleepTimer = sleepTimer
        }
        self.isActive = true
        self.isPaused = false
        self.elapsedInCurrentPage = 0
        self.sleepRemainingSeconds = self.sleepTimer.durationSeconds
    }

    mutating func stop() {
        isActive = false
        isPaused = false
        elapsedInCurrentPage = 0
        sleepRemainingSeconds = nil
    }

    mutating func togglePause() {
        guard isActive else { return }
        isPaused.toggle()
    }

    mutating func setPaused(_ paused: Bool) {
        guard isActive else { return }
        isPaused = paused
    }

    mutating func setInterval(_ seconds: TimeInterval) {
        intervalSeconds = Self.clamp(seconds)
        if elapsedInCurrentPage >= intervalSeconds {
            elapsedInCurrentPage = max(0, intervalSeconds - 0.25)
        }
    }

    mutating func adjustInterval(by delta: TimeInterval) {
        setInterval(intervalSeconds + delta)
    }

    mutating func setSleepTimer(_ timer: AutoPageTurnSleepTimer) {
        sleepTimer = timer
        sleepRemainingSeconds = isActive ? timer.durationSeconds : nil
    }

    /// Resets the current page countdown (called after a manual or automatic page turn).
    mutating func resetPageProgress() {
        elapsedInCurrentPage = 0
    }

    /// Advances the clock by `dt` seconds. Returns `.turnNextPage` or `.sleepTimerExpired` when triggered.
    mutating func tick(dt: TimeInterval) -> TickResult {
        guard isActive, !isPaused, dt > 0 else { return .none }

        if let remaining = sleepRemainingSeconds {
            let nextRemaining = remaining - dt
            if nextRemaining <= 0 {
                stop()
                return .sleepTimerExpired
            }
            sleepRemainingSeconds = nextRemaining
        }

        elapsedInCurrentPage += dt
        if elapsedInCurrentPage >= intervalSeconds {
            elapsedInCurrentPage = 0
            return .turnNextPage
        }
        return .none
    }
}

/// Persistent preferences for Auto-Turn so the reader remembers the user's preferred pace.
enum AutoPageTurnPreferences {
    static let intervalKey = "pagepilot.auto_turn.interval_seconds"
    static let sleepTimerKey = "pagepilot.auto_turn.sleep_timer_minutes"

    static var hasUserCustomizedInterval: Bool {
        UserDefaults.standard.object(forKey: intervalKey) != nil
    }

    static var savedIntervalSeconds: TimeInterval {
        get {
            let raw = UserDefaults.standard.double(forKey: intervalKey)
            return raw > 0 ? AutoPageTurnStateMachine.clamp(raw) : AutoPageTurnStateMachine.defaultInterval
        }
        set {
            UserDefaults.standard.set(AutoPageTurnStateMachine.clamp(newValue), forKey: intervalKey)
        }
    }

    static var savedSleepTimer: AutoPageTurnSleepTimer {
        get {
            let raw = UserDefaults.standard.integer(forKey: sleepTimerKey)
            return AutoPageTurnSleepTimer(rawValue: raw) ?? .off
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: sleepTimerKey)
        }
    }
}

/// Distinguishes a temporary UI obstruction (e.g. menu or sheet open) from genuinely reaching the end of a book.
enum AutoPageTurnStepOutcome: Equatable {
    case turned
    case temporarilyBlocked
    case reachedEnd
}

/// Observable controller driving smooth filament progress and automatic page turns in the active Reader.
@MainActor
final class AutoPageTurnController: ObservableObject {
    @Published private(set) var state: AutoPageTurnStateMachine
    @Published private(set) var suggestedPaceSeconds: TimeInterval?

    var onRequestNextPage: (() async -> AutoPageTurnStepOutcome)?
    var onSleepTimerExpired: (() -> Void)?
    var onActiveStateChanged: ((Bool) -> Void)?

    private var paceTracker = AdaptiveReadingPaceTracker()
    private var tickTimer: Timer?
    private var lastTickDate: Date?
    private var isTurningInFlight: Bool = false
    private var isSystemSuspended: Bool = false

    init() {
        self.state = AutoPageTurnStateMachine(
            intervalSeconds: AutoPageTurnPreferences.savedIntervalSeconds,
            sleepTimer: AutoPageTurnPreferences.savedSleepTimer
        )
    }

    deinit {
        tickTimer?.invalidate()
    }

    var isActive: Bool { state.isActive }
    var isPaused: Bool { state.isPaused }
    var shouldKeepScreenAwake: Bool { state.shouldKeepScreenAwake && !isSystemSuspended }
    var intervalSeconds: TimeInterval { state.intervalSeconds }
    var progress: Double { state.progress }
    var sleepTimer: AutoPageTurnSleepTimer { state.sleepTimer }
    var sleepRemainingSeconds: TimeInterval? { state.sleepRemainingSeconds }

    func recordManualPageTurn(at date: Date = Date()) {
        if let estimate = paceTracker.recordManualPageTurn(at: date.timeIntervalSince1970) {
            suggestedPaceSeconds = AutoPageTurnStateMachine.clamp(estimate)
        }
        if state.isActive {
            state.resetPageProgress()
            lastTickDate = date
        }
    }

    func applyLearnedPace() {
        guard let suggested = suggestedPaceSeconds else { return }
        setInterval(suggested)
    }

    func start() {
        let usedAdaptive: Bool
        let initialInterval: TimeInterval
        if !AutoPageTurnPreferences.hasUserCustomizedInterval, let suggested = suggestedPaceSeconds {
            initialInterval = suggested
            usedAdaptive = true
        } else {
            initialInterval = AutoPageTurnPreferences.savedIntervalSeconds
            usedAdaptive = false
        }
        isSystemSuspended = false
        state.start(intervalSeconds: initialInterval, sleepTimer: AutoPageTurnPreferences.savedSleepTimer)
        reconcileTicker()
        onActiveStateChanged?(true)
        PostHogAnalytics.shared.capture("auto_turn_started", properties: [
            "interval_seconds": Int(state.intervalSeconds),
            "sleep_timer_minutes": state.sleepTimer.rawValue,
            "used_adaptive_pace": usedAdaptive
        ])
    }

    func stop() {
        let wasActive = state.isActive
        isSystemSuspended = false
        stopTicker()
        state.stop()
        if wasActive {
            onActiveStateChanged?(false)
        }
    }

    func toggle() {
        if state.isActive {
            stop()
        } else {
            start()
        }
    }

    func togglePause() {
        guard state.isActive else { return }
        state.togglePause()
        reconcileTicker()
        onActiveStateChanged?(shouldKeepScreenAwake)
    }

    func setPaused(_ paused: Bool) {
        guard state.isActive, state.isPaused != paused else { return }
        state.setPaused(paused)
        reconcileTicker()
        onActiveStateChanged?(shouldKeepScreenAwake)
    }

    /// Temporarily suspends countdown while reader chrome or a modal sheet covers the book,
    /// without altering the user's explicit pause toggle or losing Auto-Turn state.
    func setSystemSuspended(_ suspended: Bool) {
        guard isSystemSuspended != suspended else { return }
        isSystemSuspended = suspended
        reconcileTicker()
        if state.isActive {
            onActiveStateChanged?(shouldKeepScreenAwake)
        }
    }

    func adjustInterval(by delta: TimeInterval) {
        setInterval(state.intervalSeconds + delta)
    }

    func setInterval(_ seconds: TimeInterval) {
        state.setInterval(seconds)
        AutoPageTurnPreferences.savedIntervalSeconds = state.intervalSeconds
    }

    func cycleSleepTimer() {
        setSleepTimer(state.sleepTimer.nextOption)
    }

    func setSleepTimer(_ timer: AutoPageTurnSleepTimer) {
        state.setSleepTimer(timer)
        AutoPageTurnPreferences.savedSleepTimer = timer
    }

    private func reconcileTicker() {
        if state.isActive && !state.isPaused && !isSystemSuspended {
            if tickTimer == nil {
                startTicker()
            } else {
                lastTickDate = Date()
            }
        } else {
            stopTicker()
        }
    }

    private func startTicker() {
        stopTicker()
        lastTickDate = Date()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTicker() {
        tickTimer?.invalidate()
        tickTimer = nil
        lastTickDate = nil
    }

    private func handleTick() {
        guard state.isActive, !state.isPaused, !isSystemSuspended else {
            stopTicker()
            return
        }

        let now = Date()
        let dt = lastTickDate.map { min(0.5, max(0, now.timeIntervalSince($0))) } ?? 0.05
        lastTickDate = now

        guard !isTurningInFlight else { return }

        switch state.tick(dt: dt) {
        case .none:
            break
        case .sleepTimerExpired:
            stopTicker()
            onActiveStateChanged?(false)
            onSleepTimerExpired?()
        case .turnNextPage:
            guard let onRequestNextPage else { return }
            isTurningInFlight = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let outcome = await onRequestNextPage()
                self.isTurningInFlight = false
                self.lastTickDate = Date()
                switch outcome {
                case .turned, .temporarilyBlocked:
                    break
                case .reachedEnd:
                    self.stop()
                }
            }
        }
    }
}

// MARK: - Floating Auto-Turn HUD & Bottom Filament

/// Ultra-subtle bottom 2.5pt glowing progress filament paired with a compact frosted control pill.
struct AutoPageTurnFloatingHUD: View {
    @ObservedObject var controller: AutoPageTurnController
    @ObservedObject var bottomBarModel: ReaderBottomBarModel
    let onClose: () -> Void

    @State private var isExpandedControls: Bool = true
    @State private var collapseToken: Int = 0

    private var isDarkChrome: Bool {
        bottomBarModel.isDarkChrome
    }

    private var sleepBadgeText: String? {
        guard let remaining = controller.sleepRemainingSeconds, remaining > 0 else { return nil }
        let minutes = max(1, Int(ceil(remaining / 60.0)))
        return String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), minutes)
    }

    private var showsAdaptivePaceButton: Bool {
        guard let suggested = controller.suggestedPaceSeconds else { return false }
        return abs(suggested - controller.intervalSeconds) >= 2.0
    }

    private var shouldAutoCollapse: Bool {
        controller.isActive && isExpandedControls && !controller.isPaused
    }

    private func bumpInteraction() {
        collapseToken &+= 1
    }

    var body: some View {
        VStack(spacing: 4) {
            if controller.isActive {
                if isExpandedControls {
                    expandedControlPill
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    collapsedMiniPill
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }

                // Bottom 2pt smooth reading cadence filament pinned in the bottom margin
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(isDarkChrome ? 0.22 : 0.14))
                            .frame(height: 2)
                        Capsule()
                            .fill(AppColors.horizontalGradient)
                            .frame(width: max(4, geo.size.width * CGFloat(controller.progress)), height: 2)
                    }
                }
                .frame(height: 2)
                .padding(.horizontal, 20)
                .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: controller.isActive)
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: isExpandedControls)
        .environment(\.colorScheme, isDarkChrome ? .dark : .light)
        .onChange(of: controller.isActive) { _, active in
            if active {
                isExpandedControls = true
                bumpInteraction()
            }
        }
        .onChange(of: controller.isPaused) { _, paused in
            if paused {
                isExpandedControls = true
            } else {
                bumpInteraction()
            }
        }
        .task(id: "\(shouldAutoCollapse)-\(collapseToken)") {
            guard shouldAutoCollapse else { return }
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            guard !Task.isCancelled, shouldAutoCollapse else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                isExpandedControls = false
            }
        }
    }

    private var collapsedMiniPill: some View {
        HStack {
            Spacer()
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                isExpandedControls = true
                bumpInteraction()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: controller.isPaused ? "pause.fill" : "play.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(AppColors.accentBlue)
                    Text(String(format: NSLocalizedString("auto_turn_seconds_per_page_format", comment: ""), Int(controller.intervalSeconds)))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let sleep = sleepBadgeText {
                        Text("· \(sleep)")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(AppColors.accentBlue.opacity(0.24), lineWidth: 0.6)
                )
                .opacity(0.82)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 16)
        }
    }

    private var expandedControlPill: some View {
        VStack(spacing: 7) {
            if showsAdaptivePaceButton, let suggested = controller.suggestedPaceSeconds {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    controller.applyLearnedPace()
                    bumpInteraction()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        Text(String(format: NSLocalizedString("auto_turn_match_pace_format", comment: ""), Int(suggested)))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(AppColors.accentBlue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(AppColors.accentBlue.opacity(0.30), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                // Play / Pause
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    controller.togglePause()
                } label: {
                    Image(systemName: controller.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(AppColors.actionFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString(controller.isPaused ? "auto_turn_resume" : "auto_turn_pause", comment: ""))

                // Faster (-2s)
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    controller.adjustInterval(by: -AutoPageTurnStateMachine.stepSeconds)
                    bumpInteraction()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(controller.intervalSeconds <= AutoPageTurnStateMachine.minInterval)

                // Current interval label
                Text(String(format: NSLocalizedString("auto_turn_seconds_per_page_format", comment: ""), Int(controller.intervalSeconds)))
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(minWidth: 54)

                // Slower (+2s)
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    controller.adjustInterval(by: AutoPageTurnStateMachine.stepSeconds)
                    bumpInteraction()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(controller.intervalSeconds >= AutoPageTurnStateMachine.maxInterval)

                // Sleep timer cycle
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    controller.cycleSleepTimer()
                    bumpInteraction()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: controller.sleepTimer == .off ? "moon" : "moon.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        if let sleep = sleepBadgeText {
                            Text(sleep)
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(controller.sleepTimer == .off ? .secondary : AppColors.accentBlue)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(
                        (controller.sleepTimer == .off ? Color.primary.opacity(0.06) : AppColors.accentBlue.opacity(0.14)),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("auto_turn_sleep_timer", comment: ""))

                // Collapse to quiet corner pill
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isExpandedControls = false
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)

                // Stop Auto-Turn
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("auto_turn_stop", comment: ""))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isDarkChrome ? .thickMaterial : .ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(isDarkChrome ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(isDarkChrome ? 0.36 : 0.12), radius: 14, y: 6)
        }
    }
}
