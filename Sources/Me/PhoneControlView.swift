//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Pure state helper for bedside screen dimming so brightness is always restored cleanly.
struct PhoneControlDimmingState: Equatable {
    static let dimmedBrightness: CGFloat = 0.06

    private(set) var isDimmed = false
    private(set) var savedBrightness: CGFloat?

    mutating func toggle(currentBrightness: CGFloat) -> CGFloat {
        if isDimmed {
            return restore() ?? currentBrightness
        }
        savedBrightness = currentBrightness
        isDimmed = true
        return min(currentBrightness, Self.dimmedBrightness)
    }

    mutating func restore() -> CGFloat? {
        guard isDimmed else { return nil }
        isDimmed = false
        defer { savedBrightness = nil }
        return savedBrightness
    }
}

/// Full-screen remote allowing iPhone to turn pages on a nearby iPad or Mac.
/// Follows the app's appearance setting by default and shifts to low-luminance OLED black
/// only when the user enables Bedside Dimming.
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
    @State private var dimming = PhoneControlDimmingState()
    @State private var previousIdleTimerDisabled: Bool = false

    private var isDarkSurface: Bool {
        dimming.isDimmed || colorScheme == .dark
    }

    private var isConnected: Bool {
        selectedTarget != nil && proPurchase.hasProAccess && watchService.isIPadLinkConnected
    }

    private var canvasBackground: Color {
        dimming.isDimmed ? Color.black : AppColors.background
    }

    private var chromeSurface: Color {
        dimming.isDimmed ? Color.white.opacity(0.08) : AppColors.cardBackground
    }

    private var chromeBorder: Color {
        dimming.isDimmed
            ? Color.white.opacity(0.12)
            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    private var chromePrimaryText: Color {
        dimming.isDimmed ? Color.white.opacity(0.85) : AppColors.primaryText
    }

    private var chromeSecondaryText: Color {
        dimming.isDimmed ? Color.white.opacity(0.55) : AppColors.secondaryText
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
        .preferredColorScheme(dimming.isDimmed ? .dark : nil)
        .statusBarHidden(dimming.isDimmed)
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
        }
        .onDisappear {
            restoreScreenAndIdleState()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                restoreBrightnessIfNeeded()
            } else {
                refreshSelectedDeviceAndStatus()
            }
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, connected in
            if connected {
                fetchRemoteStatus()
            }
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
                toggleDimming()
            } label: {
                Image(systemName: dimming.isDimmed ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(dimming.isDimmed ? AppColors.accentTeal : chromePrimaryText)
                    .frame(width: 38, height: 38)
                    .background(
                        dimming.isDimmed
                            ? AppColors.accentTeal.opacity(0.22)
                            : chromeSurface,
                        in: Circle()
                    )
                    .overlay(
                        Circle().stroke(
                            dimming.isDimmed ? AppColors.accentTeal.opacity(0.35) : chromeBorder,
                            lineWidth: 0.75
                        )
                    )
                    .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("phone_control_dim_screen", comment: ""))

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                restoreScreenAndIdleState()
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
        if !proPurchase.hasProAccess { return .orange }
        if selectedTarget == nil { return .gray }
        return watchService.isIPadLinkConnected ? AppColors.accentTeal : .orange
    }

    // MARK: - Live Book Status Header

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(headerTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(dimming.isDimmed ? Color.white.opacity(0.55) : AppColors.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if remoteReaderReady && !remoteBookTitle.isEmpty {
                    Text("\(Int((remoteProgress * 100).rounded()))%")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppColors.accentTeal.opacity(dimming.isDimmed ? 0.65 : 1.0))
                }
            }

            if remoteReaderReady && !remoteBookTitle.isEmpty {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(dimming.isDimmed ? Color.white.opacity(0.10) : AppColors.progressTrack)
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
            dimming.isDimmed ? Color.white.opacity(0.06) : AppColors.cardBackground,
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
                Text(NSLocalizedString("phone_control_pro_banner", comment: ""))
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
                            trigger(.next)
                        } else if value.translation.width > 48 {
                            trigger(.prev)
                        }
                    }
            )
        }
    }

    private var prevButtonFillColor: Color {
        if dimming.isDimmed {
            return Color(white: 0.06)
        }
        return AppColors.cardBackground
    }

    private var prevButtonAccentColor: Color {
        if dimming.isDimmed {
            return Color.white.opacity(0.42)
        }
        return AppColors.primaryText.opacity(colorScheme == .dark ? 0.88 : 0.85)
    }

    private var prevButtonBorderColor: Color {
        if dimming.isDimmed {
            return Color.white.opacity(0.06)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08)
    }

    private var nextButtonFillColor: Color {
        if dimming.isDimmed {
            return Color(red: 0.05, green: 0.09, blue: 0.13)
        }
        if colorScheme == .dark {
            return Color(red: 0.08, green: 0.14, blue: 0.22)
        }
        return AppColors.cardBackground
    }

    private var nextButtonAccentColor: Color {
        if dimming.isDimmed {
            return AppColors.accentTeal.opacity(0.55)
        }
        return colorScheme == .dark ? Color.white : AppColors.accentBlue
    }

    private var nextButtonBorderColor: Color {
        if dimming.isDimmed {
            return AppColors.accentTeal.opacity(0.18)
        }
        return AppColors.accentTeal.opacity(colorScheme == .dark ? 0.38 : 0.35)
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
            trigger(command)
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

    private func trigger(_ command: PageCommand) {
        guard proPurchase.hasProAccess else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            paywallSource = "phone_control_tap"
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

        watchService.sendPhoneControlCommand(command) { snapshot in
            isSending = false
            apply(snapshot)
            if !snapshot.ok {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
        }
    }

    private func refreshSelectedDeviceAndStatus() {
        selectedTarget = PagePilotNearbySelectionStore.selectedTarget()
        watchService.prepareIPadRelay()
        if selectedTarget == nil {
            remoteBookTitle = ""
            remoteProgress = 0
            remoteReaderReady = false
            statusMessage = NSLocalizedString("phone_control_no_device_subtitle", comment: "")
        } else if proPurchase.hasProAccess {
            statusMessage = nil
            fetchRemoteStatus()
        }
    }

    private func fetchRemoteStatus() {
        guard selectedTarget != nil, proPurchase.hasProAccess else { return }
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

    private func toggleDimming() {
        guard let screen = DuoLayoutPolicy.activeDisplayScreen() else { return }
        let next = dimming.toggle(currentBrightness: screen.brightness)
        screen.brightness = next
    }

    private func restoreBrightnessIfNeeded() {
        if let restored = dimming.restore() {
            DuoLayoutPolicy.activeDisplayScreen()?.brightness = restored
        }
    }

    private func restoreScreenAndIdleState() {
        restoreBrightnessIfNeeded()
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
    }
}
