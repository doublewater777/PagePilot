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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(RemoteTurnControlStyle.userDefaultsKey)
    private var controlStyleRaw: String = RemoteTurnControlStyle.blindTap.rawValue
    let layout: PaintedLayout
    var control: TourControl = .phone
    var turns = 0
    @ViewBuilder let paper: Paper

    private var remoteStyle: RemoteTurnControlStyle {
        RemoteTurnControlStyle(rawValue: controlStyleRaw) ?? .blindTap
    }

    var body: some View {
        let stack = layout.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let isWatchPad = control == .watch
        let paintingName = control.painting(for: isWatchPad ? .iPad : .iPhone, style: remoteStyle)
        stack {
            ZStack {
                if isWatchPad {
                    PaintedScene(
                        name: paintingName,
                        scale: 1.16,
                        point: UnitPoint(x: 0.5, y: layout.isWide ? 0.5 : 0.52),
                        spot: UnitPoint(x: 0.5, y: layout.isWide ? 0.5 : 0.55)
                    ) { _ in }
                        .id(paintingName)
                        .transition(.opacity)
                        .blendMode(.plusLighter)
                } else {
                    PaintedScene(name: paintingName, scale: 2.09, point: UnitPoint(x: 0.586, y: 0), spot: UnitPoint(x: 0.5, y: 0)) { side in
                        PaintedScreen()
                            .fill(.white)
                            .blur(radius: side * 0.004)
                            .frame(width: side, height: side)
                            .blendMode(.plusLighter)
                            .phaseAnimator([0, 0.24], trigger: turns) { screen, light in
                                screen.opacity(light)
                            } animation: { .easeOut(duration: $0 == 0 ? 0.6 : 0.1) }
                    }
                    .id(paintingName)
                    .transition(.opacity)
                    .blendMode(.plusLighter)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: paintingName)
            .compositingGroup()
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
    var control: TourControl = .phone
    var turns = 0
    @ViewBuilder let paper: (PaintedLayout) -> Paper

    var body: some View {
        PaintedReader { layout in
            RemoteStage(layout: layout, control: control, turns: turns) { paper(layout) }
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

// MARK: - Zero-Delay Darkroom OLED Phone Control (Codex × Carbon Synthesis)

/// Full-screen pure-black OLED remote for a nearby iPad or Mac.
/// - Pure `#000000` OLED darkroom canvas (98.5%+ pixels off; warm-gray `#B8AEA0` & muted amber `#BB956B`)
/// - 3-stage 5s visual convergence: subtle amber hairline frame -> whisper-minimal centered `›`
/// - Zero-delay tap anywhere -> Next Page (0ms disambiguation on touch-up) + TouchDown TCP pre-warm
/// - Swipe down (`↓`), swipe right (`→`), or 2-finger tap -> Previous Page (cocking detent + pull-back cancel)
/// - Resting thumb (>320ms) & palm touches -> silently disarmed
/// - 100% silent on routine turns (no nightstand vibration); peripheral notices live on the reading screen
/// - Slumber Guard: protects bookmarks after 5 min idle (notifying iPad) and restores auto-lock after 12 min
struct PhoneControlView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared
    @ObservedObject private var externalBLE = ExternalReaderBLEHIDService.shared

    let initialExternalPreset: ExternalReaderDevicePreset?

    @State private var inForeground = true
    @State private var selectedTarget: PagePilotNearbyTarget?
    @State private var externalPreset: ExternalReaderDevicePreset?
    @State private var forceExternalPad = false
    @State private var readerSnapshot: PhoneControlSnapshot?

    init(initialExternalPreset: ExternalReaderDevicePreset? = nil) {
        self.initialExternalPreset = initialExternalPreset
        _externalPreset = State(initialValue: initialExternalPreset)
    }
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
    @State private var isVisualSettled = false
    @State private var isInitialConnectGrace = false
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
    private var displayedReaderState: RemoteReaderState {
        (readerState == .disconnected && isInitialConnectGrace) ? .checking : readerState
    }
    private var targetDeviceKindLabel: String {
        selectedTarget?.isMac == true ? "Mac" : "iPad"
    }
    private var isExternalMode: Bool { externalPreset != nil }
    private var activeSnapshot: PhoneControlSnapshot? {
        if let preset = externalPreset {
            return PhoneControlSnapshot(payload: [
                "ok": true,
                "readerReady": true,
                "bookTitle": preset.displayName,
                "bookProgress": 0.0,
            ])
        }
        return readerSnapshot
    }
    private var isSending: Bool { inFlightTurns > 0 }
    private var isExternalConnected: Bool {
        if case .connected = externalBLE.state { return true }
        return false
    }
    private var isReady: Bool {
        guard !isChoosing else { return false }
        if isExternalMode {
            return isExternalConnected || forceExternalPad
        }
        return readerState == .ready
    }
    private var controlStyle: RemoteTurnControlStyle { RemoteTurnControlStyle(rawValue: controlStyleRaw) ?? .blindTap }
    private var effectiveScheme: ColorScheme { isReady || isDimmed ? .dark : colorScheme }
    private var canControlRemote: Bool { isExternalMode || proPurchase.hasProAccess }
    private var keepsAsking: Bool {
        !isExternalMode && (readerState == .waitingForBook || readerState == .disconnected) && inForeground && !isChoosing && !showPaywall
    }
    private var currentPositionKey: String {
        guard let snap = readerSnapshot else { return "none" }
        return RemotePositionKey.make(title: snap.bookTitle, progress: snap.bookProgress) ?? "none"
    }
    private var visualConvergenceKey: String {
        "\(isReady)-\(controlStyleRaw)-\(slumberStage)"
    }

    var body: some View {
        Group {
            if isReady, let snap = activeSnapshot {
                activeDarkroomRemote(snap)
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
        // Codex 3-stage 5s visual convergence: hairline frame & hints dissolve into whisper-minimal `›`.
        .task(id: visualConvergenceKey) {
            isVisualSettled = false
            guard isReady, controlStyle == .blindTap, slumberStage == .active else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 1.0)) {
                isVisualSettled = true
            }
        }
        .task(id: sessionEpoch) {
            guard selectedTarget != nil else { isInitialConnectGrace = false; return }
            isInitialConnectGrace = true
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard !Task.isCancelled else { return }
            isInitialConnectGrace = false
        }
        .task(id: keepsAsking) {
            while keepsAsking {
                do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                guard !Task.isCancelled, keepsAsking else { return }
                fetchRemoteStatus()
            }
        }
        // Adaptive Slumber Guard monitor (protects bookmarks at 5 min + notifies iPad, restores auto-lock at 12 min)
        .task(id: isReady && inForeground) {
            guard isReady && inForeground else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard !Task.isCancelled, isReady, inForeground else { return }
                let resolved = SlumberGuardStage.resolve(idleSeconds: Date().timeIntervalSince(lastInteractionAt))
                if resolved != slumberStage {
                    let enteredArmor = (slumberStage == .active && resolved != .active)
                    slumberStage = resolved
                    syncIdleTimerForSlumberStage()
                    if enteredArmor && !isExternalMode {
                        watchService.sendRemoteNoticeToSelectedIPad("slumber_armed")
                    }
                }
            }
        }
        .onChange(of: watchService.latestIPadSnapshot) { _, pushed in
            guard inForeground, !isChoosing, let pushed, selectedTarget != nil else { return }
            readerSnapshot = pushed
            idempotentTracker.acknowledge(newPositionKey: currentPositionKey)
        }
        .onChange(of: isReady) { wasReady, ready in
            if ready {
                wakeFromSlumber(haptic: false)
                if !wasReady, !isExternalMode {
                    watchService.sendRemoteNoticeToSelectedIPad("remote_ready")
                }
            }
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
            if let preset = externalPreset {
                externalBLE.selectedPreset = preset
                externalBLE.startAdvertising()
            } else {
                refreshSelectedDeviceAndStatus()
            }
            registerVolumeKeys()
            PostHogAnalytics.shared.screen("phone_control")
            PostHogAnalytics.shared.capture("phone_control_opened", properties: [
                "destination": isExternalMode ? "externalReader" : "nearbyDevice",
                "has_pro": proPurchase.hasProAccess,
                "has_target": selectedTarget != nil || isExternalMode,
            ])
        }
        .onChange(of: externalPreset) { _, newPreset in
            if let preset = newPreset {
                externalBLE.selectedPreset = preset
                externalBLE.startAdvertising()
            } else {
                forceExternalPad = false
                externalBLE.stopAdvertising()
            }
            syncVolumeBridge()
        }
        .onDisappear {
            flashTask?.cancel()
            flashTask = nil
            externalBLE.stopAdvertising()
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
            if !isExternalMode && !isChoosing && !showPaywall && !isSending { refreshSelectedDeviceAndStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            inForeground = false
            syncVolumeBridge(restoreBrightnessIf: true)
            invalidateRemoteRequests()
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, connected in
            guard !isExternalMode else { return }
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
                if isChoosing || (!isExternalMode && readerState == .unselected) {
                    VStack(spacing: 18) {
                        NearbyIPadList(layout: layout) {
                            externalPreset = nil
                            forceExternalPad = false
                            isChoosing = false
                            refreshSelectedDeviceAndStatus()
                        }
                        externalReaderChooserSection
                    }
                } else if isExternalMode {
                    externalPairingStage(layout)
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

    // MARK: - Active Pure-Black Darkroom OLED Remote

    private func activeDarkroomRemote(_ book: PhoneControlSnapshot) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                activeTopBar
                    .padding(.top, 4)

                if isExternalMode {
                    darkroomExternalStatusBar
                }

                if controlStyle == .blindTap {
                    darkroomBlindCanvas
                } else {
                    classicAsymmetricPaddles(book)
                }

                if !isExternalMode && !proPurchase.hasProAccess {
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

    /// Always-visible, low-glare darkroom top bar: [结束] · [iPad ⌄] · [模式] [亮度].
    /// Never hidden and never traps the user; softly relaxes opacity after 5s of calm reading.
    private var activeTopBar: some View {
        let settledBlind = isVisualSettled && controlStyle == .blindTap && slumberStage == .active
        let barOpacity: Double = settledBlind ? (isDimmed ? 0.44 : 0.56) : (isDimmed ? 0.68 : 0.88)

        return HStack(spacing: 6) {
            Button(action: closeRemote) {
                Text(meL10n("remote_end_button"))
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(DarkroomRemotePalette.warmInk)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityLabel(meL10n("remote_end_button"))
            .accessibilityIdentifier("phoneControl.close")

            Spacer(minLength: 4)

            Button { isChoosing = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExternalMode ? "wave.3.right" : (selectedTarget?.systemImage ?? "ipad"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DarkroomRemotePalette.amber.opacity(0.82))
                    Text(externalPreset?.displayName ?? selectedTarget?.name ?? "iPad")
                        .font(.system(size: 14.5, weight: .medium, design: .rounded))
                        .foregroundStyle(DarkroomRemotePalette.warmInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(DarkroomRemotePalette.mutedInk)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(meL10n("remote_change")))

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                Button(action: toggleControlStyle) {
                    Image(systemName: controlStyle == .blindTap ? "rectangle.split.1x2" : "hand.tap")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(DarkroomRemotePalette.warmInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(controlStyle == .blindTap ? "remote_style_classic_title" : "remote_style_blind_tap_title"))
                .accessibilityIdentifier("phoneControl.styleToggle")

                Button(action: toggleDimmed) {
                    Image(systemName: isDimmed ? "sun.max" : "moon")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isDimmed ? DarkroomRemotePalette.amber : DarkroomRemotePalette.warmInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(meL10n(isDimmed ? "remote_restore_screen" : "remote_dim_screen")))
                .accessibilityIdentifier("phoneControl.dimToggle")
            }
            .layoutPriority(1)
        }
        .opacity(barOpacity)
        .animation(.easeOut(duration: 0.6), value: settledBlind)
    }

    /// Pure-black OLED blind touch canvas (Codex D -> B -> A convergence).
    /// First 5s: subtle warm-amber hairline frame + quiet instructions.
    /// After 5s: dissolves cleanly to a whisper-quiet centered `›` with 98.5%+ pixels physically off.
    private var darkroomBlindCanvas: some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        let isNextPulse = lastPressedDirection == .next
        let isPrevPulse = lastPressedDirection == .prev || isSwipeBackArmed
        let isArmored = slumberStage != .active
        let showOnboardingChrome = !isVisualSettled && !isArmored

        return ZStack {
            // Subtle warm-amber hairline boundary (Study D -> dissolves cleanly after 5s)
            shape
                .strokeBorder(
                    DarkroomRemotePalette.amber.opacity(showOnboardingChrome ? (isDimmed ? 0.20 : 0.30) : 0),
                    lineWidth: 1
                )
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                Spacer(minLength: 24)

                // Single quiet directional anchor — never flashes the background
                Group {
                    if isPrevPulse {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(DarkroomRemotePalette.amber.opacity(isDimmed ? 0.65 : 0.90))
                            .offset(x: -3)
                    } else if showOnboardingChrome {
                        HStack(spacing: 8) {
                            Text(meL10n("nearby_ipad_next"))
                                .font(.system(size: 22, weight: .medium, design: .rounded))
                                .foregroundStyle(DarkroomRemotePalette.warmInk.opacity(isDimmed ? 0.68 : 0.92))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(DarkroomRemotePalette.amber.opacity(isNextPulse ? 0.96 : (isDimmed ? 0.60 : 0.85)))
                                .offset(x: isNextPulse ? 3 : 0)
                        }
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 28, weight: .regular))
                            .foregroundStyle(
                                isNextPulse
                                    ? DarkroomRemotePalette.amber.opacity(isDimmed ? 0.64 : 0.84)
                                    : DarkroomRemotePalette.warmInk.opacity(isArmored ? 0.14 : (isDimmed ? 0.20 : 0.28))
                            )
                            .scaleEffect(isNextPulse ? 1.08 : 1.0)
                            .offset(x: isNextPulse ? 3 : 0)
                    }
                }
                .animation(.easeOut(duration: 0.16), value: lastPressedDirection)
                .animation(.easeOut(duration: 0.12), value: isSwipeBackArmed)

                if let turnFeedback {
                    Text(turnFeedback)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(DarkroomRemotePalette.alertAmber.opacity(isDimmed ? 0.68 : 0.90))
                        .padding(.top, 14)
                        .transition(.opacity)
                }

                VStack(spacing: 6) {
                    Text("remote_blind_mode_hint")
                        .font(.system(size: 14, weight: .regular, design: .rounded))
                        .foregroundStyle(DarkroomRemotePalette.mutedInk.opacity(isDimmed ? 0.56 : 0.82))

                    if volumeKeyEnabled {
                        HStack(spacing: 5) {
                            Image(systemName: "speaker.wave.2")
                                .font(.system(size: 11, weight: .regular))
                            Text("tour_control_label_volume")
                                .font(.system(size: 12, weight: .regular, design: .rounded))
                        }
                        .foregroundStyle(DarkroomRemotePalette.mutedInk.opacity(0.62))
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.top, 28)
                .padding(.horizontal, 28)
                .opacity(showOnboardingChrome ? 1 : 0)

                Spacer(minLength: 24)
            }
            .allowsHitTesting(false)

            // Zero-delay touch surface with TouchDown pre-warm, resting-thumb disarm & swipe-back detent
            PhoneControlBlindTouchSurface(
                isBookmarkArmored: isArmored,
                onTouchDown: {
                    if !isExternalMode {
                        watchService.prewarmIPadLink()
                    }
                },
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
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DarkroomRemotePalette.amber)
                            Text("remote_slumber_armor_hint")
                                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                                .foregroundStyle(DarkroomRemotePalette.warmInk.opacity(0.88))
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(DarkroomRemotePalette.charcoalSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(DarkroomRemotePalette.amber.opacity(0.28), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 26)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("remote_blind_pad_primary"))
        .accessibilityHint(Text("remote_blind_pad_secondary"))
        .accessibilityAction(named: Text("nearby_ipad_next")) { trigger(.next, inputMethod: .blindTap) }
        .accessibilityAction(named: Text("nearby_ipad_prev")) { trigger(.prev, inputMethod: .swipe) }
    }

    /// Classic Buttons layout: darkroom OLED asymmetric 27% / 73% warm-charcoal & muted-amber paddles.
    private func classicAsymmetricPaddles(_ book: PhoneControlSnapshot) -> some View {
        let clampedProgress = min(max(book.bookProgress, 0.0), 1.0)

        return VStack(spacing: 14) {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(book.bookTitle.isEmpty ? meL10n("phone_control_ready_title") : book.bookTitle)
                        .font(.system(.subheadline, design: .serif, weight: .medium))
                        .foregroundStyle(DarkroomRemotePalette.warmInk.opacity(isDimmed ? 0.60 : 0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(isExternalMode
                         ? (turns > 0 ? meL10n("external_reader_turn_count_format", turns) : externalBLE.statusBadgeText)
                         : (turnFeedback ?? formattedProgress(clampedProgress)))
                        .font(.system(.footnote, design: .rounded).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(turnFeedback != nil ? DarkroomRemotePalette.alertAmber : DarkroomRemotePalette.mutedInk)
                }

                if !isExternalMode {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.08))
                            Capsule()
                                .fill(DarkroomRemotePalette.amber.opacity(isDimmed ? 0.45 : 0.72))
                                .frame(width: max(4, bar.size.width * clampedProgress))
                        }
                    }
                    .frame(height: 2.5)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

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

        let fill: Color = next
            ? (isDimmed ? Color(red: 0.08, green: 0.065, blue: 0.05) : DarkroomRemotePalette.espressoSurface)
            : (isDimmed ? Color(white: 0.05) : DarkroomRemotePalette.charcoalSurface)

        let fg: Color = next
            ? DarkroomRemotePalette.warmInk.opacity(isDimmed ? 0.66 : 0.92)
            : DarkroomRemotePalette.mutedInk.opacity(isDimmed ? 0.58 : 0.88)

        let border: Color = next
            ? DarkroomRemotePalette.amber.opacity(highlighted ? 0.58 : (isDimmed ? 0.22 : 0.34))
            : Color.white.opacity(highlighted ? 0.20 : (isDimmed ? 0.08 : 0.12))

        return Button { trigger(command, inputMethod: .tap) } label: {
            HStack(spacing: 10) {
                if !next {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(DarkroomRemotePalette.mutedInk)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.75)
                if next {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(DarkroomRemotePalette.amber.opacity(0.88))
                }
            }
            .font(.system(next ? .title2 : .title3, design: .rounded, weight: .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: 0.9))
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
        let state = displayedReaderState
        let deviceKind = targetDeviceKindLabel
        PaintedWords(title: noticeTitle(for: state, deviceKind: deviceKind), layout: layout) {
            if state == .checking {
                PaintedText(text: selectedTarget?.name ?? deviceKind, font: layout.textFont)
            } else if state == .proRequired {
                PaintedText(text: meL10n("remote_restore_line_format", deviceKind), font: layout.textFont)
            } else {
                PaintedText(noticeLineKey(for: state), font: layout.textFont)
            }
        }
        Group {
            if state == .proRequired {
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

    private func noticeTitle(for state: RemoteReaderState, deviceKind: String) -> String {
        switch state {
        case .checking: return meL10n("remote_connecting_format", deviceKind)
        case .waitingForBook: return meL10n("remote_book_format", deviceKind)
        case .proRequired: return meL10n("remote_restore_format", deviceKind)
        case .unselected, .disconnected, .ready: return meL10n("remote_lost_format", deviceKind)
        }
    }

    private func noticeLineKey(for state: RemoteReaderState) -> String {
        switch state {
        case .waitingForBook: return "remote_book_line"
        case .checking, .proRequired, .unselected, .disconnected, .ready: return "remote_lost_line"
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

    // MARK: - Actions (Idempotent Coalescing + Silent-by-Default Darkroom)

    private func presentPaywall(source: String) {
        paywallSource = source
        showPaywall = true
    }

    private var externalReaderChooserSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(meL10n("external_reader_title"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.secondaryText)
                Text(meL10n("external_reader_free_badge"))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppColors.accentBlue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppColors.accentBlue.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(ExternalReaderDevicePreset.allCases) { preset in
                    let active = externalPreset == preset
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        externalPreset = preset
                        isChoosing = false
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "wave.3.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(active ? .white : AppColors.accentBlue)
                            Text(preset.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(active ? .white : AppColors.primaryText)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(active ? AppColors.accentBlue : AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(active ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 4)
    }

    private func externalPairingStage(_ layout: PaintedLayout) -> some View {
        let needsBluetoothSettings: Bool = {
            switch externalBLE.state {
            case .unauthorized, .poweredOff: return true
            default: return false
            }
        }()
        return VStack(spacing: 16) {
            PaintedWords(title: meL10n("external_reader_pair_title"), layout: layout) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(needsBluetoothSettings ? Color.orange : AppColors.accentBlue)
                        .frame(width: 8, height: 8)
                    Text(externalBLE.statusBadgeText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppColors.secondaryText)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                externalPairingStepRow(number: "1", text: meL10n("external_reader_pair_step_1"))
                Divider().padding(.leading, 34)
                externalPairingStepRow(number: "2", text: meL10n("external_reader_pair_step_2"))
            }
            .padding(16)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
            )

            // Compact preset + key signal controls
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ExternalReaderDevicePreset.allCases) { preset in
                            let active = externalPreset == preset
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                externalPreset = preset
                            } label: {
                                Text(preset.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(active ? .white : AppColors.primaryText)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(active ? AppColors.accentBlue : AppColors.cardBackground, in: Capsule())
                                    .overlay(Capsule().stroke(active ? Color.clear : Color.primary.opacity(0.09), lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack {
                    Text(meL10n("external_reader_key_signal_label"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppColors.secondaryText)
                    Spacer()
                    Picker("", selection: $externalBLE.selectedKeyProfile) {
                        ForEach(ExternalReaderKeyProfile.allCases) { profile in
                            Text(profile.displayName).tag(profile)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 230)
                }
                .padding(.top, 2)
            }

            if needsBluetoothSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Button {
                    UIApplication.shared.open(url)
                } label: {
                    Text(meL10n("settings_title"))
                }
                .buttonStyle(PaintedButtonStyle())
            } else {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    forceExternalPad = true
                } label: {
                    Text(meL10n("external_reader_open_pad_anyway"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Text(meL10n("external_reader_compat_note"))
                .font(.caption)
                .foregroundStyle(AppColors.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)

            Button { isChoosing = true } label: {
                Text(meL10n("remote_change"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AppColors.secondaryText)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: 460)
    }

    private func externalPairingStepRow(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(AppColors.accentBlue, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(AppColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var darkroomExternalStatusBar: some View {
        let dotColor: Color = {
            switch externalBLE.state {
            case .connected: return .green
            case .advertising, .starting: return DarkroomRemotePalette.amber
            default: return .orange
            }
        }()
        let needsBluetoothSettings: Bool = {
            switch externalBLE.state {
            case .unauthorized, .poweredOff: return true
            default: return false
            }
        }()
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(externalBLE.statusBadgeText)
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(DarkroomRemotePalette.mutedInk)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if needsBluetoothSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button {
                        UIApplication.shared.open(url)
                    } label: {
                        Text(meL10n("settings_title"))
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(DarkroomRemotePalette.amber, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    ForEach(ExternalReaderKeyProfile.allCases) { profile in
                        Button {
                            externalBLE.selectedKeyProfile = profile
                        } label: {
                            HStack {
                                Text(profile.displayName)
                                if externalBLE.selectedKeyProfile == profile {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(externalBLE.selectedKeyProfile.displayName)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(DarkroomRemotePalette.amber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.05), in: Capsule())

            if isExternalConnected, externalBLE.isActiveForWatchRelay, watchService.watchAvailability.hasKnownInstallation {
                Text(meL10n("external_reader_watch_keep_open"))
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(DarkroomRemotePalette.amber.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            } else if !isExternalConnected {
                Text(meL10n("external_reader_pairing_footer"))
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(DarkroomRemotePalette.mutedInk.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
        }
    }

    private func trigger(_ command: PageCommand, inputMethod: PhoneControlInputMethod = .tap) {
        wakeFromSlumber(haptic: false)
        if isExternalMode {
            flashPressedDirection(command)
            externalBLE.sendPageTurn(command == .next ? .next : .previous)
            turns += 1
            feedbackID = UUID()
            return
        }
        guard canControlRemote else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
            presentPaywall(source: "phone_control_pro_required")
            return
        }
        guard readerState == .ready, selectedTarget?.id == PagePilotNearbySelectionStore.selectedTarget()?.id else {
            refreshSelectedDeviceAndStatus()
            return
        }
        let originKey = currentPositionKey
        // Idempotent guard: if user reflexively re-taps during transient Wi-Fi lag on the same page, coalesce.
        guard idempotentTracker.shouldDispatch(command, positionKey: originKey, at: Date()) else {
            flashPressedDirection(command)
            return
        }
        flashPressedDirection(command)
        if inFlightTurns >= 3 {
            if pendingTurnCommands.count < 2 { pendingTurnCommands.append(command) }
            return
        }
        dispatchTurn(command, originPositionKey: originKey == "none" ? nil : originKey, inputMethod: inputMethod)
    }

    private func drainNextQueuedTurn() {
        while inFlightTurns < 3, !pendingTurnCommands.isEmpty {
            guard canControlRemote else { pendingTurnCommands.removeAll(); return }
            let originKey = currentPositionKey
            dispatchTurn(pendingTurnCommands.removeFirst(), originPositionKey: originKey == "none" ? nil : originKey, inputMethod: .tap)
        }
    }

    private func dispatchTurn(_ command: PageCommand, originPositionKey: String?, inputMethod: PhoneControlInputMethod) {
        inFlightTurns += 1
        let epoch = sessionEpoch
        let targetID = selectedTarget?.id
        watchService.sendPhoneControlCommand(command, originPositionKey: originPositionKey) { snapshot in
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

    private func flashPressedDirection(_ command: PageCommand) {
        flashTask?.cancel()
        lastPressedDirection = command
        flashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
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

// MARK: - Darkroom OLED Palette (Pure #000000 + Warm Gray + Muted Amber)

private enum DarkroomRemotePalette {
    static let warmInk = Color(red: 0.722, green: 0.682, blue: 0.627)          // #B8AEA0
    static let mutedInk = Color(red: 0.580, green: 0.545, blue: 0.502)         // #948B80
    static let amber = Color(red: 0.733, green: 0.584, blue: 0.420)            // #BB956B
    static let alertAmber = Color(red: 0.851, green: 0.549, blue: 0.322)       // #D98C52
    static let charcoalSurface = Color(red: 0.078, green: 0.071, blue: 0.063)  // #141210
    static let espressoSurface = Color(red: 0.122, green: 0.094, blue: 0.071)  // #1F1812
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
    let onTouchDown: @MainActor () -> Void
    let onArmedPreviousChanged: @MainActor (Bool) -> Void
    let onCommand: @MainActor (PageCommand, PhoneControlInputMethod) -> Void
    let onUnlockFromSlumber: @MainActor () -> Void

    func makeUIView(context: Context) -> BlindTouchUIView {
        let view = BlindTouchUIView()
        view.isBookmarkArmored = isBookmarkArmored
        view.onTouchDown = onTouchDown
        view.onArmedPreviousChanged = onArmedPreviousChanged
        view.onCommand = onCommand
        view.onUnlockFromSlumber = onUnlockFromSlumber
        return view
    }

    func updateUIView(_ uiView: BlindTouchUIView, context: Context) {
        uiView.isBookmarkArmored = isBookmarkArmored
        uiView.onTouchDown = onTouchDown
        uiView.onArmedPreviousChanged = onArmedPreviousChanged
        uiView.onCommand = onCommand
        uiView.onUnlockFromSlumber = onUnlockFromSlumber
    }
}

private final class BlindTouchUIView: UIView {
    var isBookmarkArmored = false
    var onTouchDown: (@MainActor () -> Void)?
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
            let radius = Double(touch.majorRadius)
            stateMachine.begin(x: Double(p.x), y: Double(p.y), at: now, majorRadius: radius)
            // TouchDown protocol pre-warm: wake Wi-Fi/TCP link during the ~80ms finger press before touch-up.
            if !isBookmarkArmored, radius <= BlindSurfaceGestureStateMachine.Configuration.iPhone.maxPalmMajorRadius {
                onTouchDown?()
            }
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
