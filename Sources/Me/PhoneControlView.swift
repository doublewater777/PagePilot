//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Full-screen remote allowing iPhone to turn pages on a nearby iPad or Mac.
/// Follows the app's appearance setting.
struct PhoneControlView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared

    @State private var selectedTarget: PagePilotNearbyTarget?
    @State private var remoteBookTitle: String = ""
    @State private var remoteProgress: Double = 0.0
    @State private var remoteReaderReady: Bool = false
    @State private var statusMessage: String?
    @State private var isSending: Bool = false
    @State private var lastPressedDirection: PageCommand?
    @State private var showDevicePicker: Bool = false
    @State private var showPaywall: Bool = false
    @State private var paywallSource: String = "phone_control_mode"
    @State private var previousIdleTimerDisabled: Bool = false
    @State private var volumeKeyBridge = PhoneControlVolumeKeyBridge()
    @State private var remainingFreeTurns: Int = RemoteControlTrialQuota.remainingFreeTurns(
        hasProAccess: ProPurchaseManager.shared.hasProAccess
    )

    private var canControlRemote: Bool {
        proPurchase.hasProAccess || remainingFreeTurns > 0
    }

    private var isDarkSurface: Bool {
        colorScheme == .dark
    }

    private var isConnected: Bool {
        selectedTarget != nil && canControlRemote && watchService.isIPadLinkConnected
    }

    private var canvasBackground: Color {
        AppColors.background
    }

    private var chromeSurface: Color {
        AppColors.cardBackground
    }

    private var chromeBorder: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    private var chromePrimaryText: Color {
        AppColors.primaryText
    }

    private var chromeSecondaryText: Color {
        AppColors.secondaryText
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()

            VStack(spacing: 14) {
                topBar
                statusHeader
                if !proPurchase.hasProAccess {
                    proBanner
                }
                remotePad
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .sheet(isPresented: $showDevicePicker, onDismiss: refreshSelectedDeviceAndStatus) {
            NavigationStack {
                NearbyIPadSelectionView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done", comment: "")) {
                                showDevicePicker = false
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $showPaywall, onDismiss: refreshSelectedDeviceAndStatus) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear {
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            watchService.activate()
            refreshSelectedDeviceAndStatus()
            registerVolumeKeyControl()
            PostHogAnalytics.shared.screen("phone_control")
            PostHogAnalytics.shared.capture("phone_control_opened", properties: [
                "has_pro": proPurchase.hasProAccess,
                "has_target": selectedTarget != nil,
                "remaining_free_turns": proPurchase.hasProAccess ? -1 : remainingFreeTurns,
            ])
        }
        .onDisappear {
            VolumeKeyService.shared.unregister(volumeKeyBridge)
            restoreIdleTimerState()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshSelectedDeviceAndStatus()
            }
            syncVolumeKeyBehavior()
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, connected in
            if connected {
                fetchRemoteStatus()
            }
        }
        .onChange(of: showDevicePicker) { _, _ in
            syncVolumeKeyBehavior()
        }
        .onChange(of: showPaywall) { _, _ in
            syncVolumeKeyBehavior()
        }
        .onChange(of: proPurchase.hasProAccess) { _, _ in
            refreshRemainingFreeTurns()
            syncVolumeKeyBehavior()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showDevicePicker = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Image(systemName: selectedTarget?.systemImage ?? "laptopcomputer.and.ipad")
                        .font(.system(size: 13, weight: .semibold))
                    Text(selectedTarget?.name ?? NSLocalizedString("phone_control_choose_device", comment: ""))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(chromeSecondaryText)
                }
                .foregroundStyle(chromePrimaryText)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(chromeSurface, in: Capsule())
                .overlay(
                    Capsule().stroke(chromeBorder, lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 6, y: 2)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                restoreIdleTimerState()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(chromePrimaryText)
                    .frame(width: 38, height: 38)
                    .background(chromeSurface, in: Circle())
                    .overlay(
                        Circle().stroke(chromeBorder, lineWidth: 0.75)
                    )
                    .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("close", comment: ""))
        }
    }

    private var statusDotColor: Color {
        if !canControlRemote { return .orange }
        if selectedTarget == nil { return .gray }
        return watchService.isIPadLinkConnected ? AppColors.accentTeal : .orange
    }

    // MARK: - Live Book Status Header

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(headerTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if remoteReaderReady && !remoteBookTitle.isEmpty {
                    Text("\(Int((remoteProgress * 100).rounded()))%")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppColors.accentTeal)
                }
            }

            if remoteReaderReady && !remoteBookTitle.isEmpty {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppColors.progressTrack)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [AppColors.accentBlue, AppColors.accentTeal],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(6, geo.size.width * remoteProgress))
                    }
                }
                .frame(height: 4)
            } else if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 13))
                    .foregroundStyle(chromeSecondaryText)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            AppColors.cardBackground,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(chromeBorder, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 10, y: 4)
    }

    private var headerTitle: String {
        if !remoteBookTitle.isEmpty {
            return remoteBookTitle
        }
        if selectedTarget == nil {
            return NSLocalizedString("phone_control_no_device_title", comment: "")
        }
        if !watchService.isIPadLinkConnected {
            return NSLocalizedString("phone_control_connecting", comment: "")
        }
        return NSLocalizedString("phone_control_ready_title", comment: "")
    }

    // MARK: - Pro Gate Banner

    private var proBanner: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            paywallSource = "phone_control_banner"
            showPaywall = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(proBannerText)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.92) : AppColors.primaryText)
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(chromeSecondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: isDarkSurface
                        ? [Color(red: 0.16, green: 0.22, blue: 0.38), Color(red: 0.10, green: 0.20, blue: 0.26)]
                        : [AppColors.accentBlue.opacity(0.10), AppColors.accentTeal.opacity(0.10)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        isDarkSurface ? Color.white.opacity(0.15) : AppColors.accentBlue.opacity(0.22),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var proBannerText: String {
        if remainingFreeTurns > 0 {
            return String(
                format: NSLocalizedString("phone_control_free_trial_banner_format", comment: ""),
                remainingFreeTurns
            )
        }
        return NSLocalizedString("phone_control_pro_banner", comment: "")
    }

    // MARK: - Blind-Tap Remote Pad

    private var remotePad: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 14
            let available = max(240, geo.size.height - spacing)
            let prevHeight = available * 0.34
            let nextHeight = available * 0.66

            VStack(spacing: spacing) {
                remoteButton(
                    command: .prev,
                    title: NSLocalizedString("nearby_ipad_prev", comment: ""),
                    systemImage: "chevron.left",
                    fillColor: prevButtonFillColor,
                    accentColor: prevButtonAccentColor,
                    borderColor: prevButtonBorderColor
                )
                .frame(height: prevHeight)

                remoteButton(
                    command: .next,
                    title: NSLocalizedString("nearby_ipad_next", comment: ""),
                    systemImage: "chevron.right",
                    fillColor: nextButtonFillColor,
                    accentColor: nextButtonAccentColor,
                    borderColor: nextButtonBorderColor
                )
                .frame(height: nextHeight)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 44, coordinateSpace: .local)
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        if value.translation.width < -48 {
                            trigger(.next, inputMethod: .swipe)
                        } else if value.translation.width > 48 {
                            trigger(.prev, inputMethod: .swipe)
                        }
                    }
            )
        }
    }

    private var prevButtonFillColor: Color {
        AppColors.cardBackground
    }

    private var prevButtonAccentColor: Color {
        AppColors.primaryText.opacity(colorScheme == .dark ? 0.88 : 0.85)
    }

    private var prevButtonBorderColor: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    private var nextButtonFillColor: Color {
        if colorScheme == .dark {
            return Color(red: 0.08, green: 0.14, blue: 0.22)
        }
        return AppColors.cardBackground
    }

    private var nextButtonAccentColor: Color {
        colorScheme == .dark ? Color.white : AppColors.accentBlue
    }

    private var nextButtonBorderColor: Color {
        AppColors.accentTeal.opacity(colorScheme == .dark ? 0.38 : 0.35)
    }

    private func remoteButton(
        command: PageCommand,
        title: String,
        systemImage: String,
        fillColor: Color,
        accentColor: Color,
        borderColor: Color
    ) -> some View {
        let isHighlighted = lastPressedDirection == command
        let showsLightNextTint = command == .next && !isDarkSurface
        return Button {
            trigger(command, inputMethod: .tap)
        } label: {
            VStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: command == .next ? 42 : 30, weight: .semibold))
                Text(title)
                    .font(.system(size: command == .next ? 22 : 17, weight: .semibold))
            }
            .foregroundStyle(accentColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(fillColor.opacity(isHighlighted ? 1.0 : 0.96))
                    .overlay {
                        if showsLightNextTint {
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            AppColors.accentBlue.opacity(isHighlighted ? 0.16 : 0.09),
                                            AppColors.accentTeal.opacity(isHighlighted ? 0.16 : 0.10),
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                    }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(isHighlighted ? AppColors.accentTeal : borderColor, lineWidth: isHighlighted ? 2 : 1)
            )
            .shadow(
                color: Color.black.opacity(isDarkSurface ? 0 : (command == .next ? 0.06 : 0.04)),
                radius: command == .next ? 14 : 10,
                y: command == .next ? 6 : 4
            )
            .scaleEffect(isHighlighted ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHighlighted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - Actions

    private func trigger(_ command: PageCommand, inputMethod: PhoneControlInputMethod = .tap) {
        refreshRemainingFreeTurns()
        guard canControlRemote else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            paywallSource = remainingFreeTurns == 0 && RemoteControlTrialQuota.usedTurns() > 0
                ? "phone_control_trial_exhausted"
                : "phone_control_tap"
            showPaywall = true
            return
        }
        guard selectedTarget != nil else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showDevicePicker = true
            return
        }
        guard !isSending else { return }

        UIImpactFeedbackGenerator(style: command == .next ? .medium : .light).impactOccurred()
        lastPressedDirection = command
        isSending = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if lastPressedDirection == command {
                lastPressedDirection = nil
            }
        }

        let wasFreeTrialTurn = !proPurchase.hasProAccess
        watchService.sendPhoneControlCommand(command) { snapshot in
            isSending = false
            refreshRemainingFreeTurns()
            syncVolumeKeyBehavior()
            apply(snapshot)
            PostHogAnalytics.shared.capture("phone_control_page_turn", properties: [
                "direction": command.rawValue,
                "input_method": inputMethod.rawValue,
                "ok": snapshot.ok,
                "is_free_trial_turn": wasFreeTrialTurn,
                "remaining_free_turns": proPurchase.hasProAccess ? -1 : remainingFreeTurns,
            ])
            if !snapshot.ok {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                if snapshot.errorCode == WatchPageTurnErrorCode.proRequired && !proPurchase.hasProAccess {
                    paywallSource = "phone_control_trial_exhausted"
                    showPaywall = true
                }
            }
        }
    }

    private func refreshRemainingFreeTurns() {
        remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: proPurchase.hasProAccess)
    }

    private func refreshSelectedDeviceAndStatus() {
        refreshRemainingFreeTurns()
        selectedTarget = PagePilotNearbySelectionStore.selectedTarget()
        watchService.prepareIPadRelay()
        if selectedTarget == nil {
            remoteBookTitle = ""
            remoteProgress = 0
            remoteReaderReady = false
            statusMessage = NSLocalizedString("phone_control_no_device_subtitle", comment: "")
        } else {
            statusMessage = nil
            fetchRemoteStatus()
        }
        syncVolumeKeyBehavior()
    }

    private func registerVolumeKeyControl() {
        syncVolumeKeyBehavior()
        VolumeKeyService.shared.register(volumeKeyBridge)
        VolumeKeyService.shared.onPageForward = {
            trigger(.next, inputMethod: .volumeKey)
        }
        VolumeKeyService.shared.onPageBackward = {
            trigger(.prev, inputMethod: .volumeKey)
        }
    }

    private func syncVolumeKeyBehavior() {
        volumeKeyBridge.volumeKeyBehavior = PhoneControlVolumeKeyBridge.behavior(
            isActive: scenePhase == .active,
            hasProAccess: canControlRemote,
            hasSelectedTarget: selectedTarget != nil,
            isPresentingModal: showDevicePicker || showPaywall
        )
    }

    private func fetchRemoteStatus() {
        guard selectedTarget != nil else { return }
        watchService.fetchSelectedIPadStatus { snapshot in
            apply(snapshot)
        }
    }

    private func apply(_ snapshot: PhoneControlSnapshot) {
        if snapshot.ok {
            remoteBookTitle = snapshot.bookTitle
            remoteProgress = snapshot.bookProgress
            remoteReaderReady = snapshot.readerReady
            if !snapshot.readerReady || snapshot.bookTitle.isEmpty {
                statusMessage = NSLocalizedString("phone_control_open_book_hint", comment: "")
            } else {
                statusMessage = nil
            }
        } else {
            switch snapshot.errorCode {
            case WatchPageTurnErrorCode.proRequired:
                statusMessage = NSLocalizedString("page_turn_outcome_pro_required", comment: "")
            case WatchPageTurnErrorCode.navigatorNotReady:
                remoteReaderReady = false
                statusMessage = NSLocalizedString("phone_control_open_book_hint", comment: "")
            case WatchPageTurnErrorCode.iPadNotFound:
                statusMessage = NSLocalizedString("phone_control_no_device_subtitle", comment: "")
            default:
                statusMessage = NSLocalizedString("phone_control_connection_failed", comment: "")
            }
        }
    }

    private func restoreIdleTimerState() {
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
    }
}

enum PhoneControlInputMethod: String {
    case tap
    case swipe
    case volumeKey = "volume_key"
}

final class PhoneControlVolumeKeyBridge: VolumeKeyBehaviorProvider {
    var volumeKeyBehavior: VolumeKeyBehavior = .controlVolume

    var bypassesGlobalVolumeKeyPreference: Bool {
        true
    }

    var isVolumeKeyHostKeyWindow: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .contains { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }
    }

    static func behavior(
        isActive: Bool,
        hasProAccess: Bool,
        hasSelectedTarget: Bool,
        isPresentingModal: Bool
    ) -> VolumeKeyBehavior {
        guard isActive, hasProAccess, hasSelectedTarget, !isPresentingModal else {
            return .controlVolume
        }
        return .turnPage
    }
}
