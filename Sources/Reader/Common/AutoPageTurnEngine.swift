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
    case off = 0, minutes15 = 15, minutes30 = 30, minutes45 = 45, minutes60 = 60

    var id: Int { rawValue }
    var durationSeconds: TimeInterval? { rawValue > 0 ? TimeInterval(rawValue * 60) : nil }

    var nextOption: Self {
        let all = Self.allCases
        return all.firstIndex(of: self).map { all[($0 + 1) % all.count] } ?? .off
    }

    var localizedTitle: String {
        self == .off
            ? NSLocalizedString("auto_turn_sleep_off", comment: "")
            : String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), rawValue)
    }
}

/// Pure, unit-testable adaptive reading cadence estimator using EMA (alpha = 0.35).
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

    @discardableResult
    mutating func recordManualPageTurn(at timestamp: TimeInterval) -> TimeInterval? {
        defer { lastManualTurnTimestamp = timestamp }
        guard let previous = lastManualTurnTimestamp else { return estimatedSecondsPerPage }
        let dwell = timestamp - previous
        guard Self.validSampleRange.contains(dwell) else { return estimatedSecondsPerPage }

        let clamped = min(Self.intervalClampRange.upperBound, max(Self.intervalClampRange.lowerBound, dwell))
        estimatedSecondsPerPage = estimatedSecondsPerPage.map { $0 * 0.65 + clamped * 0.35 } ?? clamped
        sampleCount += 1
        return estimatedSecondsPerPage
    }

    var suggestedIntervalSeconds: TimeInterval? {
        estimatedSecondsPerPage.map { min(Self.intervalClampRange.upperBound, max(Self.intervalClampRange.lowerBound, $0.rounded())) }
    }
}

/// Pure, unit-testable state machine for Auto-Turn countdown, progress filament, and sleep timer.
struct AutoPageTurnStateMachine: Equatable {
    static let minInterval: TimeInterval = 5.0
    static let maxInterval: TimeInterval = 60.0
    static let defaultInterval: TimeInterval = 18.0
    static let stepSeconds: TimeInterval = 2.0

    enum TickResult: Equatable { case none, turnNextPage, sleepTimerExpired }

    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var intervalSeconds: TimeInterval = defaultInterval
    private(set) var elapsedInCurrentPage: TimeInterval = 0
    private(set) var sleepTimer: AutoPageTurnSleepTimer = .off
    private(set) var sleepRemainingSeconds: TimeInterval?

    var progress: Double {
        guard isActive, intervalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, elapsedInCurrentPage / intervalSeconds))
    }

    var shouldKeepScreenAwake: Bool { isActive && !isPaused }

    init(intervalSeconds: TimeInterval = defaultInterval, sleepTimer: AutoPageTurnSleepTimer = .off) {
        self.intervalSeconds = Self.clamp(intervalSeconds)
        self.sleepTimer = sleepTimer
    }

    static func clamp(_ seconds: TimeInterval) -> TimeInterval {
        min(maxInterval, max(minInterval, seconds.rounded()))
    }

    mutating func start(intervalSeconds: TimeInterval? = nil, sleepTimer: AutoPageTurnSleepTimer? = nil) {
        if let intervalSeconds { self.intervalSeconds = Self.clamp(intervalSeconds) }
        if let sleepTimer { self.sleepTimer = sleepTimer }
        isActive = true
        isPaused = false
        elapsedInCurrentPage = 0
        sleepRemainingSeconds = self.sleepTimer.durationSeconds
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
        if elapsedInCurrentPage >= intervalSeconds { elapsedInCurrentPage = max(0, intervalSeconds - 0.25) }
    }

    mutating func adjustInterval(by delta: TimeInterval) { setInterval(intervalSeconds + delta) }

    mutating func setSleepTimer(_ timer: AutoPageTurnSleepTimer) {
        sleepTimer = timer
        sleepRemainingSeconds = isActive ? timer.durationSeconds : nil
    }

    mutating func resetPageProgress() { elapsedInCurrentPage = 0 }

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
        set { UserDefaults.standard.set(AutoPageTurnStateMachine.clamp(newValue), forKey: intervalKey) }
    }

    static var savedSleepTimer: AutoPageTurnSleepTimer {
        get { AutoPageTurnSleepTimer(rawValue: UserDefaults.standard.integer(forKey: sleepTimerKey)) ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: sleepTimerKey) }
    }
}

