//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

enum RemoteReaderState: Equatable {
    case unselected, checking, disconnected, waitingForBook, ready, proRequired

    static func resolve(hasTarget: Bool, connected: Bool, snapshot: PhoneControlSnapshot?) -> Self {
        guard hasTarget else { return .unselected }
        guard let snapshot else { return .checking }
        guard connected else { return .disconnected }
        if snapshot.errorCode == WatchPageTurnErrorCode.proRequired { return .proRequired }
        if snapshot.errorCode == WatchPageTurnErrorCode.navigatorNotReady { return .waitingForBook }
        guard snapshot.ok else { return .disconnected }
        return snapshot.readerReady ? .ready : .waitingForBook
    }
}

extension View {
    /// Readium sometimes publishes the location after acknowledging a turn; query status only.
    func refreshProgressAfterTurn(id: UUID?, targetID: String?, snapshot: Binding<PhoneControlSnapshot?>) -> some View {
        task(id: id) { @MainActor in
            guard id != nil, let targetID, let turn = snapshot.wrappedValue,
                  turn.ok, turn.readerReady, turn.didTurnPage == true else { return }
            for delay in [180, 520] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard PagePilotNearbySelectionStore.selectedTarget()?.id == targetID else { return }
                let status = await withCheckedContinuation { continuation in
                    WatchPageTurnService.shared.fetchSelectedIPadStatus { continuation.resume(returning: $0) }
                }
                guard !Task.isCancelled, status.ok, snapshot.wrappedValue == turn,
                      PagePilotNearbySelectionStore.selectedTarget()?.id == targetID else { return }
                if !status.readerReady || status.bookTitle != turn.bookTitle || status.bookProgress != turn.bookProgress {
                    snapshot.wrappedValue = status
                    return
                }
            }
        }
    }
}

struct RemoteStage<Paper: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let layout: PaintedLayout
    var turns = 0
    @ViewBuilder let paper: Paper

    var body: some View {
        let stack = layout.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        stack {
            PaintedScene(name: "TourTurnPhone", scale: 2.09, point: UnitPoint(x: 0.586, y: 0), spot: UnitPoint(x: 0.5, y: 0)) { side in
                PaintedScreen()
                    .fill(.white)
                    .blur(radius: side * 0.004)
                    .frame(width: side, height: side)
                    .blendMode(.plusLighter)
                    .phaseAnimator([0, 0.24], trigger: turns) { screen, light in
                        screen.opacity(light)
                    } animation: { .easeOut(duration: $0 == 0 ? 0.6 : 0.1) }
            }
            .paintedEdges(layout)
            .overWords(layout)
            .accessibilityHidden(true)
            .frame(
                width: layout.isWide ? layout.paintingWidth : nil,
                height: layout.isWide ? nil : (typeSize.isAccessibilitySize ? layout.insets.top + 140 : layout.paintingHeight(0.42, typeSize).upperBound)
            )
            VStack(spacing: 0) { paper }
                .multilineTextAlignment(.center)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                .frame(maxWidth: 480, maxHeight: .infinity, alignment: layout.isWide ? .center : .top)
                .padding(.horizontal, 24)
                .padding(.top, layout.isWide ? layout.headerBottom : -14)
                .padding(.bottom, max(layout.insets.bottom, 16) + 4)
                .padding(.leading, layout.isWide ? 0 : layout.insets.leading)
                .padding(.trailing, layout.insets.trailing)
                .frame(maxWidth: .infinity)
        }
    }
}

struct RemoteNotice<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let page = VStack(spacing: 0) { content }
        ViewThatFits(in: .vertical) {
            page
            ScrollView(showsIndicators: false) { page }
        }
    }
}

struct RemoteSheet<Paper: View>: View {
    @Environment(\.dismiss) private var dismiss
    var turns = 0
    @ViewBuilder let paper: (PaintedLayout) -> Paper

    var body: some View {
        PaintedReader { layout in
            RemoteStage(layout: layout, turns: turns) { paper(layout) }
                .overlay(alignment: .top) {
                    HStack {
                        Spacer()
                        Button { dismiss() } label: { RoundIcon(name: "xmark", onPainting: !layout.isWide) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("close_button"))
                    }
                    .paintedHeaderPlace(layout)
                }
        }
        .appSheetStyle(.painted)
    }
}

private struct PaintedScreen: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addLines([(0.4975, 0.1645), (0.679, 0.163), (0.69, 0.401), (0.4825, 0.401)].map {
                CGPoint(x: rect.width * $0.0, y: rect.height * $0.1)
            })
            path.closeSubpath()
        }
    }
}

// MARK: - Zero-Delay Apple TV Remote-Style Phone Control

