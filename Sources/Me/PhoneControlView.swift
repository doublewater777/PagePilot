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
    /// Readium sometimes publishes the location after it acknowledges the turn.
    /// Only query status, never replay a turn. A new request cancels this task.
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

/// The iPad over there on its desk. Finding it, waiting for it and turning its pages share this picture,
/// and only the paper under it changes.
struct RemoteStage<Paper: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let layout: PaintedLayout
    /// The iPad lights up with every turned page.
    var turns = 0
    @ViewBuilder let paper: Paper

    var body: some View {
        let stack = layout.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        stack {
            // The painting of the page turn tab down to the desk. The hand with the iPhone below it is the reader's own now.
            PaintedScene(name: "TourTurnPhone", scale: 2.09, point: UnitPoint(x: 0.586, y: 0), spot: UnitPoint(x: 0.5, y: 0)) { side in
                PaintedScreen()
                    .fill(.white)
                    .blur(radius: side * 0.004)
                    .frame(width: side, height: side)
                    .blendMode(.plusLighter)
                    .phaseAnimator([0, 0.24], trigger: turns) { screen, light in
                        screen.opacity(light)
                    } animation: { light in
                        .easeOut(duration: light == 0 ? 0.6 : 0.1)
                    }
            }
            .paintedEdges(layout)
            .overWords(layout)
            .accessibilityHidden(true)
            .frame(width: layout.isWide ? layout.paintingWidth : nil,
                   height: layout.isWide ? nil : typeSize.isAccessibilitySize ? layout.insets.top + 140
                       : layout.paintingHeight(0.42, typeSize).upperBound)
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

/// Scrolls only when there is more than fits.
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

/// The stage in a sheet of its own.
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

/// The screen of the iPad in the painting.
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

/// Full-screen remote for a nearby iPad. It starts with the list of them when none is connected yet.
struct PhoneControlView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var inForeground = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize

    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared

    @State private var selectedTarget: PagePilotNearbyTarget?
    @State private var readerSnapshot: PhoneControlSnapshot?
    @State private var requestID: UUID?
    @State private var turns = 0
    @State private var turnFeedback: String?
    @State private var feedbackID = UUID()

    private var readerState: RemoteReaderState {
        RemoteReaderState.resolve(hasTarget: selectedTarget != nil, connected: watchService.isIPadLinkConnected,
                                  snapshot: readerSnapshot)
    }

    @State private var inFlightTurns: Int = 0
    @State private var sessionEpoch: UUID = UUID()
    private var isSending: Bool { inFlightTurns > 0 }
    @State private var pendingTurnCommands: [PageCommand] = []
    @State private var lastPressedDirection: PageCommand?
    @State private var isChoosing: Bool = false
    @State private var showPaywall: Bool = false
    @State private var paywallSource: String = "phone_control_mode"
    #if !targetEnvironment(macCatalyst)
    @State private var dimmedScreen: UIScreen?
    @State private var previousBrightness: CGFloat = 0
    #endif
    @State private var previousIdleTimerDisabled: Bool = false

    private var isReady: Bool { readerState == .ready && !isChoosing }

    /// Dark while the screen is dimmed. A preferred scheme would stay dark for good.
    private var scheme: ColorScheme {
        #if targetEnvironment(macCatalyst)
        return colorScheme
        #else
        return dimmedScreen == nil ? colorScheme : .dark
        #endif
    }

    /// Opening PagePilot or a book on the iPad is enough. Nobody has to ask again here.
    private var keepsAsking: Bool {
        (readerState == .waitingForBook || readerState == .disconnected) && inForeground && !isChoosing && !showPaywall
    }

    private var canControlRemote: Bool {
        proPurchase.hasProAccess
    }

    var body: some View {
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
            .gesture(swipe, including: isReady ? .all : .subviews)
            .overlay(alignment: .top) { header(layout) }
        }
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
        .sheet(isPresented: $showPaywall, onDismiss: refreshSelectedDeviceAndStatus) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear {
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            watchService.activate()
            refreshSelectedDeviceAndStatus()
            PostHogAnalytics.shared.screen("phone_control")
            PostHogAnalytics.shared.capture("phone_control_opened", properties: [
                "destination": "nearbyDevice",
                "has_pro": proPurchase.hasProAccess,
                "has_target": selectedTarget != nil,
            ])
        }
        .onDisappear {
            invalidateRemoteRequests()
            restoreBrightness()
            pendingTurnCommands.removeAll()
            restoreIdleTimerState()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            inForeground = true
            if !isChoosing && !showPaywall && !isSending { refreshSelectedDeviceAndStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            inForeground = false
            invalidateRemoteRequests()
            restoreBrightness()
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

    // MARK: - Over the painting

    private func restoreBrightness() {
        #if !targetEnvironment(macCatalyst)
        guard let screen = dimmedScreen else { return }
        if screen.brightness < 0.01 { screen.brightness = previousBrightness }
        dimmedScreen = nil
        #endif
    }

    private func header(_ layout: PaintedLayout) -> some View {
        HStack(spacing: 2) {
            Spacer()
            #if !targetEnvironment(macCatalyst)
            if isReady {
                Button {
                    if dimmedScreen != nil {
                        restoreBrightness()
                    } else if let screen = DuoLayoutPolicy.activeDisplayScreen() {
                        previousBrightness = screen.brightness
                        dimmedScreen = screen
                        screen.brightness = 0
                    }
                } label: {
                    RoundIcon(name: dimmedScreen == nil ? "moon" : "sun.max.fill", onPainting: !layout.isWide)
                }
                .accessibilityLabel(Text(NSLocalizedString(dimmedScreen == nil ? "remote_dim_screen" : "remote_restore_screen", comment: "")))
            }
            #endif
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                restoreIdleTimerState()
                dismiss()
            } label: {
                RoundIcon(name: "xmark", onPainting: !layout.isWide)
            }
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
        .buttonStyle(.plain)
        .paintedHeaderPlace(layout)
    }

    // MARK: - Not ready yet

    /// What is missing before the first turn.
    @ViewBuilder
    private func notice(_ layout: PaintedLayout) -> some View {
        PaintedWords(title: NSLocalizedString(noticeKey + "_title", comment: ""), layout: layout) {
            if readerState == .checking {
                PaintedText(text: selectedTarget?.name ?? "iPad", font: layout.textFont)
            } else {
                PaintedText(noticeKey + "_line", font: layout.textFont)
            }
        }
        Group {
            if readerState == .proRequired {
                Button(NSLocalizedString("webdav_retry_button", comment: ""), action: refreshSelectedDeviceAndStatus)
                    .buttonStyle(PaintedButtonStyle())
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .frame(minHeight: 56)
        .padding(.top, 26)
        Button { isChoosing = true } label: {
            Text(NSLocalizedString("remote_change", comment: "")).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(AppColors.secondaryText)
        .padding(.top, 6)
    }

    private var noticeKey: String {
        switch readerState {
        case .checking: return "remote_connecting"
        case .waitingForBook: return "remote_book"
        // This iPhone has Pro, or the paywall had come instead.
        case .proRequired: return "remote_restore"
        case .unselected, .disconnected, .ready: return "remote_lost"
        }
    }

    // MARK: - The remote

    @ViewBuilder
    private func remote(_ book: PhoneControlSnapshot, _ layout: PaintedLayout) -> some View {
        PaintedWords(title: book.bookTitle.isEmpty ? NSLocalizedString("phone_control_ready_title", comment: "") : book.bookTitle,
                     layout: layout, isBook: true) {
            Button { isChoosing = true } label: {
                HStack(spacing: 5) {
                    if let turnFeedback {
                        Text(turnFeedback)
                    } else {
                        // Very large text has no room for both.
                        if !typeSize.isAccessibilitySize {
                            Text(selectedTarget?.name ?? "iPad")
                            Text(verbatim: "·")
                        }
                        Text(verbatim: String(format: NSLocalizedString("desk_progress_format", comment: ""),
                                              book.bookProgress.formatted(.percent.precision(.fractionLength(0)).locale(AppAppearancePreferences.locale))))
                            .layoutPriority(1)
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
            .accessibilityHint(Text(NSLocalizedString("remote_change", comment: "")))
        }
        .lineLimit(2)
        .layoutPriority(1)
        GeometryReader { proxy in
            let gap: CGFloat = 14
            VStack(spacing: gap) {
                remoteButton(.prev).frame(height: max(56, (proxy.size.height - gap) * 0.24))
                remoteButton(.next)
            }
        }
        .frame(minHeight: 170)
        .padding(.top, 16)
        ProNote(key: "phone_control_pro_banner") {
            paywallSource = "phone_control_inline_pill"
            showPaywall = true
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 44)
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 48, abs(dx) > abs(value.translation.height) else { return }
                trigger(dx < 0 ? .next : .prev, inputMethod: .swipe)
            }
    }

    private func remoteButton(_ command: PageCommand) -> some View {
        let next = command == .next
        let isDark = scheme == .dark
        let title = NSLocalizedString(next ? "nearby_ipad_next" : "nearby_ipad_prev", comment: "")
        let highlighted = lastPressedDirection == command
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        // The light button of the night would dazzle in this size.
        let nextFill: AnyShapeStyle = isDark
            ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.14, green: 0.24, blue: 0.43), Color(red: 0.07, green: 0.12, blue: 0.22)], startPoint: .top, endPoint: .bottom))
            : AnyShapeStyle(AppColors.primaryButtonFill)
        return Button {
            trigger(command, inputMethod: .tap)
        } label: {
            HStack(spacing: 14) {
                if !next { Image(systemName: "chevron.left") }
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
                if next { Image(systemName: "chevron.right") }
            }
            .font(.system(next ? .title : .title3, weight: .semibold))
            .foregroundStyle(next ? .white : AppColors.primaryText)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(next ? nextFill : AnyShapeStyle(AppColors.cardBackground), in: shape)
            .overlay(shape.strokeBorder(next ? .white.opacity(0.1) : Color.paintedRim(false, scheme), lineWidth: 0.75))
            .brightness(highlighted ? (next ? 0.14 : -0.08) : 0)
            .scaleEffect(highlighted ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: highlighted)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - Actions (with FIFO 3-Item Command Queue + Distinct Next/Prev Haptics)

    private func trigger(_ command: PageCommand, inputMethod: PhoneControlInputMethod = .tap) {
        guard canControlRemote else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            paywallSource = "phone_control_pro_required"
            showPaywall = true
            return
        }

        guard readerState == .ready, selectedTarget?.id == PagePilotNearbySelectionStore.selectedTarget()?.id else {
            refreshSelectedDeviceAndStatus()
            return
        }

        playDistinctTurnHaptic(for: command)
        flashPressedDirection(command)

        // Pipeline up to 3 turns directly onto the ordered TCP connection at 0ms
        // so rapid consecutive taps never wait behind a round-trip lock.
        if inFlightTurns >= 3 {
            if pendingTurnCommands.count < 2 {
                pendingTurnCommands.append(command)
            }
            return
        }

        dispatchTurn(command, inputMethod: inputMethod)
    }

    private func drainNextQueuedTurn() {
        while inFlightTurns < 3, !pendingTurnCommands.isEmpty {
            guard canControlRemote else {
                pendingTurnCommands.removeAll()
                return
            }
            let nextCommand = pendingTurnCommands.removeFirst()
            dispatchTurn(nextCommand, inputMethod: .tap)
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
                    turnFeedback = NSLocalizedString("page_turn_outcome_not_turned", comment: "")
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
                    paywallSource = "phone_control_pro_required"
                    showPaywall = true
                }
            } else {
                drainNextQueuedTurn()
            }
        }
    }

    private func playDistinctTurnHaptic(for command: PageCommand) {
        if command == .next {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } else {
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.impactOccurred()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                gen.impactOccurred()
            }
        }
    }

    private func flashPressedDirection(_ command: PageCommand) {
        lastPressedDirection = command
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if lastPressedDirection == command {
                lastPressedDirection = nil
            }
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

    private func restoreIdleTimerState() {
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
    }
}

enum PhoneControlInputMethod: String {
    case tap
    case swipe
}