enum AutoPageTurnStepOutcome: Equatable { case turned, temporarilyBlocked, reachedEnd }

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
    private var isTurningInFlight = false
    private var isSystemSuspended = false

    init() {
        self.state = AutoPageTurnStateMachine(
            intervalSeconds: AutoPageTurnPreferences.savedIntervalSeconds,
            sleepTimer: AutoPageTurnPreferences.savedSleepTimer
        )
    }

    deinit { tickTimer?.invalidate() }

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
        if let suggested = suggestedPaceSeconds { setInterval(suggested) }
    }

    func start() {
        let usedAdaptive = !AutoPageTurnPreferences.hasUserCustomizedInterval && suggestedPaceSeconds != nil
        let initialInterval = usedAdaptive ? suggestedPaceSeconds! : AutoPageTurnPreferences.savedIntervalSeconds
        isSystemSuspended = false
        state.start(intervalSeconds: initialInterval, sleepTimer: AutoPageTurnPreferences.savedSleepTimer)
        reconcileTicker()
        onActiveStateChanged?(true)
        PostHogAnalytics.shared.capture("auto_turn_started", properties: [
            "interval_seconds": Int(state.intervalSeconds),
            "sleep_timer_minutes": state.sleepTimer.rawValue,
            "used_adaptive_pace": usedAdaptive,
        ])
    }

    func stop() {
        let wasActive = state.isActive
        isSystemSuspended = false
        stopTicker()
        state.stop()
        if wasActive { onActiveStateChanged?(false) }
    }

    func toggle() { state.isActive ? stop() : start() }
    func togglePause() { setPaused(!state.isPaused) }

    func setPaused(_ paused: Bool) {
        guard state.isActive, state.isPaused != paused else { return }
        state.setPaused(paused)
        reconcileTicker()
        onActiveStateChanged?(shouldKeepScreenAwake)
    }

    func setSystemSuspended(_ suspended: Bool) {
        guard isSystemSuspended != suspended else { return }
        isSystemSuspended = suspended
        reconcileTicker()
        if state.isActive { onActiveStateChanged?(shouldKeepScreenAwake) }
    }

    func adjustInterval(by delta: TimeInterval) { setInterval(state.intervalSeconds + delta) }

    func setInterval(_ seconds: TimeInterval) {
        state.setInterval(seconds)
        AutoPageTurnPreferences.savedIntervalSeconds = state.intervalSeconds
    }

    func cycleSleepTimer() { setSleepTimer(state.sleepTimer.nextOption) }

    func setSleepTimer(_ timer: AutoPageTurnSleepTimer) {
        state.setSleepTimer(timer)
        AutoPageTurnPreferences.savedSleepTimer = timer
    }

    private func reconcileTicker() {
        guard state.isActive && !state.isPaused && !isSystemSuspended else { stopTicker(); return }
        if tickTimer == nil { startTicker() } else { lastTickDate = Date() }
    }

    private func startTicker() {
        stopTicker()
        lastTickDate = Date()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleTick() }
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
        guard state.isActive, !state.isPaused, !isSystemSuspended else { stopTicker(); return }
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
                if outcome == .reachedEnd { self.stop() }
            }
        }
    }
}

// MARK: - Floating Auto-Turn HUD & Bottom Filament

struct AutoPageTurnFloatingHUD: View {
    @ObservedObject var controller: AutoPageTurnController
    @ObservedObject var bottomBarModel: ReaderBottomBarModel
    let onClose: () -> Void

    @State private var isExpandedControls = true
    @State private var collapseToken = 0

    private var isDarkChrome: Bool { bottomBarModel.isDarkChrome }
    private var shouldAutoCollapse: Bool { controller.isActive && isExpandedControls && !controller.isPaused }
    private var intervalText: String {
        String(format: NSLocalizedString("auto_turn_seconds_per_page_format", comment: ""), Int(controller.intervalSeconds))
    }

    private var sleepBadgeText: String? {
        guard let remaining = controller.sleepRemainingSeconds, remaining > 0 else { return nil }
        return String(format: NSLocalizedString("auto_turn_sleep_minutes_format", comment: ""), max(1, Int(ceil(remaining / 60.0))))
    }

    private var showsAdaptivePaceButton: Bool {
        controller.suggestedPaceSeconds.map { abs($0 - controller.intervalSeconds) >= 2.0 } ?? false
    }

    private func bumpInteraction() { collapseToken &+= 1 }

    var body: some View {
        VStack(spacing: 4) {
            if controller.isActive {
                if isExpandedControls {
                    expandedControlPill.transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    collapsedMiniPill.transition(.opacity.combined(with: .scale(scale: 0.94)))
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(isDarkChrome ? 0.22 : 0.14)).frame(height: 2)
                        Capsule().fill(AppColors.horizontalGradient).frame(width: max(4, geo.size.width * CGFloat(controller.progress)), height: 2)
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
            if active { isExpandedControls = true; bumpInteraction() }
        }
        .onChange(of: controller.isPaused) { _, paused in
            if paused { isExpandedControls = true } else { bumpInteraction() }
        }
        .task(id: "\(shouldAutoCollapse)-\(collapseToken)") {
            guard shouldAutoCollapse else { return }
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            guard !Task.isCancelled, shouldAutoCollapse else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { isExpandedControls = false }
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
                    Text(intervalText)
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
                .overlay(Capsule().stroke(AppColors.accentBlue.opacity(0.24), lineWidth: 0.6))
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
                        Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold))
                        Text(String(format: NSLocalizedString("auto_turn_match_pace_format", comment: ""), Int(suggested)))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(AppColors.accentBlue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(AppColors.accentBlue.opacity(0.30), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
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

                intervalStepButton(icon: "minus", delta: -AutoPageTurnStateMachine.stepSeconds, disabled: controller.intervalSeconds <= AutoPageTurnStateMachine.minInterval)

                Text(intervalText)
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(minWidth: 54)

                intervalStepButton(icon: "plus", delta: AutoPageTurnStateMachine.stepSeconds, disabled: controller.intervalSeconds >= AutoPageTurnStateMachine.maxInterval)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    controller.cycleSleepTimer()
                    bumpInteraction()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: controller.sleepTimer == .off ? "moon" : "moon.fill").font(.system(size: 11.5, weight: .semibold))
                        if let sleep = sleepBadgeText {
                            Text(sleep).font(.system(size: 11, weight: .bold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(controller.sleepTimer == .off ? .secondary : AppColors.accentBlue)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(controller.sleepTimer == .off ? Color.primary.opacity(0.06) : AppColors.accentBlue.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("auto_turn_sleep_timer", comment: ""))

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isExpandedControls = false
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 11.5, weight: .bold)).foregroundStyle(.secondary).frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)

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
            .overlay(Capsule().stroke(isDarkChrome ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(isDarkChrome ? 0.36 : 0.12), radius: 14, y: 6)
        }
    }

    private func intervalStepButton(icon: String, delta: TimeInterval, disabled: Bool) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            controller.adjustInterval(by: delta)
            bumpInteraction()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
