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

/// Full-screen remote for a nearby iPad. Starts with the device list when none is connected.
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
    @State private var lastPressedDirection: PageCommand?
    @AppStorage(RemoteTurnControlStyle.userDefaultsKey)
    private var controlStyleRaw: String = RemoteTurnControlStyle.blindTap.rawValue
    @State private var isChoosing = false
    @State private var showPaywall = false
    @State private var paywallSource = "phone_control_mode"
    @State private var isBlindMode = false
    @State private var blindHintDimmed = false
    @State private var blindHintTask: Task<Void, Never>?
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
    private var scheme: ColorScheme { isBlindMode ? .dark : colorScheme }
    private var canControlRemote: Bool { proPurchase.hasProAccess }
    private var keepsAsking: Bool {
        (readerState == .waitingForBook || readerState == .disconnected) && inForeground && !isChoosing && !showPaywall
    }

    var body: some View {
        ZStack {
            PaintedReader { layout in
                RemoteStage(layout: layout.wholeWidth, turns: turns) {
                    if isChoosing || readerState == .unselected {
                        NearbyIPadList(layout: layout) {
                            isChoosing = false
                            refreshSelectedDeviceAndStatus()
                        }
                    } else if readerState == .ready, let readerSnapshot {
                        remote(readerSnapshot, layout)
                    } else {
                        RemoteNotice { notice(layout) }
                    }
                }
                .contentShape(Rectangle())
                .gesture(swipe, including: isReady && !isBlindMode && controlStyle != .blindTap ? .all : .subviews)
                .overlay(alignment: .top) { header(layout) }
            }

            if isBlindMode, isReady {
                blindBlackoutOverlay.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isBlindMode)
        .environment(\.colorScheme, scheme)
        .environment(\.locale, AppAppearancePreferences.locale)
        .statusBarHidden()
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
        .onChange(of: watchService.latestIPadSnapshot) { _, pushed in
            guard inForeground, !isChoosing, let pushed, selectedTarget != nil else { return }
            readerSnapshot = pushed
        }
        .onChange(of: isReady) { _, ready in syncVolumeBridge(exitBlindIf: !ready) }
        .onChange(of: showPaywall) { _, showing in syncVolumeBridge(exitBlindIf: showing) }
        .onChange(of: proPurchase.hasProAccess) { _, _ in syncVolumeBridge() }
        .sheet(isPresented: $showPaywall, onDismiss: refreshSelectedDeviceAndStatus) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear {
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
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
            VolumeKeyService.shared.unregister(volumeBridge)
            invalidateRemoteRequests()
            exitBlindMode(haptic: false)
            pendingTurnCommands.removeAll()
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            inForeground = true
            syncVolumeBridge()
            VolumeKeyService.shared.refresh(for: volumeBridge)
            if !isChoosing && !showPaywall && !isSending { refreshSelectedDeviceAndStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            inForeground = false
            syncVolumeBridge(exitBlindIf: true)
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

    // MARK: - Pure-Black Blind Touchpad & Volume Keys

    private var blindBlackoutOverlay: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhoneControlBlindTouchPad(onCommand: trigger, onExit: { exitBlindMode(haptic: true) }).ignoresSafeArea()
            VStack(spacing: 10) {
                if let feedback = turnFeedback {
                    Text(feedback).font(.subheadline.weight(.medium))
                } else if let progress = readerSnapshot?.bookProgress {
                    Text(verbatim: formattedProgress(progress))
                        .font(.system(.title3, design: .serif, weight: .medium))
                        .monospacedDigit()
                }
                Text("remote_blind_mode_hint").font(.subheadline)
                Text("remote_blind_mode_exit_hint").font(.caption)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.white.opacity(turnFeedback != nil ? 0.30 : (blindHintDimmed ? 0.10 : 0.28)))
            .padding(.horizontal, 32)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.6), value: blindHintDimmed)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("remote_blind_mode_title"))
        .accessibilityHint(Text("remote_blind_mode_hint"))
        .accessibilityAction(.escape) { exitBlindMode(haptic: true) }
        .accessibilityAction(named: Text("nearby_ipad_next")) { trigger(.next, inputMethod: .blindTap) }
        .accessibilityAction(named: Text("nearby_ipad_prev")) { trigger(.prev, inputMethod: .blindDoubleTap) }
        .accessibilityAction(named: Text("remote_restore_screen")) { exitBlindMode(haptic: true) }
    }

    private func enterBlindMode() {
        meImpact(.soft)
        #if !targetEnvironment(macCatalyst)
        if dimmedScreen == nil, let screen = DuoLayoutPolicy.activeDisplayScreen() {
            previousBrightness = screen.brightness
            dimmedScreen = screen
            screen.brightness = 0
        }
        #endif
        blindHintDimmed = false
        isBlindMode = true
        blindHintTask?.cancel()
        blindHintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, isBlindMode else { return }
            blindHintDimmed = true
        }
        PostHogAnalytics.shared.capture("phone_control_blind_mode_toggled", properties: ["enabled": true])
    }

    private func exitBlindMode(haptic: Bool) {
        let wasActive = isBlindMode
        blindHintTask?.cancel()
        blindHintTask = nil
        isBlindMode = false
        blindHintDimmed = false
        #if !targetEnvironment(macCatalyst)
        if let screen = dimmedScreen {
            if screen.brightness < 0.01 { screen.brightness = previousBrightness }
            dimmedScreen = nil
        }
        #endif
        if haptic, wasActive {
            meImpact(.rigid)
            PostHogAnalytics.shared.capture("phone_control_blind_mode_toggled", properties: ["enabled": false])
        }
    }

    private func registerVolumeKeys() {
        syncVolumeBridge()
        VolumeKeyService.shared.register(volumeBridge)
        VolumeKeyService.shared.onTurn = { trigger($0 == .forward ? .next : .prev, inputMethod: .volumeKey) }
        VolumeKeyService.shared.refresh(for: volumeBridge)
    }

    private func syncVolumeBridge(exitBlindIf shouldExitBlind: Bool = false) {
        let wasReady = volumeBridge.isRemoteReady
        let nowReady = isReady && inForeground && !showPaywall && canControlRemote
        volumeBridge.isRemoteReady = nowReady
        if nowReady && !wasReady { VolumeKeyService.shared.refresh(for: volumeBridge) }
        if shouldExitBlind, isBlindMode { exitBlindMode(haptic: false) }
    }

    // MARK: - Header & Notice

    private func header(_ layout: PaintedLayout) -> some View {
        HStack(spacing: 2) {
            Spacer()
            if isReady {
                Button {
                    isBlindMode ? exitBlindMode(haptic: true) : enterBlindMode()
                } label: {
                    RoundIcon(name: isBlindMode ? "sun.max.fill" : "moon.fill", onPainting: !layout.isWide)
                }
                .accessibilityLabel(Text(meL10n(isBlindMode ? "remote_restore_screen" : "remote_blind_mode_enter")))
            }
            Button {
                meImpact()
                UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
                dismiss()
            } label: {
                RoundIcon(name: "xmark", onPainting: !layout.isWide)
            }
            .accessibilityLabel(meL10n("close_button"))
        }
        .buttonStyle(.plain)
        .paintedHeaderPlace(layout)
    }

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

    // MARK: - Remote Surface

    @ViewBuilder
    private func remote(_ book: PhoneControlSnapshot, _ layout: PaintedLayout) -> some View {
        PaintedWords(title: book.bookTitle.isEmpty ? meL10n("phone_control_ready_title") : book.bookTitle,
                     layout: layout, isBook: true) {
            Button { isChoosing = true } label: {
                HStack(spacing: 5) {
                    if let turnFeedback {
                        Text(turnFeedback)
                    } else {
                        if !typeSize.isAccessibilitySize {
                            Text(selectedTarget?.name ?? "iPad")
                            Text(verbatim: "·")
                        }
                        Text(verbatim: meL10n("desk_progress_format", formattedProgress(book.bookProgress))).layoutPriority(1)
                    }
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                }
                .lineLimit(1)
                .font(layout.textFont)
                .foregroundStyle(.primary.opacity(0.62))
                .frame(minHeight: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(meL10n("remote_change")))
        }
        .lineLimit(2)
        .layoutPriority(1)

        GeometryReader { proxy in
            if controlStyle == .blindTap {
                blindTapPadCard
            } else {
                let gap: CGFloat = 14
                VStack(spacing: gap) {
                    remoteButton(.prev).frame(height: max(56, (proxy.size.height - gap) * 0.24))
                    remoteButton(.next)
                }
            }
        }
        .frame(minHeight: 170)
        .padding(.top, 16)

        Button(action: enterBlindMode) {
            Label(meL10n("remote_blind_mode_enter"), systemImage: "moon.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppColors.secondaryText)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)

        ProNote(key: "phone_control_pro_banner") { presentPaywall(source: "phone_control_inline_pill") }
    }

    private func formattedProgress(_ progress: Double) -> String {
        progress.formatted(.percent.precision(.fractionLength(0)).locale(AppAppearancePreferences.locale))
    }

    private var primaryRemoteFill: AnyShapeStyle {
        scheme == .dark
            ? AnyShapeStyle(LinearGradient(
                colors: [Color(red: 0.14, green: 0.24, blue: 0.43), Color(red: 0.07, green: 0.12, blue: 0.22)],
                startPoint: .top, endPoint: .bottom
            ))
            : AnyShapeStyle(AppColors.primaryButtonFill)
    }

    private var blindTapPadCard: some View {
        let highlighted = lastPressedDirection != nil
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return ZStack {
            VStack(spacing: 8) {
                Image(systemName: "hand.tap.fill").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white.opacity(0.82))
                Text("remote_blind_pad_primary").font(.system(.title3, weight: .semibold)).foregroundStyle(.white)
                Text("remote_blind_pad_secondary").font(.caption).foregroundStyle(.white.opacity(0.72))
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .allowsHitTesting(false)
            PhoneControlBlindTouchPad(onCommand: trigger, onExit: nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(primaryRemoteFill, in: shape)
        .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
        .brightness(highlighted ? 0.12 : 0)
        .scaleEffect(highlighted ? 0.985 : 1)
        .animation(.easeOut(duration: 0.12), value: highlighted)
        .clipShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("remote_blind_pad_primary"))
        .accessibilityHint(Text("remote_blind_pad_secondary"))
        .accessibilityAction(named: Text("nearby_ipad_next")) { trigger(.next, inputMethod: .blindTap) }
        .accessibilityAction(named: Text("nearby_ipad_prev")) { trigger(.prev, inputMethod: .blindDoubleTap) }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 44).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > 48, abs(dx) > abs(value.translation.height) else { return }
            trigger(dx < 0 ? .next : .prev, inputMethod: .swipe)
        }
    }

    private func remoteButton(_ command: PageCommand) -> some View {
        let next = command == .next
        let title = meL10n(next ? "nearby_ipad_next" : "nearby_ipad_prev")
        let highlighted = lastPressedDirection == command
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return Button { trigger(command, inputMethod: .tap) } label: {
            HStack(spacing: 14) {
                if !next { Image(systemName: "chevron.left") }
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
                if next { Image(systemName: "chevron.right") }
            }
            .font(.system(next ? .title : .title3, weight: .semibold))
            .foregroundStyle(next ? .white : AppColors.primaryText)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(next ? primaryRemoteFill : AnyShapeStyle(AppColors.cardBackground), in: shape)
            .overlay(shape.strokeBorder(next ? .white.opacity(0.1) : Color.paintedRim(false, scheme), lineWidth: 0.75))
            .brightness(highlighted ? (next ? 0.14 : -0.08) : 0)
            .scaleEffect(highlighted ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: highlighted)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - Actions (FIFO 3-Item Pipeline + Distinct Next/Prev Haptics)

    private func presentPaywall(source: String) {
        paywallSource = source
        showPaywall = true
    }

    private func trigger(_ command: PageCommand, inputMethod: PhoneControlInputMethod = .tap) {
        guard canControlRemote else {
            meImpact()
            presentPaywall(source: "phone_control_pro_required")
            return
        }
        guard readerState == .ready, selectedTarget?.id == PagePilotNearbySelectionStore.selectedTarget()?.id else {
            refreshSelectedDeviceAndStatus()
            return
        }
        playDistinctTurnHaptic(for: command)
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

    private func playDistinctTurnHaptic(for command: PageCommand) {
        if command == .next {
            meImpact(.medium)
        } else {
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.impactOccurred()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { gen.impactOccurred() }
        }
    }

    private func flashPressedDirection(_ command: PageCommand) {
        lastPressedDirection = command
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if lastPressedDirection == command { lastPressedDirection = nil }
        }
    }

    private func invalidateRemoteRequests() {
        sessionEpoch = UUID()
        requestID = nil
        inFlightTurns = 0
        pendingTurnCommands.removeAll()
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

private struct PhoneControlBlindTouchPad: UIViewRepresentable {
    let onCommand: @MainActor (PageCommand, PhoneControlInputMethod) -> Void
    let onExit: (@MainActor () -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(onCommand: onCommand, onExit: onExit) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pan)
        if onExit != nil {
            let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
            longPress.minimumPressDuration = 0.85
            longPress.allowableMovement = 28
            view.addGestureRecognizer(longPress)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onCommand = onCommand
        context.coordinator.onExit = onExit
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) { coordinator.teardown() }

    @MainActor
    final class Coordinator: NSObject {
        var onCommand: @MainActor (PageCommand, PhoneControlInputMethod) -> Void
        var onExit: (@MainActor () -> Void)?
        private lazy var classifier = PhoneControlBlindTapClassifier { [weak self] in self?.onCommand($0, $1) }

        init(onCommand: @escaping @MainActor (PageCommand, PhoneControlInputMethod) -> Void, onExit: (@MainActor () -> Void)?) {
            self.onCommand = onCommand
            self.onExit = onExit
        }

        func teardown() { classifier.cancelPendingTap() }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended { classifier.registerTap() }
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began {
                classifier.cancelPendingTap()
            } else if recognizer.state == .ended, let view = recognizer.view {
                let t = recognizer.translation(in: view)
                guard abs(t.x) > 48, abs(t.x) > abs(t.y) else { return }
                onCommand(t.x < 0 ? .next : .prev, .swipe)
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began else { return }
            classifier.cancelPendingTap()
            onExit?()
        }
    }
}