/// Full-screen remote for a nearby iPad or Mac.
/// - Zero-delay tap anywhere -> Next Page (0ms disambiguation on touch-up)
/// - Swipe down (`↓`), swipe right (`→`), or 2-finger tap -> Previous Page (tactile cocking detent + pull-back cancel)
/// - Resting thumb (>320ms) & palm touches -> silently disarmed (rest your thumb naturally between pages)
/// - Slumber Guard: protects bookmarks after 5 min idle and restores iOS auto-lock after 12 min idle
/// - All low-frequency controls live cleanly in the always-visible top bar (never trapping exit, never mis-tapped)
struct PhoneControlView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared

    @State private var inForeground = true
    @State private var selectedTarget: PagePilotNearbyTarget?
    @State private var readerSnapshot: PhoneControlSnapshot?
    @State private var requestID: UUID?
    @State private var turns = 0
    @State private var turnFeedback: String?
    @State private var feedbackID = UUID()
    @State private var inFlightTurns = 0
    @State private var sessionEpoch = UUID()
    @State private var pendingTurnCommands: [PageCommand] = []
    @State private var idempotentTracker = IdempotentTurnTracker()
    @State private var lastPressedDirection: PageCommand?
    @State private var isSwipeBackArmed = false
    @State private var flashTask: Task<Void, Never>?
    @AppStorage(RemoteTurnControlStyle.userDefaultsKey)
    private var controlStyleRaw: String = RemoteTurnControlStyle.blindTap.rawValue
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey)
    private var volumeKeyEnabled = false
    @State private var isChoosing = false
    @State private var showPaywall = false
    @State private var paywallSource = "phone_control_mode"
    @State private var isDimmed = false
    @State private var lastInteractionAt = Date()
    @State private var slumberStage: SlumberGuardStage = .active
    @State private var volumeBridge = PhoneControlVolumeBridge()
    #if !targetEnvironment(macCatalyst)
    @State private var dimmedScreen: UIScreen?
    @State private var previousBrightness: CGFloat = 0
    #endif
    @State private var previousIdleTimerDisabled = false

    private var readerState: RemoteReaderState {
        RemoteReaderState.resolve(hasTarget: selectedTarget != nil, connected: watchService.isIPadLinkConnected, snapshot: readerSnapshot)
    }
    private var isSending: Bool { inFlightTurns > 0 }
    private var isReady: Bool { readerState == .ready && !isChoosing }
    private var controlStyle: RemoteTurnControlStyle { RemoteTurnControlStyle(rawValue: controlStyleRaw) ?? .blindTap }
    private var effectiveScheme: ColorScheme { isDimmed ? .dark : colorScheme }
    private var canControlRemote: Bool { proPurchase.hasProAccess }
    private var keepsAsking: Bool {
        (readerState == .waitingForBook || readerState == .disconnected) && inForeground && !isChoosing && !showPaywall
    }
    private var currentPositionKey: String {
        guard let snap = readerSnapshot else { return "none" }
        let bucket = Int((min(max(snap.bookProgress, 0.0), 1.0) * 10_000).rounded())
        return "\(snap.bookTitle)|\(bucket)"
    }

    var body: some View {
        Group {
            if isReady, let readerSnapshot {
                activeTrackpadRemote(readerSnapshot)
                    .transition(.opacity)
            } else {
                setupAndNoticeStage
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isReady)
        .animation(.easeInOut(duration: 0.20), value: isDimmed)
        .animation(.easeInOut(duration: 0.20), value: controlStyleRaw)
        .animation(.easeInOut(duration: 0.22), value: slumberStage)
        .environment(\.colorScheme, effectiveScheme)
        .environment(\.locale, AppAppearancePreferences.locale)
        .refreshProgressAfterTurn(
            id: inForeground && isReady && !showPaywall && requestID == nil ? feedbackID : nil,
            targetID: selectedTarget?.id, snapshot: $readerSnapshot
        )
        .task(id: feedbackID) {
            guard turnFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.25)) } catch { return }
            turnFeedback = nil
        }
        .task(id: keepsAsking) {
            while keepsAsking {
                do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                guard !Task.isCancelled, keepsAsking else { return }
                fetchRemoteStatus()
            }
        }
        // Adaptive Slumber Guard monitor (protects bookmarks at 5 min, restores auto-lock at 12 min)
        .task(id: isReady && inForeground) {
            guard isReady && inForeground else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard !Task.isCancelled, isReady, inForeground else { return }
                let resolved = SlumberGuardStage.resolve(idleSeconds: Date().timeIntervalSince(lastInteractionAt))
                if resolved != slumberStage {
                    slumberStage = resolved
                    syncIdleTimerForSlumberStage()
                }
            }
        }
        .onChange(of: watchService.latestIPadSnapshot) { _, pushed in
            guard inForeground, !isChoosing, let pushed, selectedTarget != nil else { return }
            readerSnapshot = pushed
            idempotentTracker.acknowledge(newPositionKey: currentPositionKey)
        }
        .onChange(of: isReady) { _, ready in
            if ready { wakeFromSlumber(haptic: false) }
            syncVolumeBridge(restoreBrightnessIf: !ready)
        }
        .onChange(of: showPaywall) { _, showing in syncVolumeBridge(restoreBrightnessIf: showing) }
        .onChange(of: proPurchase.hasProAccess) { _, _ in syncVolumeBridge() }
        .sheet(isPresented: $showPaywall, onDismiss: refreshSelectedDeviceAndStatus) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear {
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            wakeFromSlumber(haptic: false)
            watchService.activate()
            refreshSelectedDeviceAndStatus()
            registerVolumeKeys()
            PostHogAnalytics.shared.screen("phone_control")
            PostHogAnalytics.shared.capture("phone_control_opened", properties: [
                "destination": "nearbyDevice",
                "has_pro": proPurchase.hasProAccess,
                "has_target": selectedTarget != nil,
            ])
        }
        .onDisappear {
            flashTask?.cancel()
            flashTask = nil
            VolumeKeyService.shared.unregister(volumeBridge)
            invalidateRemoteRequests()
            setDimmed(false, haptic: false)
            pendingTurnCommands.removeAll()
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            inForeground = true
            wakeFromSlumber(haptic: false)
            syncVolumeBridge()
            VolumeKeyService.shared.refresh(for: volumeBridge)
            if !isChoosing && !showPaywall && !isSending { refreshSelectedDeviceAndStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            inForeground = false
            syncVolumeBridge(restoreBrightnessIf: true)
            invalidateRemoteRequests()
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, connected in
            if !connected {
                invalidateRemoteRequests()
                readerSnapshot = .error(WatchPageTurnErrorCode.iPadNotFound)
            } else if !isChoosing && inForeground {
                fetchRemoteStatus()
            }
        }
    }

    // MARK: - Setup & Connecting Stage (Editorial Painting)

    private var setupAndNoticeStage: some View {
        PaintedReader { layout in
            RemoteStage(layout: layout.wholeWidth, turns: turns) {
                if isChoosing || readerState == .unselected {
                    NearbyIPadList(layout: layout) {
                        isChoosing = false
                        refreshSelectedDeviceAndStatus()
                    }
                } else {
                    RemoteNotice { notice(layout) }
                }
            }
            .overlay(alignment: .top) {
                HStack {
                    Spacer()
                    Button(action: closeRemote) {
                        RoundIcon(name: "xmark", onPainting: !layout.isWide)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(meL10n("close_button"))
                }
                .paintedHeaderPlace(layout)
            }
        }
    }

    // MARK: - Active Remote Canvas (100% of Lower 85% Reserved for Thumbs)

    private var activeCanvasBackground: Color {
        if isDimmed { return .black }
        return effectiveScheme == .dark
            ? Color(red: 0.045, green: 0.055, blue: 0.082)
            : Color(red: 0.955, green: 0.942, blue: 0.918)
    }

    private func activeTrackpadRemote(_ book: PhoneControlSnapshot) -> some View {
        ZStack {
            activeCanvasBackground.ignoresSafeArea()

            VStack(spacing: 14) {
                activeTopBar(book)
                    .padding(.top, 6)

                if controlStyle == .blindTap {
                    appleTVTrackpad(book)
                } else {
                    classicAsymmetricPaddles(book)
                }

                if !proPurchase.hasProAccess {
                    ProNote(key: "phone_control_pro_banner") { presentPaywall(source: "phone_control_inline_pill") }
                        .padding(.bottom, 2)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
            .frame(maxWidth: 520, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .gesture(swipe, including: controlStyle != .blindTap ? .all : .subviews)
    }

    /// Always-visible top bar holding ALL low-frequency controls (device, mode switch, dim, close)
    /// so blind-tapping the lower surface never accidentally hits settings or exit.
    private func activeTopBar(_ book: PhoneControlSnapshot) -> some View {
        let controlFill: Color = isDimmed
            ? Color.white.opacity(0.09)
            : (effectiveScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
        let controlStroke: Color = isDimmed
            ? Color.white.opacity(0.16)
            : (effectiveScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
        let primaryLabel: Color = isDimmed
            ? Color.white.opacity(0.62)
            : (effectiveScheme == .dark ? Color.white.opacity(0.88) : AppColors.primaryText)

        return HStack(spacing: 8) {
            Button { isChoosing = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: selectedTarget?.systemImage ?? "ipad")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isDimmed ? PhoneTrackpadPalette.arcBright.opacity(0.68) : AppColors.accentBlue)
                    Text(selectedTarget?.name ?? "iPad")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(primaryLabel)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(primaryLabel.opacity(0.65))
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(controlFill, in: Capsule())
                .overlay(Capsule().strokeBorder(controlStroke, lineWidth: 0.75))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(meL10n("remote_change")))

            Spacer(minLength: 4)

            // 1-tap Blind Tap <-> Classic Buttons toggle (safely in top bar, synced to Apple Watch)
            Button(action: toggleControlStyle) {
                Image(systemName: controlStyle == .blindTap ? "rectangle.split.1x2" : "hand.tap")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(primaryLabel)
                    .frame(width: 40, height: 40)
                    .background(controlFill, in: Circle())
                    .overlay(Circle().strokeBorder(controlStroke, lineWidth: 0.75))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(controlStyle == .blindTap ? "remote_style_classic_title" : "remote_style_blind_tap_title"))
            .accessibilityIdentifier("phoneControl.styleToggle")

            // 1-tap Minimum Brightness Toggle (never traps the user)
            Button(action: toggleDimmed) {
                Image(systemName: isDimmed ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(
                        isDimmed
                            ? Color(red: 0.96, green: 0.85, blue: 0.62).opacity(0.84)
                            : primaryLabel
                    )
                    .frame(width: 40, height: 40)
                    .background(controlFill, in: Circle())
                    .overlay(
                        Circle().strokeBorder(
                            isDimmed ? Color(red: 0.96, green: 0.85, blue: 0.62).opacity(0.32) : controlStroke,
                            lineWidth: 0.85
                        )
                    )
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(meL10n(isDimmed ? "remote_restore_screen" : "remote_dim_screen")))
            .accessibilityIdentifier("phoneControl.dimToggle")

            // Always-visible Close button
            Button(action: closeRemote) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(primaryLabel)
                    .frame(width: 40, height: 40)
                    .background(controlFill, in: Circle())
                    .overlay(Circle().strokeBorder(controlStroke, lineWidth: 0.75))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(meL10n("close_button"))
            .accessibilityIdentifier("phoneControl.close")
        }
    }

    /// Expansive zero-delay blind touchpad (resting thumb allowed, swipe down/right back).
    private func appleTVTrackpad(_ book: PhoneControlSnapshot) -> some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        let clampedProgress = min(max(book.bookProgress, 0.0), 1.0)
        let isNextPulse = lastPressedDirection == .next
        let isPrevPulse = lastPressedDirection == .prev || isSwipeBackArmed
        let isArmored = slumberStage != .active

        let surfaceFill: AnyShapeStyle = {
            if isDimmed {
                return AnyShapeStyle(
                    LinearGradient(
                        colors: [Color(white: 0.05), Color(white: 0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            if effectiveScheme == .dark {
                return AnyShapeStyle(
                    LinearGradient(
                        colors: [Color(red: 0.10, green: 0.125, blue: 0.185), Color(red: 0.068, green: 0.084, blue: 0.125)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color(red: 0.13, green: 0.165, blue: 0.235), Color(red: 0.088, green: 0.112, blue: 0.165)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }()

        let rimGradient = LinearGradient(
            colors: [
                Color.white.opacity(isDimmed ? 0.16 : 0.22),
                Color.white.opacity(isDimmed ? 0.05 : 0.06),
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        let titleOpacity: Double = isDimmed ? 0.54 : 0.92
        let hintOpacity: Double = isDimmed ? 0.40 : (turns >= 3 ? 0.44 : 0.68)

        return ZStack {
            if lastPressedDirection != nil || isSwipeBackArmed {
                RadialGradient(
                    colors: [
                        PhoneTrackpadPalette.arcBright.opacity(isDimmed ? 0.15 : 0.22),
                        .clear,
                    ],
                    center: isNextPulse ? UnitPoint(x: 0.68, y: 0.46) : UnitPoint(x: 0.32, y: 0.46),
                    startRadius: 16,
                    endRadius: 210
                )
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack(spacing: 0) {
                Spacer(minLength: 20)

                HStack(spacing: 18) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PhoneTrackpadPalette.arcBright.opacity(isPrevPulse ? (isDimmed ? 0.65 : 0.95) : 0))
                        .offset(x: isPrevPulse ? -4 : 0)
                        .frame(width: 22)

                    PhoneTrackpadProgressRing(
                        progression: clampedProgress,
                        size: 92,
                        lineWidth: 4.5,
                        dimmed: isDimmed || isArmored,
                        pulsing: lastPressedDirection != nil
                    )
                    .scaleEffect(isNextPulse ? 1.035 : (isPrevPulse ? 0.97 : 1.0))

                    Image(systemName: "chevron.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PhoneTrackpadPalette.arcBright.opacity(isNextPulse ? (isDimmed ? 0.65 : 0.95) : 0))
                        .offset(x: isNextPulse ? 4 : 0)
                        .frame(width: 22)
                }
                .animation(.easeOut(duration: 0.16), value: lastPressedDirection)
                .animation(.easeOut(duration: 0.12), value: isSwipeBackArmed)

                VStack(spacing: 6) {
                    Text(book.bookTitle.isEmpty ? meL10n("phone_control_ready_title") : book.bookTitle)
                        .font(.system(.title3, design: .serif, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(isArmored ? titleOpacity * 0.68 : titleOpacity))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.82)

                    if let turnFeedback {
                        Text(turnFeedback)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color.orange.opacity(isDimmed ? 0.68 : 0.92))
                    }
                }
                .padding(.top, 18)
                .padding(.horizontal, 28)

                Spacer(minLength: 24)

                if !isArmored {
                    VStack(spacing: 5) {
                        Text("remote_blind_mode_hint")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(hintOpacity))

                        if volumeKeyEnabled {
                            HStack(spacing: 5) {
                                Image(systemName: "speaker.wave.2")
                                    .font(.system(size: 11, weight: .medium))
                                Text("tour_control_label_volume")
                                    .font(.system(size: 12, weight: .regular, design: .rounded))
                            }
                            .foregroundStyle(Color.white.opacity(hintOpacity * 0.8))
                        }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 26)
                }
            }
            .allowsHitTesting(false)

            // Zero-delay touch surface with resting-thumb disarm & swipe-back cocking detent
            PhoneControlBlindTouchSurface(
                isBookmarkArmored: isArmored,
                onArmedPreviousChanged: { armed in
                    isSwipeBackArmed = armed
                    if armed {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.35)
                    }
                },
                onCommand: { command, method in
                    isSwipeBackArmed = false
                    trigger(command, inputMethod: method)
                },
                onUnlockFromSlumber: {
                    wakeFromSlumber(haptic: true)
                }
            )

            // Slumber Guard unlock pill (only appears after 5+ min idle to protect bookmark)
            if isArmored {
                VStack {
                    Spacer()
                    Button { wakeFromSlumber(haptic: true) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text("remote_slumber_armor_hint")
                                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                        }
                        .foregroundStyle(Color.white.opacity(isDimmed ? 0.70 : 0.92))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(isDimmed ? 0.12 : 0.16), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 26)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surfaceFill, in: shape)
        .overlay(shape.strokeBorder(rimGradient, lineWidth: 1))
        .clipShape(shape)
        .shadow(color: isDimmed ? .clear : Color.black.opacity(effectiveScheme == .dark ? 0.32 : 0.14), radius: 18, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("remote_blind_pad_primary"))
        .accessibilityHint(Text("remote_blind_pad_secondary"))
        .accessibilityAction(named: Text("nearby_ipad_next")) { trigger(.next, inputMethod: .blindTap) }
        .accessibilityAction(named: Text("nearby_ipad_prev")) { trigger(.prev, inputMethod: .swipe) }
    }

    /// Classic Buttons layout: compact reading header + Fitts's Law 27% / 73% paddles.
    private func classicAsymmetricPaddles(_ book: PhoneControlSnapshot) -> some View {
        let clampedProgress = min(max(book.bookProgress, 0.0), 1.0)
        let titleColor: Color = isDimmed
            ? Color.white.opacity(0.58)
            : (effectiveScheme == .dark ? Color.white.opacity(0.92) : AppColors.primaryText)
        let secondaryColor: Color = isDimmed
            ? Color.white.opacity(0.42)
            : (effectiveScheme == .dark ? Color.white.opacity(0.60) : AppColors.secondaryText)

        return VStack(spacing: 14) {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(book.bookTitle.isEmpty ? meL10n("phone_control_ready_title") : book.bookTitle)
                        .font(.system(.headline, design: .serif, weight: .semibold))
                        .foregroundStyle(titleColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(turnFeedback ?? formattedProgress(clampedProgress))
                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(turnFeedback != nil ? Color.orange.opacity(0.85) : secondaryColor)
                }

                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill((effectiveScheme == .dark || isDimmed ? Color.white : Color.black).opacity(isDimmed ? 0.12 : 0.14))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        PhoneTrackpadPalette.arcStart.opacity(isDimmed ? 0.45 : 0.90),
                                        PhoneTrackpadPalette.arcBright.opacity(isDimmed ? 0.55 : 1.0),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(6, bar.size.width * clampedProgress))
                    }
                }
                .frame(height: 3.5)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)

            GeometryReader { proxy in
                let gap: CGFloat = 14
                let prevHeight = max(68, (proxy.size.height - gap) * 0.27)
                VStack(spacing: gap) {
                    remoteButton(.prev)
                        .frame(height: prevHeight)
                    remoteButton(.next)
                }
            }
            .frame(minHeight: 240)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func remoteButton(_ command: PageCommand) -> some View {
        let next = command == .next
        let title = meL10n(next ? "nearby_ipad_next" : "nearby_ipad_prev")
        let highlighted = lastPressedDirection == command
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)

        let fill: AnyShapeStyle = {
            if next {
                if isDimmed {
                    return AnyShapeStyle(
                        LinearGradient(
                            colors: [Color(red: 0.08, green: 0.13, blue: 0.22), Color(red: 0.04, green: 0.07, blue: 0.12)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                return AnyShapeStyle(
                    LinearGradient(
                        colors: [Color(red: 0.17, green: 0.28, blue: 0.48), Color(red: 0.10, green: 0.17, blue: 0.31)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            if isDimmed { return AnyShapeStyle(Color.white.opacity(0.07)) }
            return effectiveScheme == .dark
                ? AnyShapeStyle(Color.white.opacity(0.10))
                : AnyShapeStyle(AppColors.cardBackground)
        }()

        let fg: Color = {
            if next { return Color.white.opacity(isDimmed ? 0.65 : 0.96) }
            return isDimmed
                ? Color.white.opacity(0.55)
                : (effectiveScheme == .dark ? Color.white.opacity(0.86) : AppColors.primaryText)
        }()

        let border: Color = next
            ? PhoneTrackpadPalette.arcBright.opacity(isDimmed ? 0.24 : 0.42)
            : Color.white.opacity(isDimmed ? 0.12 : (effectiveScheme == .dark ? 0.14 : 0.0))

        return Button { trigger(command, inputMethod: .tap) } label: {
            HStack(spacing: 12) {
                if !next { Image(systemName: "chevron.left") }
                Text(title).lineLimit(1).minimumScaleFactor(0.75)
                if next { Image(systemName: "chevron.right") }
            }
            .font(.system(next ? .title : .title3, design: .rounded, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: shape)
            .overlay(
                shape.strokeBorder(
                    next || effectiveScheme == .dark || isDimmed ? border : Color.black.opacity(0.08),
                    lineWidth: 0.9
                )
            )
            .brightness(highlighted ? (next ? 0.10 : 0.05) : 0)
            .scaleEffect(highlighted ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: highlighted)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - Top Controls, Slumber Guard & Brightness

    private func toggleControlStyle() {
        let next: RemoteTurnControlStyle = controlStyle == .blindTap ? .classicButtons : .blindTap
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
        wakeFromSlumber(haptic: false)
        withAnimation(.easeOut(duration: 0.18)) { controlStyleRaw = next.rawValue }
        var settings = WatchPageTurnSettings()
        settings.remoteControlStyle = next
        settings.syncToWatch()
        Analytics.shared.log(.remoteControlStyleChanged(style: next.rawValue, source: "phone_control"))
    }

    private func wakeFromSlumber(haptic: Bool) {
        lastInteractionAt = Date()
        if slumberStage != .active {
            slumberStage = .active
            if haptic { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5) }
        }
        syncIdleTimerForSlumberStage()
    }

    private func syncIdleTimerForSlumberStage() {
        UIApplication.shared.isIdleTimerDisabled = (slumberStage != .systemSleepAllowed)
    }

    private func toggleDimmed() {
        wakeFromSlumber(haptic: false)
        setDimmed(!isDimmed, haptic: true)
    }

    private func setDimmed(_ dimmed: Bool, haptic: Bool) {
        let changed = isDimmed != dimmed
        if dimmed {
            #if !targetEnvironment(macCatalyst)
            if dimmedScreen == nil, let screen = DuoLayoutPolicy.activeDisplayScreen() {
                previousBrightness = screen.brightness
                dimmedScreen = screen
                screen.brightness = 0
            }
            #endif
            isDimmed = true
            if haptic, changed {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
                PostHogAnalytics.shared.capture("phone_control_blind_mode_toggled", properties: ["enabled": true])
            }
        } else {
            isDimmed = false
            #if !targetEnvironment(macCatalyst)
            if let screen = dimmedScreen {
                if screen.brightness < 0.01 { screen.brightness = previousBrightness }
                dimmedScreen = nil
            }
            #endif
            if haptic, changed {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                PostHogAnalytics.shared.capture("phone_control_blind_mode_toggled", properties: ["enabled": false])
            }
        }
    }

    private func closeRemote() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
        setDimmed(false, haptic: false)
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        dismiss()
    }

    private func registerVolumeKeys() {
        syncVolumeBridge()
        VolumeKeyService.shared.register(volumeBridge)
        VolumeKeyService.shared.onTurn = { trigger($0 == .forward ? .next : .prev, inputMethod: .volumeKey) }
        VolumeKeyService.shared.refresh(for: volumeBridge)
    }

    private func syncVolumeBridge(restoreBrightnessIf shouldRestore: Bool = false) {
        let wasReady = volumeBridge.isRemoteReady
        let nowReady = isReady && inForeground && !showPaywall && canControlRemote
        volumeBridge.isRemoteReady = nowReady
        if nowReady && !wasReady { VolumeKeyService.shared.refresh(for: volumeBridge) }
        if shouldRestore, isDimmed { setDimmed(false, haptic: false) }
    }

    // MARK: - Setup Notices

    @ViewBuilder
    private func notice(_ layout: PaintedLayout) -> some View {
        PaintedWords(title: meL10n(noticeKey + "_title"), layout: layout) {
            if readerState == .checking {
                PaintedText(text: selectedTarget?.name ?? "iPad", font: layout.textFont)
            } else {
                PaintedText(noticeKey + "_line", font: layout.textFont)
            }
        }
        Group {
            if readerState == .proRequired {
                Button(meL10n("webdav_retry_button"), action: refreshSelectedDeviceAndStatus)
                    .buttonStyle(PaintedButtonStyle())
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .frame(minHeight: 56)
        .padding(.top, 26)
        Button { isChoosing = true } label: {
            Text(meL10n("remote_change")).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(AppColors.secondaryText)
        .padding(.top, 6)
    }

    private var noticeKey: String {
        switch readerState {
        case .checking: return "remote_connecting"
        case .waitingForBook: return "remote_book"
        case .proRequired: return "remote_restore"
        case .unselected, .disconnected, .ready: return "remote_lost"
        }
    }

    private func formattedProgress(_ progress: Double) -> String {
        progress.formatted(.percent.precision(.fractionLength(0)).locale(AppAppearancePreferences.locale))
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 44).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > 48, abs(dx) > abs(value.translation.height) else { return }
            trigger(dx < 0 ? .next : .prev, inputMethod: .swipe)
        }
    }

    // MARK: - Actions (Idempotent Coalescing + Whisper-Quiet Haptics)

    private func presentPaywall(source: String) {
        paywallSource = source
        showPaywall = true
    }

    private func trigger(_ command: PageCommand, inputMethod: PhoneControlInputMethod = .tap) {
        wakeFromSlumber(haptic: false)
        guard canControlRemote else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
            presentPaywall(source: "phone_control_pro_required")
            return
        }
        guard readerState == .ready, selectedTarget?.id == PagePilotNearbySelectionStore.selectedTarget()?.id else {
            refreshSelectedDeviceAndStatus()
            return
        }
        // Idempotent guard: if user reflexively re-taps during transient Wi-Fi lag on the same page, coalesce.
        guard idempotentTracker.shouldDispatch(command, positionKey: currentPositionKey, at: Date()) else {
            flashPressedDirection(command)
            return
        }
        playWhisperTurnHaptic(for: command)
        flashPressedDirection(command)
        if inFlightTurns >= 3 {
            if pendingTurnCommands.count < 2 { pendingTurnCommands.append(command) }
            return
        }
        dispatchTurn(command, inputMethod: inputMethod)
    }

    private func drainNextQueuedTurn() {
        while inFlightTurns < 3, !pendingTurnCommands.isEmpty {
            guard canControlRemote else { pendingTurnCommands.removeAll(); return }
            dispatchTurn(pendingTurnCommands.removeFirst(), inputMethod: .tap)
        }
    }

    private func dispatchTurn(_ command: PageCommand, inputMethod: PhoneControlInputMethod) {
        inFlightTurns += 1
        let epoch = sessionEpoch
        let targetID = selectedTarget?.id
        watchService.sendPhoneControlCommand(command) { snapshot in
            guard sessionEpoch == epoch else { return }
            inFlightTurns = max(0, inFlightTurns - 1)
            guard targetID == PagePilotNearbySelectionStore.selectedTarget()?.id else {
                refreshSelectedDeviceAndStatus()
                return
            }
            readerSnapshot = snapshot
            idempotentTracker.acknowledge(newPositionKey: currentPositionKey)
            if snapshot.ok {
                if snapshot.didTurnPage == false {
                    turnFeedback = meL10n("page_turn_outcome_not_turned")
                } else {
                    turnFeedback = nil
                    turns += 1
                }
                feedbackID = UUID()
            }
            PostHogAnalytics.shared.capture("phone_control_page_turn", properties: [
                "direction": command.rawValue,
                "input_method": inputMethod.rawValue,
                "ok": snapshot.ok,
                "did_turn_page": snapshot.didTurnPage == true,
            ])
            if !snapshot.ok || snapshot.didTurnPage == false || !snapshot.readerReady {
                pendingTurnCommands.removeAll()
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                if snapshot.errorCode == WatchPageTurnErrorCode.proRequired && !proPurchase.hasProAccess {
                    presentPaywall(source: "phone_control_pro_required")
                }
            } else {
                drainNextQueuedTurn()
            }
        }
    }

    /// Bedroom-quiet micro-haptics: tactile in your palm, silent on a mattress or nightstand.
    private func playWhisperTurnHaptic(for command: PageCommand) {
        if command == .next {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.45)
        } else {
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.impactOccurred(intensity: 0.38)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) { gen.impactOccurred(intensity: 0.32) }
        }
    }

    private func flashPressedDirection(_ command: PageCommand) {
        flashTask?.cancel()
        lastPressedDirection = command
        flashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            lastPressedDirection = nil
        }
    }

    private func invalidateRemoteRequests() {
        sessionEpoch = UUID()
        requestID = nil
        inFlightTurns = 0
        pendingTurnCommands.removeAll()
        idempotentTracker.clear()
        turnFeedback = nil
    }

    private func refreshSelectedDeviceAndStatus() {
        invalidateRemoteRequests()
        selectedTarget = PagePilotNearbySelectionStore.selectedTarget()
        readerSnapshot = watchService.isIPadLinkConnected ? watchService.latestIPadSnapshot : nil
        watchService.prepareIPadRelay()
        fetchRemoteStatus()
    }

    private func fetchRemoteStatus() {
        guard let targetID = selectedTarget?.id, requestID == nil else { return }
        let id = UUID()
        requestID = id
        watchService.fetchSelectedIPadStatus { snapshot in
            guard requestID == id else { return }
            requestID = nil
            guard targetID == PagePilotNearbySelectionStore.selectedTarget()?.id else {
                refreshSelectedDeviceAndStatus()
                return
            }
            readerSnapshot = snapshot
        }
    }
}

// MARK: - Direction 2 Trackpad Ring (Unified with Watch & Live Activity)

private enum PhoneTrackpadPalette {
    static let arcStart = Color(red: 0.30, green: 0.50, blue: 0.86)
    static let arcBright = Color(red: 0.53, green: 0.73, blue: 1.00)
    static let endpointCore = Color(red: 0.88, green: 0.94, blue: 1.00)
}

private struct PhoneTrackpadProgressRing: View {
    let progression: Double
    let size: CGFloat
    let lineWidth: CGFloat
    let dimmed: Bool
    let pulsing: Bool

    private var value: Double { min(max(progression, 0.0), 1.0) }
    private var visibleArc: Double { max(value, 0.02) }
    private var radius: CGFloat { (size - lineWidth) / 2 }
    private var endAngleRadians: Double { (-90.0 + visibleArc * 360.0) * .pi / 180.0 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(dimmed ? 0.11 : 0.16), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: visibleArc)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            PhoneTrackpadPalette.arcStart.opacity(dimmed ? 0.45 : 0.90),
                            PhoneTrackpadPalette.arcBright.opacity(dimmed ? 0.58 : (pulsing ? 1.0 : 0.96)),
                        ]),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(max(visibleArc * 360, 12))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            Circle()
                .fill(PhoneTrackpadPalette.endpointCore.opacity(dimmed ? 0.65 : 1.0))
                .frame(width: lineWidth * 1.18, height: lineWidth * 1.18)
                .shadow(
                    color: PhoneTrackpadPalette.arcBright.opacity(dimmed ? 0.45 : (pulsing ? 1.0 : 0.80)),
                    radius: pulsing ? lineWidth * 1.4 : lineWidth * 0.9
                )
                .offset(
                    x: CGFloat(cos(endAngleRadians)) * radius,
                    y: CGFloat(sin(endAngleRadians)) * radius
                )

            Text(String(format: "%.0f%%", value * 100))
                .font(.system(size: size * 0.24, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(dimmed ? 0.58 : 0.95))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: size, height: size)
    }
}

enum PhoneControlInputMethod: String {
    case tap, swipe
    case blindTap = "blind_tap"
    case blindDoubleTap = "blind_double_tap"
    case volumeKey = "volume_key"
}

final class PhoneControlVolumeBridge: VolumeKeyBehaviorProvider {
    var isRemoteReady = false
    var volumeKeyBehavior: VolumeKeyBehavior { isRemoteReady ? .turnPage : .controlVolume }
}

@MainActor
final class PhoneControlBlindTapClassifier {
    nonisolated static let defaultDoubleTapWindow = WatchBlindTapClassifier.defaultDoubleTapWindow
    typealias TimerScheduler = WatchBlindTapClassifier.TimerScheduler

    private let core: WatchBlindTapClassifier
    var hasPendingSingleTap: Bool { core.hasPendingSingleTap }

    init(
        doubleTapWindow: TimeInterval = defaultDoubleTapWindow,
        scheduler: @escaping TimerScheduler = WatchBlindTapClassifier.defaultScheduler,
        onAction: @escaping @MainActor (PageCommand, PhoneControlInputMethod) -> Void
    ) {
        core = WatchBlindTapClassifier(doubleTapWindow: doubleTapWindow, scheduler: scheduler) { command in
            onAction(command, command == .next ? .blindTap : .blindDoubleTap)
        }
    }

    func registerTap() { core.registerTap() }
    func cancelPendingTap() { core.cancelPendingTap() }
}

// MARK: - Direct UIKit Zero-Delay Blind Touch Surface

private struct PhoneControlBlindTouchSurface: UIViewRepresentable {
    let isBookmarkArmored: Bool
    let onArmedPreviousChanged: @MainActor (Bool) -> Void
    let onCommand: @MainActor (PageCommand, PhoneControlInputMethod) -> Void
    let onUnlockFromSlumber: @MainActor () -> Void

    func makeUIView(context: Context) -> BlindTouchUIView {
        let view = BlindTouchUIView()
        view.isBookmarkArmored = isBookmarkArmored
        view.onArmedPreviousChanged = onArmedPreviousChanged
        view.onCommand = onCommand
        view.onUnlockFromSlumber = onUnlockFromSlumber
        return view
    }

    func updateUIView(_ uiView: BlindTouchUIView, context: Context) {
        uiView.isBookmarkArmored = isBookmarkArmored
        uiView.onArmedPreviousChanged = onArmedPreviousChanged
        uiView.onCommand = onCommand
        uiView.onUnlockFromSlumber = onUnlockFromSlumber
    }
}

private final class BlindTouchUIView: UIView {
    var isBookmarkArmored = false
    var onArmedPreviousChanged: (@MainActor (Bool) -> Void)?
    var onCommand: (@MainActor (PageCommand, PhoneControlInputMethod) -> Void)?
    var onUnlockFromSlumber: (@MainActor () -> Void)?

    private var stateMachine = BlindSurfaceGestureStateMachine(config: .iPhone)
    private var activeTouch: UITouch?
    private var peakTouchCount = 0
    private var twoFingerBeganAt: Date?
    private var twoFingerStartCenter: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let allTouches = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? touches
        let count = allTouches.count
        peakTouchCount = max(peakTouchCount, count)
        let now = Date()

        if count == 1, let touch = allTouches.first {
            activeTouch = touch
            twoFingerBeganAt = nil
            twoFingerStartCenter = nil
            let p = touch.location(in: self)
            stateMachine.begin(x: Double(p.x), y: Double(p.y), at: now, majorRadius: Double(touch.majorRadius))
            return
        }

        // Entering multi-touch cancels single-finger tracking; 2-finger crisp tap supports flat-on-bed Previous.
        if stateMachine.isPreviousArmed { onArmedPreviousChanged?(false) }
        stateMachine.cancel()
        activeTouch = nil

        if count == 2, peakTouchCount == 2 {
            let pts = allTouches.map { $0.location(in: self) }
            let hasPalm = allTouches.contains { Double($0.majorRadius) > BlindSurfaceGestureStateMachine.Configuration.iPhone.maxPalmMajorRadius }
            if !hasPalm {
                twoFingerBeganAt = now
                twoFingerStartCenter = CGPoint(x: (pts[0].x + pts[1].x) / 2, y: (pts[0].y + pts[1].y) / 2)
            } else {
                twoFingerBeganAt = nil
            }
        } else {
            twoFingerBeganAt = nil
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard peakTouchCount == 1, let touch = activeTouch, touches.contains(touch) else { return }
        let p = touch.location(in: self)
        let feedback = stateMachine.move(x: Double(p.x), y: Double(p.y), at: Date(), majorRadius: Double(touch.majorRadius))
        switch feedback {
        case .armedPrevious: onArmedPreviousChanged?(true)
        case .disarmedPrevious: onArmedPreviousChanged?(false)
        case .none: break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let remaining = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0
        let now = Date()

        if peakTouchCount == 1, let touch = activeTouch, touches.contains(touch) {
            let p = touch.location(in: self)
            let wasArmed = stateMachine.isPreviousArmed
            let outcome = stateMachine.end(x: Double(p.x), y: Double(p.y), at: now)
            if wasArmed { onArmedPreviousChanged?(false) }
            activeTouch = nil
            peakTouchCount = 0

            if isBookmarkArmored {
                // In slumber armor, only an intentional swipe wakes the remote (protects bookmark from rollovers).
                if outcome == .previous { onUnlockFromSlumber?() }
                return
            }

            switch outcome {
            case .next:
                let method: PhoneControlInputMethod = wasArmed ? .swipe : .blindTap
                onCommand?(.next, method)
            case .previous:
                onCommand?(.prev, .swipe)
            case .none:
                break
            }
            return
        }

        if remaining == 0 {
            if !isBookmarkArmored,
               peakTouchCount == 2,
               let started = twoFingerBeganAt,
               let startCenter = twoFingerStartCenter,
               now.timeIntervalSince(started) <= 0.28
            {
                let endPts = touches.map { $0.location(in: self) }
                if let sample = endPts.first, hypot(sample.x - startCenter.x, sample.y - startCenter.y) <= 44 {
                    onCommand?(.prev, .blindDoubleTap)
                }
            }
            resetAll()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if stateMachine.isPreviousArmed { onArmedPreviousChanged?(false) }
        resetAll()
    }

    private func resetAll() {
        stateMachine.reset()
        activeTouch = nil
        peakTouchCount = 0
        twoFingerBeganAt = nil
        twoFingerStartCenter = nil
    }
}
