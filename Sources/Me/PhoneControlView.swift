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
    @ObservedObject private var browserServer = BrowserRemoteServer.shared
    @AppStorage("phone_control_destination") private var destinationRawValue: String = PhoneControlDestination.nearbyDevice.rawValue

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
    @State private var copiedAddress: Bool = false
    @State private var remainingFreeTurns: Int = RemoteControlTrialQuota.remainingFreeTurns(
        hasProAccess: ProPurchaseManager.shared.hasProAccess
    )

    private var destination: PhoneControlDestination {
        PhoneControlDestination(rawValue: destinationRawValue) ?? .nearbyDevice
    }

    private var isBrowserMode: Bool {
        destination == .desktopBrowser
    }

    private var canControlRemote: Bool {
        proPurchase.hasProAccess || remainingFreeTurns > 0
    }

    private var isDarkSurface: Bool {
        colorScheme == .dark
    }

    private var isConnected: Bool {
        if isBrowserMode {
            return canControlRemote && browserServer.isConnected
        }
        return selectedTarget != nil && canControlRemote && watchService.isIPadLinkConnected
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
                if isBrowserMode {
                    browserStatusHeader
                    if let importedTitle = browserServer.lastImportedPageTitle {
                        browserImportedBanner(title: importedTitle)
                    }
                } else {
                    statusHeader
                }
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
            if isBrowserMode {
                browserServer.start()
            }
            PostHogAnalytics.shared.screen("phone_control")
            PostHogAnalytics.shared.capture("phone_control_opened", properties: [
                "destination": destination.rawValue,
                "has_pro": proPurchase.hasProAccess,
                "has_target": isBrowserMode ? browserServer.isConnected : (selectedTarget != nil),
                "remaining_free_turns": proPurchase.hasProAccess ? -1 : remainingFreeTurns,
            ])
        }
        .onDisappear {
            restoreIdleTimerState()
            // Keep the server alive if a browser is actively connected so Apple Watch can keep flipping.
            if !browserServer.isConnected {
                browserServer.stop()
            }
        }
        .onChange(of: destinationRawValue) { _, _ in
            if isBrowserMode {
                browserServer.start()
            } else {
                refreshSelectedDeviceAndStatus()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshSelectedDeviceAndStatus()
                if isBrowserMode {
                    browserServer.start()
                }
            }
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, connected in
            if connected {
                fetchRemoteStatus()
            }
        }
        .onChange(of: proPurchase.hasProAccess) { _, _ in
            refreshRemainingFreeTurns()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            destinationSwitcher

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
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
    }

    private var destinationSwitcher: some View {
        HStack(spacing: 4) {
            destinationPill(
                .nearbyDevice,
                icon: "laptopcomputer.and.ipad",
                title: NSLocalizedString("phone_control_mode_device", comment: ""),
                dotColor: nearbyStatusDotColor
            )
            destinationPill(
                .desktopBrowser,
                icon: "globe",
                title: NSLocalizedString("phone_control_mode_browser", comment: ""),
                dotColor: browserStatusDotColor
            )
        }
        .padding(3)
        .background(chromeSurface, in: Capsule())
        .overlay(
            Capsule().stroke(chromeBorder, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 6, y: 2)
    }

    private func destinationPill(
        _ item: PhoneControlDestination,
        icon: String,
        title: String,
        dotColor: Color
    ) -> some View {
        let isSelected = destination == item
        return Button {
            guard destination != item else {
                if item == .nearbyDevice {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showDevicePicker = true
                }
                return
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeInOut(duration: 0.18)) {
                destinationRawValue = item.rawValue
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? chromePrimaryText : chromeSecondaryText)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background {
                if isSelected {
                    Capsule()
                        .fill(isDarkSurface ? Color.white.opacity(0.14) : AppColors.accentBlue.opacity(0.12))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var nearbyStatusDotColor: Color {
        if !canControlRemote { return .orange }
        if selectedTarget == nil { return .gray }
        return watchService.isIPadLinkConnected ? AppColors.accentTeal : .orange
    }

    private var browserStatusDotColor: Color {
        if !canControlRemote { return .orange }
        if browserServer.isConnected { return AppColors.accentTeal }
        return browserServer.isListening ? .orange : .gray
    }

    // MARK: - Live Book Status Header

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showDevicePicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: selectedTarget?.systemImage ?? "laptopcomputer.and.ipad")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppColors.accentBlue)
                        Text(selectedTarget?.name ?? NSLocalizedString("phone_control_choose_device", comment: ""))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(chromeSecondaryText)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(chromeSecondaryText)
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                if remoteReaderReady && !remoteBookTitle.isEmpty {
                    Text("\(Int((remoteProgress * 100).rounded()))%")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppColors.accentTeal)
                }
            }

            Text(headerTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)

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

    // MARK: - Desktop Browser Remote Header

    private var browserStatusHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            if browserServer.isConnected {
                HStack(alignment: .center, spacing: 8) {
                    Circle()
                        .fill(AppColors.accentTeal)
                        .frame(width: 8, height: 8)
                    Text(browserServer.connectedClientName.isEmpty
                         ? NSLocalizedString("browser_remote_connected_default", comment: "")
                         : browserServer.connectedClientName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(chromeSecondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(Int((browserServer.currentProgress * 100).rounded()))%")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppColors.accentTeal)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        browserServer.regeneratePIN()
                    } label: {
                        Image(systemName: "eject.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(chromeSecondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NSLocalizedString("browser_remote_disconnect", comment: ""))
                }

                Text(browserDisplayedTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)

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
                            .frame(width: max(6, geo.size.width * browserServer.currentProgress))
                    }
                }
                .frame(height: 4)
            } else {
                HStack(spacing: 8) {
                    Circle()
                        .fill(browserServer.isListening ? Color.orange : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(NSLocalizedString("browser_remote_waiting_title", comment: ""))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        browserServer.regeneratePIN()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(chromeSecondaryText)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(isDarkSurface ? 0.08 : 0.05), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NSLocalizedString("browser_remote_refresh_pin", comment: ""))
                }

                HStack(spacing: 10) {
                    Button {
                        let address = browserServer.connectionAddressDisplay
                        guard !address.isEmpty else { return }
                        UIPasteboard.general.string = address
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        copiedAddress = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            copiedAddress = false
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(NSLocalizedString("browser_remote_address_label", comment: ""))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(chromeSecondaryText)
                            HStack(spacing: 6) {
                                Text(browserServer.connectionAddressDisplay.isEmpty ? "…" : browserServer.connectionAddressDisplay)
                                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(AppColors.primaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Image(systemName: copiedAddress ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(copiedAddress ? AppColors.accentTeal : AppColors.accentBlue)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(isDarkSurface ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(NSLocalizedString("browser_remote_pin_label", comment: ""))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(chromeSecondaryText)
                        Text(browserServer.pairingPIN)
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(AppColors.accentTeal)
                            .tracking(2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(AppColors.accentTeal.opacity(isDarkSurface ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Text(NSLocalizedString("browser_remote_setup_hint", comment: ""))
                    .font(.system(size: 12.5))
                    .foregroundStyle(chromeSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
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

    private var browserDisplayedTitle: String {
        if !browserServer.currentPageTitle.isEmpty {
            return browserServer.currentPageTitle
        }
        if let url = URL(string: browserServer.currentPageURL), let host = url.host, !host.isEmpty {
            return host
        }
        return NSLocalizedString("browser_remote_ready_title", comment: "")
    }

    private func browserImportedBanner(title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppColors.accentTeal)
            Text(String(format: NSLocalizedString("browser_remote_imported_toast_format", comment: ""), title))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                browserServer.clearLastImportedPageTitle()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(chromeSecondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppColors.accentTeal.opacity(isDarkSurface ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AppColors.accentTeal.opacity(0.32), lineWidth: 0.75)
        )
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

        if isBrowserMode {
            triggerBrowserTurn(command, inputMethod: inputMethod)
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

    private func triggerBrowserTurn(_ command: PageCommand, inputMethod: PhoneControlInputMethod) {
        guard browserServer.isConnected else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            browserServer.start()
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
        browserServer.sendTurnCommand(command, source: "iphone") { snapshot in
            isSending = false
            if snapshot.ok {
                RemoteControlTrialQuota.recordSuccessfulFreeTurn(hasProAccess: proPurchase.hasProAccess)
            }
            refreshRemainingFreeTurns()
            PostHogAnalytics.shared.capture("browser_remote_page_turn", properties: [
                "direction": command.rawValue,
                "input_method": inputMethod.rawValue,
                "source": "iphone",
                "ok": snapshot.ok,
                "is_free_trial_turn": wasFreeTrialTurn,
                "remaining_free_turns": proPurchase.hasProAccess ? -1 : remainingFreeTurns,
            ])
            if !snapshot.ok {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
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
}

enum PhoneControlDestination: String, CaseIterable {
    case nearbyDevice
    case desktopBrowser
}
