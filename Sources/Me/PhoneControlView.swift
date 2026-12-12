//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Full-screen remote allowing iPhone / iPad to turn pages on a nearby iPad / Mac
/// or a desktop Chrome / Edge browser over same-Wi-Fi LAN.
struct PhoneControlView: View {
    let initialDestination: PhoneControlDestination?
    let preferredPlatform: PagePilotNearbyPlatform?

    init(
        initialDestination: PhoneControlDestination? = nil,
        preferredPlatform: PagePilotNearbyPlatform? = nil
    ) {
        self.initialDestination = initialDestination
        self.preferredPlatform = preferredPlatform
    }

    private enum TrackpadGesturePhase {
        case idle
        case undecided
        case scrolling
        case swiping
    }

    private struct TrackpadRipple: Identifiable {
        let id = UUID()
        let location: CGPoint
        let isNext: Bool
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var switcherNamespace

    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared
    @ObservedObject private var browserServer = BrowserRemoteServer.shared
    @ObservedObject private var headphoneRemote = HeadphoneRemoteService.shared
    @AppStorage("phone_control_destination") private var destinationRawValue: String = PhoneControlDestination.nearbyDevice.rawValue

    @State private var selectedTarget: PagePilotNearbyTarget?
    @State private var remoteBookTitle: String = ""
    @State private var remoteProgress: Double = 0.0
    @State private var remoteReaderReady: Bool = false
    @State private var statusMessage: String?
    @State private var isSending: Bool = false
    @State private var pendingTurnCommands: [PageCommand] = []
    @State private var lastPressedDirection: PageCommand?
    @State private var showDevicePicker: Bool = false
    @State private var showPaywall: Bool = false
    @State private var showHeadphoneSettings: Bool = false
    @State private var showRotatePINAlert: Bool = false
    @State private var paywallSource: String = "phone_control_mode"
    @State private var previousIdleTimerDisabled: Bool = false
    @State private var copiedAddress: Bool = false

    // Unified single-gesture Trackpad state
    @State private var trackpadGesturePhase: TrackpadGesturePhase = .idle
    @State private var isTrackpadScrolling: Bool = false
    @State private var lastTrackpadDragY: CGFloat = 0
    @State private var lastTrackpadSampleTime: Date = .distantPast
    @State private var accumulatedTrackpadDeltaY: Double = 0
    @State private var lastScrollFlushTime: Date = .distantPast
    @State private var hapticTravelAccumulator: CGFloat = 0
    @State private var hasSentScrollInCurrentGesture: Bool = false
    @State private var trackpadScrollDown: Bool = true
    @State private var activeRipples: [TrackpadRipple] = []
    @State private var waitingPulse: Bool = false

    @State private var remainingFreeTurns: Int = RemoteControlTrialQuota.remainingFreeTurns(
        hasProAccess: ProPurchaseManager.shared.hasProAccess
    )

    private var destination: PhoneControlDestination {
        .nearbyDevice
    }

    private var isBrowserMode: Bool {
        false
    }

    private var canControlRemote: Bool {
        proPurchase.hasProAccess || remainingFreeTurns > 0
    }

    private var shouldShowFullProBanner: Bool {
        !proPurchase.hasProAccess && remainingFreeTurns <= 3
    }

    private var shouldShowInlineFreePill: Bool {
        !proPurchase.hasProAccess && remainingFreeTurns > 3
    }

    private var isDarkSurface: Bool {
        colorScheme == .dark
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

            GeometryReader { rootGeo in
                let isRegularWide = horizontalSizeClass == .regular && rootGeo.size.width >= 720
                let isCompactHeight = rootGeo.size.height < 520

                VStack(spacing: isCompactHeight ? 8 : 10) {
                    topBar

                    if isRegularWide {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 10) {
                                activeStatusAndBanners
                                Spacer(minLength: 0)
                                if isBrowserMode && browserServer.isConnected {
                                    browserBottomDock
                                }
                            }
                            .frame(width: min(360, rootGeo.size.width * 0.40))

                            activePad(isCompactHeight: isCompactHeight)
                        }
                        .frame(maxWidth: 960)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: isCompactHeight ? 8 : 10) {
                            activeStatusAndBanners
                            activePad(isCompactHeight: isCompactHeight)
                            if isBrowserMode && browserServer.isConnected {
                                browserBottomDock
                            }
                        }
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isCompactHeight ? 6 : 10)
                .padding(.bottom, isCompactHeight ? 8 : 14)
            }
        }
        .sheet(isPresented: $showDevicePicker, onDismiss: refreshSelectedDeviceAndStatus) {
            NavigationStack {
                NearbyIPadSelectionView(platformFilter: preferredPlatform)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done_button", comment: "")) {
                                showDevicePicker = false
                            }
                        }
                    }
            }
        }
        .sheet(isPresented: $showPaywall, onDismiss: refreshSelectedDeviceAndStatus) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .sheet(isPresented: $showHeadphoneSettings) {
            headphoneSettingsSheet
        }
        .alert(
            NSLocalizedString("browser_remote_rotate_pin_confirm_title", comment: ""),
            isPresented: $showRotatePINAlert
        ) {
            Button(NSLocalizedString("browser_remote_menu_refresh_pin", comment: ""), role: .destructive) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                browserServer.regeneratePIN()
            }
            Button(NSLocalizedString("cancel_button", comment: ""), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("browser_remote_rotate_pin_confirm_message", comment: ""))
        }
        .onAppear {
            if let initialDestination {
                destinationRawValue = initialDestination.rawValue
            }
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            watchService.activate()
            refreshSelectedDeviceAndStatus()
            if isBrowserMode {
                browserServer.start()
            }
            headphoneRemote.phoneControlDestination = destination
            headphoneRemote.isPhoneControlVisible = !isBrowserMode
            PostHogAnalytics.shared.screen("phone_control")
            PostHogAnalytics.shared.capture("phone_control_opened", properties: [
                "destination": destination.rawValue,
                "has_pro": proPurchase.hasProAccess,
                "has_target": isBrowserMode ? browserServer.isConnected : (selectedTarget != nil),
                "headphone_motion_enabled": headphoneRemote.isHeadMotionEnabled,
                "headphone_button_enabled": headphoneRemote.isButtonRemoteEnabled,
                "remaining_free_turns": proPurchase.hasProAccess ? -1 : remainingFreeTurns,
            ])
        }
        .onDisappear {
            resetTrackpadGestureState()
            pendingTurnCommands.removeAll()
            restoreIdleTimerState()
            headphoneRemote.isPhoneControlVisible = false
            // Keep the server alive if a browser is actively connected so Watch keeps flipping.
            if !browserServer.isConnected {
                browserServer.stop()
            }
        }
        .onChange(of: destinationRawValue) { _, _ in
            resetTrackpadGestureState()
            pendingTurnCommands.removeAll()
            headphoneRemote.phoneControlDestination = destination
            headphoneRemote.isPhoneControlVisible = !isBrowserMode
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
            } else {
                resetTrackpadGestureState()
            }
        }
        .onChange(of: browserServer.isConnected) { _, connected in
            if !connected {
                resetTrackpadGestureState()
                pendingTurnCommands.removeAll()
            }
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, connected in
            if connected, !showDevicePicker {
                fetchRemoteStatus()
            }
        }
        .onChange(of: proPurchase.hasProAccess) { _, _ in
            refreshRemainingFreeTurns()
        }
    }

    @ViewBuilder
    private var headphoneSettingsSheet: some View {
        let content = NavigationStack {
            HeadphoneRemoteSettingsView()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(NSLocalizedString("done_button", comment: "")) {
                            showHeadphoneSettings = false
                        }
                    }
                }
        }
        if #available(iOS 18.0, *) {
            content.presentationSizing(.form)
        } else {
            content
        }
    }

    @ViewBuilder
    private var activeStatusAndBanners: some View {
        if isBrowserMode {
            browserStatusHeader
            if let importedTitle = browserServer.lastImportedPageTitle {
                browserImportedBanner(title: importedTitle)
            } else if let actionError = browserServer.lastActionError {
                browserErrorBanner(message: actionError)
            }
        } else {
            statusHeader
        }
        if shouldShowFullProBanner {
            proBanner
        }
    }

    @ViewBuilder
    private func activePad(isCompactHeight: Bool) -> some View {
        if isBrowserMode {
            browserTrackpad(isCompactHeight: isCompactHeight)
        } else {
            remotePad(isCompactHeight: isCompactHeight)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showDevicePicker = true
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(
                            watchService.isIPadLinkConnected
                                ? AppColors.accentTeal
                                : (selectedTarget != nil ? Color.orange : Color.secondary.opacity(0.45))
                        )
                        .frame(width: 7, height: 7)
                    Image(systemName: selectedTarget?.systemImage ?? preferredPlatform?.systemImage ?? "ipad.landscape")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(selectedTarget?.name ?? topBarPlatformTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(chromeSecondaryText)
                }
                .foregroundStyle(chromePrimaryText)
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(chromeSurface, in: Capsule())
                .overlay(Capsule().stroke(chromeBorder, lineWidth: 0.75))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            headphoneQuickMenu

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
                    .overlay(Circle().stroke(chromeBorder, lineWidth: 0.75))
                    .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 6, y: 2)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
    }

    private var headphoneQuickMenu: some View {
        let isActive = headphoneRemote.isAnyHeadphoneModeEnabled
        return Menu {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                headphoneRemote.isHeadMotionEnabled.toggle()
            } label: {
                Label(
                    NSLocalizedString("headphone_motion_menu_toggle", comment: ""),
                    systemImage: headphoneRemote.isHeadMotionEnabled ? "checkmark.circle.fill" : "airpodspro"
                )
            }

            if headphoneRemote.isHeadMotionEnabled {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    headphoneRemote.recenterHeadMotion()
                } label: {
                    Label(
                        NSLocalizedString("headphone_motion_recenter", comment: ""),
                        systemImage: "scope"
                    )
                }
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                headphoneRemote.isButtonRemoteEnabled.toggle()
            } label: {
                Label(
                    NSLocalizedString("headphone_button_menu_toggle", comment: ""),
                    systemImage: headphoneRemote.isButtonRemoteEnabled ? "checkmark.circle.fill" : "headphones"
                )
            }

            Divider()

            Button {
                showHeadphoneSettings = true
            } label: {
                Label(
                    NSLocalizedString("headphone_remote_menu_settings", comment: ""),
                    systemImage: "slider.horizontal.3"
                )
            }
        } label: {
            Image(systemName: headphoneRemote.isHeadMotionEnabled ? "airpodspro" : (isActive ? "headphones.circle.fill" : "headphones"))
                .font(.system(size: isActive ? 17 : 15, weight: .semibold))
                .foregroundStyle(isActive ? AppColors.accentTeal : chromePrimaryText)
                .frame(width: 38, height: 38)
                .background(
                    isActive
                        ? AppColors.accentTeal.opacity(isDarkSurface ? 0.18 : 0.11)
                        : chromeSurface,
                    in: Circle()
                )
                .overlay(
                    Circle().stroke(
                        isActive ? AppColors.accentTeal.opacity(0.45) : chromeBorder,
                        lineWidth: isActive ? 1 : 0.75
                    )
                )
                .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 6, y: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .accessibilityLabel(NSLocalizedString("headphone_remote_title", comment: ""))
    }

    private var destinationSwitcher: some View {
        HStack(spacing: 3) {
            destinationPill(
                .nearbyDevice,
                icon: "ipad.landscape",
                title: NSLocalizedString("phone_control_mode_device_short", comment: ""),
                dotColor: nearbyStatusDotColor
            )
            destinationPill(
                .desktopBrowser,
                icon: "globe",
                title: NSLocalizedString("phone_control_mode_browser_short", comment: ""),
                dotColor: browserStatusDotColor
            )
        }
        .padding(3)
        .background(chromeSurface, in: Capsule())
        .overlay(Capsule().stroke(chromeBorder, lineWidth: 0.75))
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
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                destinationRawValue = item.rawValue
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isSelected ? chromePrimaryText : chromeSecondaryText)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background {
                if isSelected {
                    Capsule()
                        .fill(isDarkSurface ? Color.white.opacity(0.14) : AppColors.accentBlue.opacity(0.12))
                        .matchedGeometryEffect(id: "destinationPill", in: switcherNamespace)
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

    private var inlineFreeQuotaPill: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            paywallSource = "phone_control_inline_pill"
            showPaywall = true
        } label: {
            Text(String(format: NSLocalizedString("browser_remote_free_pill_format", comment: ""), remainingFreeTurns))
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(AppColors.accentBlue)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(AppColors.accentBlue.opacity(isDarkSurface ? 0.18 : 0.10), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Book Status Header (iPad / Mac Mode)

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let target = selectedTarget {
                HStack(alignment: .center, spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showDevicePicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: target.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppColors.accentBlue)
                            Text(target.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(chromeSecondaryText)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(chromeSecondaryText)
                        }
                    }
                    .buttonStyle(.plain)

                    if shouldShowInlineFreePill {
                        inlineFreeQuotaPill
                    }

                    Spacer(minLength: 4)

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
                    progressBar(progress: remoteProgress)
                } else if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(chromeSecondaryText)
                        .lineLimit(2)
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(headerTitle)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppColors.primaryText)
                                .lineLimit(1)
                            if shouldShowInlineFreePill {
                                inlineFreeQuotaPill
                            }
                        }
                        if let statusMessage {
                            Text(statusMessage)
                                .font(.system(size: 12.5))
                                .foregroundStyle(chromeSecondaryText)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 4)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showDevicePicker = true
                    } label: {
                        Text(chooseDeviceCTATitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(AppColors.accentBlue, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(chromeBorder, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 10, y: 4)
    }

    // MARK: - Layer 1: Compact Browser Status Card

    private var browserStatusHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            if browserServer.isConnected {
                HStack(alignment: .center, spacing: 6) {
                    Circle()
                        .fill(AppColors.accentTeal)
                        .frame(width: 8, height: 8)
                    Text(browserServer.connectedClientName.isEmpty
                         ? NSLocalizedString("browser_remote_connected_default", comment: "")
                         : browserServer.connectedClientName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(chromeSecondaryText)
                        .lineLimit(1)

                    if shouldShowInlineFreePill {
                        inlineFreeQuotaPill
                    }

                    Spacer(minLength: 4)

                    Text("\(Int((browserServer.currentProgress * 100).rounded()))%")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppColors.accentTeal)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.2), value: browserServer.currentProgress)

                    browserOverflowMenu
                }

                Text(browserDisplayedTitle)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: browserDisplayedTitle)

                progressBar(progress: browserServer.currentProgress)
            } else {
                HStack(spacing: 8) {
                    ZStack {
                        if browserServer.isListening && !reduceMotion {
                            Circle()
                                .fill(Color.orange.opacity(0.28))
                                .frame(width: 14, height: 14)
                                .scaleEffect(waitingPulse ? 1.45 : 0.75)
                                .opacity(waitingPulse ? 0.0 : 0.85)
                                .onAppear {
                                    withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                                        waitingPulse = true
                                    }
                                }
                                .onDisappear {
                                    waitingPulse = false
                                }
                        }
                        Circle()
                            .fill(browserServer.isListening ? Color.orange : Color.gray)
                            .frame(width: 8, height: 8)
                    }
                    .frame(width: 14, height: 14)
                    Text(NSLocalizedString("browser_remote_waiting_title", comment: ""))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if shouldShowInlineFreePill {
                        inlineFreeQuotaPill
                    }
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        browserServer.regeneratePIN()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(chromeSecondaryText)
                            .frame(width: 30, height: 30)
                            .background(Color.primary.opacity(isDarkSurface ? 0.08 : 0.05), in: Circle())
                            .frame(width: 40, height: 36)
                            .contentShape(Rectangle())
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
                        VStack(alignment: .leading, spacing: 3) {
                            Text(NSLocalizedString("browser_remote_address_label", comment: ""))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(chromeSecondaryText)
                            HStack(spacing: 6) {
                                Text(browserServer.connectionAddressDisplay.isEmpty ? "…" : browserServer.connectionAddressDisplay)
                                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(AppColors.primaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                                Image(systemName: copiedAddress ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(copiedAddress ? AppColors.accentTeal : AppColors.accentBlue)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.primary.opacity(isDarkSurface ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(NSLocalizedString("browser_remote_pin_label", comment: ""))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(chromeSecondaryText)
                        Text(browserServer.pairingPIN)
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .foregroundStyle(AppColors.accentTeal)
                            .tracking(3)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(AppColors.accentTeal.opacity(isDarkSurface ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Text(NSLocalizedString("browser_remote_setup_hint", comment: ""))
                    .font(.system(size: 12))
                    .foregroundStyle(chromeSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(chromeBorder, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 10, y: 4)
    }

    private var browserOverflowMenu: some View {
        Menu {
            Menu(NSLocalizedString("browser_remote_menu_flip_mode", comment: "")) {
                ForEach(BrowserRemoteFlipMode.allCases, id: \.self) { mode in
                    Button {
                        triggerBrowserAction(.setMode, params: ["mode": mode.rawValue])
                    } label: {
                        if browserServer.currentFlipMode == mode.rawValue {
                            Label(flipModeLabel(mode), systemImage: "checkmark")
                        } else {
                            Text(flipModeLabel(mode))
                        }
                    }
                }
            }

            if browserServer.currentFlipMode != BrowserRemoteFlipMode.keys.rawValue {
                let isHalf = browserServer.currentScrollRatio < 0.65
                Menu(NSLocalizedString("browser_remote_menu_scroll_step", comment: "")) {
                    Button {
                        triggerBrowserAction(.setMode, params: ["scrollRatio": 0.85])
                    } label: {
                        if !isHalf {
                            Label(NSLocalizedString("browser_remote_step_full", comment: ""), systemImage: "checkmark")
                        } else {
                            Text(NSLocalizedString("browser_remote_step_full", comment: ""))
                        }
                    }
                    Button {
                        triggerBrowserAction(.setMode, params: ["scrollRatio": 0.45])
                    } label: {
                        if isHalf {
                            Label(NSLocalizedString("browser_remote_step_half", comment: ""), systemImage: "checkmark")
                        } else {
                            Text(NSLocalizedString("browser_remote_step_half", comment: ""))
                        }
                    }
                }
            }

            Button {
                triggerBrowserAction(.scrollTop)
            } label: {
                Label(NSLocalizedString("browser_remote_action_top", comment: ""), systemImage: "arrow.up.to.line")
            }

            Divider()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                browserServer.disconnectCurrentClient()
            } label: {
                Label(NSLocalizedString("browser_remote_menu_disconnect", comment: ""), systemImage: "eject")
            }

            Button(role: .destructive) {
                showRotatePINAlert = true
            } label: {
                Label(NSLocalizedString("browser_remote_menu_refresh_pin", comment: ""), systemImage: "key.horizontal")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(chromeSecondaryText)
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(NSLocalizedString("browser_remote_menu_more", comment: ""))
    }

    private func progressBar(progress: Double) -> some View {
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
                    .frame(width: max(6, geo.size.width * min(1, max(0, progress))))
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: progress)
            }
        }
        .frame(height: 4)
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
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AppColors.accentTeal.opacity(isDarkSurface ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AppColors.accentTeal.opacity(0.32), lineWidth: 0.75))
    }

    private func browserErrorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                browserServer.clearLastImportedPageTitle()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(chromeSecondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(isDarkSurface ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.orange.opacity(0.32), lineWidth: 0.75))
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

    // MARK: - Layer 2: Giant Unified Tactile Trackpad (Single Gesture + Inline Overlays)

    private func browserTrackpad(isCompactHeight: Bool) -> some View {
        GeometryReader { geo in
            let minHeight: CGFloat = isCompactHeight ? 140 : 210
            let totalHeight = max(minHeight, geo.size.height)
            let prevHeight = totalHeight * 0.30
            let nextHeight = totalHeight * 0.70
            let isPrevHighlighted = lastPressedDirection == .prev
            let isNextHighlighted = lastPressedDirection == .next

            ZStack {
                VStack(spacing: 0) {
                    // Prev zone (top 30%)
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .semibold))
                            .offset(x: isPrevHighlighted ? -3 : 0)
                        Text(NSLocalizedString("nearby_ipad_prev", comment: ""))
                            .font(.system(size: 16.5, weight: .semibold))
                    }
                    .foregroundStyle(isPrevHighlighted ? AppColors.accentTeal : prevButtonAccentColor)
                    .scaleEffect(isPrevHighlighted ? 0.96 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isPrevHighlighted)
                    .frame(maxWidth: .infinity)
                    .frame(height: prevHeight)
                    .background(
                        isPrevHighlighted
                            ? AppColors.accentTeal.opacity(isDarkSurface ? 0.14 : 0.08)
                            : Color.clear
                    )

                    Divider()
                        .overlay(chromeBorder)
                        .padding(.horizontal, 26)

                    // Next zone (bottom 70%)
                    VStack(spacing: 10) {
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: isCompactHeight ? 30 : 40, weight: .semibold))
                            .offset(x: isNextHighlighted ? 4 : 0)
                        Text(NSLocalizedString("nearby_ipad_next", comment: ""))
                            .font(.system(size: isCompactHeight ? 18 : 21, weight: .semibold))
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.and.down")
                                .font(.system(size: 11, weight: .semibold))
                            Text(NSLocalizedString("browser_remote_trackpad_hint", comment: ""))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(chromeSecondaryText)
                        .padding(.top, 2)
                        Spacer(minLength: 8)
                    }
                    .foregroundStyle(isNextHighlighted ? AppColors.accentTeal : nextButtonAccentColor)
                    .scaleEffect(isNextHighlighted ? 0.97 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isNextHighlighted)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(90, nextHeight - 1))
                }
                .background {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(nextButtonFillColor)
                        .overlay {
                            if !isDarkSurface {
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                AppColors.accentBlue.opacity(isTrackpadScrolling ? 0.13 : 0.05),
                                                AppColors.accentTeal.opacity(isTrackpadScrolling ? 0.15 : 0.08),
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                            }
                        }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(
                            isTrackpadScrolling || lastPressedDirection != nil
                                ? AppColors.accentTeal
                                : nextButtonBorderColor,
                            lineWidth: isTrackpadScrolling || lastPressedDirection != nil ? 2 : 1
                        )
                )
                .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.05), radius: 12, y: 5)
                .opacity(browserServer.isConnected ? 1.0 : 0.48)
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            handleUnifiedTrackpadChanged(value)
                        }
                        .onEnded { value in
                            handleUnifiedTrackpadEnded(value, totalHeight: totalHeight)
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("browser_remote_trackpad")
                .accessibilityLabel(NSLocalizedString("browser_remote_trackpad_a11y_label", comment: ""))
                .accessibilityHint(NSLocalizedString("browser_remote_trackpad_hint", comment: ""))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment:
                        trigger(.next, inputMethod: .tap)
                    case .decrement:
                        trigger(.prev, inputMethod: .tap)
                    @unknown default:
                        break
                    }
                }
                .accessibilityAction(named: NSLocalizedString("nearby_ipad_next", comment: "")) {
                    trigger(.next, inputMethod: .tap)
                }
                .accessibilityAction(named: NSLocalizedString("nearby_ipad_prev", comment: "")) {
                    trigger(.prev, inputMethod: .tap)
                }

                // Tactile touch ripples radiating from exact finger tap point
                if !reduceMotion {
                    ZStack {
                        ForEach(activeRipples) { ripple in
                            TrackpadRippleRing(
                                tint: ripple.isNext ? AppColors.accentTeal : AppColors.accentBlue
                            )
                            .position(ripple.location)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .allowsHitTesting(false)
                }

                // Fine-scroll live pill
                if isTrackpadScrolling {
                    HStack(spacing: 6) {
                        Image(systemName: trackpadScrollDown ? "arrow.down" : "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                        Text(String(
                            format: NSLocalizedString("browser_remote_fine_scrolling_format", comment: ""),
                            Int((browserServer.currentProgress * 100).rounded())
                        ))
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.76), in: Capsule())
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .allowsHitTesting(false)
                }

                // Inline floating Auto-Scroll control pill (zero layout jump)
                if browserServer.isConnected && browserServer.autoScrollSpeed > 0 {
                    VStack {
                        Spacer()
                        inlineAutoScrollOverlay
                            .padding(.bottom, 14)
                            .padding(.horizontal, 14)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private var inlineAutoScrollOverlay: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppColors.accentTeal)
            Text(NSLocalizedString("browser_remote_auto_scroll_running", comment: ""))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            ForEach([1, 2, 3], id: \.self) { level in
                let selected = browserServer.autoScrollSpeed == level
                Button {
                    triggerBrowserAction(.autoScroll, params: ["speed": level])
                } label: {
                    Text("\(level)×")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(selected ? .white : chromeSecondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            selected ? AppColors.accentTeal : Color.primary.opacity(isDarkSurface ? 0.12 : 0.07),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

            Button {
                triggerBrowserAction(.autoScroll, params: ["speed": 0])
            } label: {
                Text(NSLocalizedString("browser_remote_action_stop", comment: ""))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(chromePrimaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(isDarkSurface ? 0.14 : 0.08), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(AppColors.accentTeal.opacity(0.35), lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
    }

    // MARK: - Layer 3: 5-Slot Thumb-Zone Bottom Dock

    private var browserBottomDock: some View {
        HStack(spacing: 6) {
            // 1. Back
            dockIconButton(
                icon: "chevron.backward",
                label: NSLocalizedString("browser_remote_action_back", comment: ""),
                isActive: false
            ) {
                triggerBrowserAction(.historyBack)
            }

            // 2. Combined Tab Stepper: ‹ 2/5 ›
            HStack(spacing: 0) {
                Button {
                    triggerBrowserAction(.tabPrev)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(chromePrimaryText)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("browser_remote_action_prev_tab", comment: ""))

                Text(tabStepperLabel)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(chromeSecondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(minWidth: 26)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.18), value: tabStepperLabel)

                Button {
                    triggerBrowserAction(.tabNext)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(chromePrimaryText)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("browser_remote_action_next_tab", comment: ""))
            }
            .padding(.horizontal, 2)
            .background(Color.primary.opacity(isDarkSurface ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // 3. Combined Zoom Stepper: − 100% +
            HStack(spacing: 0) {
                Button {
                    triggerBrowserAction(.zoomOut)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(chromePrimaryText)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("browser_remote_action_zoom_out", comment: ""))

                Button {
                    triggerBrowserAction(.zoomReset)
                } label: {
                    Text("\(Int((browserServer.currentZoom * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(abs(browserServer.currentZoom - 1.0) > 0.02 ? AppColors.accentBlue : chromeSecondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(minWidth: 34, minHeight: 44)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.18), value: browserServer.currentZoom)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("browser_remote_zoom_reset", comment: ""))

                Button {
                    triggerBrowserAction(.zoomIn)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(chromePrimaryText)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("browser_remote_action_zoom_in", comment: ""))
            }
            .padding(.horizontal, 2)
            .background(Color.primary.opacity(isDarkSurface ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // 4. Auto-Scroll toggle (teal only when active)
            dockIconButton(
                icon: browserServer.autoScrollSpeed > 0 ? "pause.circle.fill" : "play.circle",
                label: NSLocalizedString("browser_remote_action_auto_scroll", comment: ""),
                isActive: browserServer.autoScrollSpeed > 0
            ) {
                let nextSpeed = browserServer.autoScrollSpeed > 0 ? 0 : 1
                if nextSpeed > 0 {
                    refreshRemainingFreeTurns()
                    guard canControlRemote else {
                        paywallSource = "phone_control_auto_scroll"
                        showPaywall = true
                        return
                    }
                }
                triggerBrowserAction(.autoScroll, params: ["speed": nextSpeed])
            }

            // 5. Save to Shelf (neutral chrome icon button matching siblings)
            Button {
                guard !browserServer.isPullingPage else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                browserServer.requestCurrentPageFromBrowser()
            } label: {
                VStack(spacing: 3) {
                    if browserServer.isPullingPage {
                        ProgressView()
                            .scaleEffect(0.75)
                            .frame(height: 17)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 15.5, weight: .semibold))
                            .frame(height: 17)
                    }
                    Text(NSLocalizedString("browser_remote_action_save_shelf", comment: ""))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(chromePrimaryText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("browser_remote_action_save_shelf", comment: ""))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(chromeBorder, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(isDarkSurface ? 0 : 0.04), radius: 8, y: 3)
    }

    private var tabStepperLabel: String {
        if browserServer.currentTabCount > 0 && browserServer.currentTabIndex > 0 {
            return "\(browserServer.currentTabIndex)/\(browserServer.currentTabCount)"
        }
        return NSLocalizedString("browser_remote_action_tabs", comment: "")
    }

    private func dockIconButton(
        icon: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .semibold))
                    .frame(height: 17)
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(isActive ? AppColors.accentTeal : chromePrimaryText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppColors.accentTeal.opacity(isDarkSurface ? 0.18 : 0.11))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func flipModeLabel(_ mode: BrowserRemoteFlipMode) -> String {
        switch mode {
        case .auto: return NSLocalizedString("browser_remote_flip_auto", comment: "")
        case .scroll: return NSLocalizedString("browser_remote_flip_scroll", comment: "")
        case .keys: return NSLocalizedString("browser_remote_flip_keys", comment: "")
        }
    }

    // MARK: - Unified Trackpad Gesture Handling

    private func handleUnifiedTrackpadChanged(_ value: DragGesture.Value) {
        let dx = abs(value.translation.width)
        let dy = abs(value.translation.height)

        if trackpadGesturePhase == .idle {
            trackpadGesturePhase = .undecided
            lastTrackpadDragY = value.translation.height
            lastTrackpadSampleTime = value.time
            accumulatedTrackpadDeltaY = 0
            hapticTravelAccumulator = 0
            hasSentScrollInCurrentGesture = false
        }

        switch trackpadGesturePhase {
        case .idle:
            break
        case .undecided:
            if dy > 12 && dy > dx {
                guard browserServer.isConnected else { return }
                refreshRemainingFreeTurns()
                guard canControlRemote else {
                    trackpadGesturePhase = .swiping
                    paywallSource = "phone_control_fine_scroll"
                    showPaywall = true
                    return
                }
                trackpadGesturePhase = .scrolling
                lastTrackpadDragY = value.translation.height
                lastTrackpadSampleTime = value.time
                withAnimation(.easeOut(duration: 0.14)) {
                    isTrackpadScrolling = true
                }
            } else if dx > 28 && dx > dy {
                trackpadGesturePhase = .swiping
            }
        case .scrolling:
            guard browserServer.isConnected, canControlRemote else { return }
            let stepPt = value.translation.height - lastTrackpadDragY
            let dt = max(0.004, value.time.timeIntervalSince(lastTrackpadSampleTime))
            lastTrackpadDragY = value.translation.height
            lastTrackpadSampleTime = value.time

            // Velocity-accelerated natural scrolling: gentle moves stay pixel-accurate, brisk flicks glide further.
            let velocityPtsPerSec = abs(Double(stepPt)) / dt
            let gain = 1.5 + min(2.4, velocityPtsPerSec / 700.0)
            let pixelDelta = Double(-stepPt) * gain
            guard abs(pixelDelta) >= 0.5 else { return }

            trackpadScrollDown = pixelDelta > 0
            accumulatedTrackpadDeltaY += pixelDelta
            hapticTravelAccumulator += abs(stepPt)

            if hapticTravelAccumulator >= 52 {
                UISelectionFeedbackGenerator().selectionChanged()
                hapticTravelAccumulator = 0
            }

            let now = Date()
            if now.timeIntervalSince(lastScrollFlushTime) >= 0.032 || abs(accumulatedTrackpadDeltaY) >= 24 {
                browserServer.sendScrollDelta(accumulatedTrackpadDeltaY, smooth: false, source: "iphone")
                hasSentScrollInCurrentGesture = true
                accumulatedTrackpadDeltaY = 0
                lastScrollFlushTime = now
            }
        case .swiping:
            break
        }
    }

    private func handleUnifiedTrackpadEnded(_ value: DragGesture.Value, totalHeight: CGFloat) {
        let phase = trackpadGesturePhase
        defer { resetTrackpadGestureState() }

        switch phase {
        case .scrolling:
            if abs(accumulatedTrackpadDeltaY) >= 1 {
                browserServer.sendScrollDelta(accumulatedTrackpadDeltaY, smooth: false, source: "iphone")
                hasSentScrollInCurrentGesture = true
                accumulatedTrackpadDeltaY = 0
            }
            let predictedResidual = value.predictedEndTranslation.height - value.translation.height
            if abs(predictedResidual) > 50 {
                let coastPx = min(720, max(-720, Double(-predictedResidual) * 0.72))
                browserServer.sendScrollDelta(coastPx, smooth: true, source: "iphone")
                hasSentScrollInCurrentGesture = true
            }
            if hasSentScrollInCurrentGesture && !proPurchase.hasProAccess {
                RemoteControlTrialQuota.recordSuccessfulFreeTurn(hasProAccess: false)
                refreshRemainingFreeTurns()
            }

        case .swiping:
            if value.translation.width < -44 {
                trigger(.next, inputMethod: .swipe)
            } else if value.translation.width > 44 {
                trigger(.prev, inputMethod: .swipe)
            }

        case .undecided, .idle:
            let distance = hypot(value.translation.width, value.translation.height)
            if distance < 12 {
                let command: PageCommand = value.startLocation.y < totalHeight * 0.30 ? .prev : .next
                spawnTrackpadRipple(at: value.startLocation, isNext: command == .next)
                trigger(command, inputMethod: .tap)
            }
        }
    }

    private func spawnTrackpadRipple(at location: CGPoint, isNext: Bool) {
        guard !reduceMotion else { return }
        let ripple = TrackpadRipple(location: location, isNext: isNext)
        activeRipples.append(ripple)
        if activeRipples.count > 4 {
            activeRipples.removeFirst()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            activeRipples.removeAll { $0.id == ripple.id }
        }
    }

    private var trackpadHeadMotionStrip: some View {
        let activeDeg = headphoneRemote.headMotionAxis == .yawTurn
            ? -headphoneRemote.liveHeadYawDegrees
            : -headphoneRemote.liveHeadPitchDegrees
        let displayDeg = abs(activeDeg) < 0.5 ? 0.0 : activeDeg
        let thresholdDeg = headphoneRemote.headMotionSensitivity.thresholdRadians * 180.0 / .pi
        let normalized = max(-1.0, min(1.0, activeDeg / max(1.0, thresholdDeg * 1.4)))
        let isNearTrigger = abs(activeDeg) >= thresholdDeg * 0.85

        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "airpodspro")
                    .font(.system(size: 11, weight: .semibold))
                Text(NSLocalizedString("headphone_motion_active_badge", comment: ""))
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(AppColors.accentTeal)

            GeometryReader { barGeo in
                let w = barGeo.size.width
                let center = w * 0.5
                let dotX = center + CGFloat(normalized) * (w * 0.42)
                let tickOffset = CGFloat(1.0 / 1.4) * (w * 0.42)

                ZStack {
                    Capsule()
                        .fill(Color.primary.opacity(isDarkSurface ? 0.14 : 0.08))
                        .frame(height: 3)

                    Rectangle()
                        .fill(AppColors.accentTeal.opacity(0.45))
                        .frame(width: 1.5, height: 8)
                        .position(x: center - tickOffset, y: barGeo.size.height / 2)
                    Rectangle()
                        .fill(AppColors.accentTeal.opacity(0.45))
                        .frame(width: 1.5, height: 8)
                        .position(x: center + tickOffset, y: barGeo.size.height / 2)
                    Rectangle()
                        .fill(chromeSecondaryText.opacity(0.35))
                        .frame(width: 1, height: 7)
                        .position(x: center, y: barGeo.size.height / 2)

                    Circle()
                        .fill(isNearTrigger ? AppColors.accentTeal : AppColors.accentBlue)
                        .frame(width: 7, height: 7)
                        .shadow(color: AppColors.accentTeal.opacity(isNearTrigger ? 0.6 : 0.2), radius: 4)
                        .position(x: dotX, y: barGeo.size.height / 2)
                        .animation(.easeOut(duration: 0.08), value: dotX)
                }
            }
            .frame(height: 12)

            Text(displayDeg == 0 ? "0°" : String(format: "%+.0f°", displayDeg))
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(isNearTrigger ? AppColors.accentTeal : chromeSecondaryText)
                .frame(minWidth: 26, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            AppColors.accentTeal.opacity(isDarkSurface ? 0.14 : 0.08),
            in: Capsule()
        )
        .overlay(Capsule().stroke(AppColors.accentTeal.opacity(0.22), lineWidth: 0.6))
    }

    private func resetTrackpadGestureState() {
        trackpadGesturePhase = .idle
        accumulatedTrackpadDeltaY = 0
        hapticTravelAccumulator = 0
        hasSentScrollInCurrentGesture = false
        if isTrackpadScrolling {
            withAnimation(.easeOut(duration: 0.14)) {
                isTrackpadScrolling = false
            }
        }
    }

    private func triggerBrowserAction(_ action: BrowserRemoteAction, params: [String: Any] = [:]) {
        guard browserServer.isConnected else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        browserServer.sendAction(action, params: params, source: "iphone")
        PostHogAnalytics.shared.capture("browser_remote_action", properties: [
            "action": action.rawValue,
        ])
    }

    // MARK: - Pro Gate Banner (Shown only when <= 3 free turns left)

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
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.92) : AppColors.primaryText)
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(chromeSecondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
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

    // MARK: - Blind-Tap Remote Pad (iPad / Mac Mode)

    private func remotePad(isCompactHeight: Bool) -> some View {
        GeometryReader { geo in
            let spacing: CGFloat = isCompactHeight ? 10 : 14
            let motionStripReserve: CGFloat = headphoneRemote.isHeadMotionEnabled ? (34 + spacing) : 0
            let available = max(88, geo.size.height - spacing - motionStripReserve)
            let prevHeight = available * 0.34
            let nextHeight = available * 0.66

            VStack(spacing: spacing) {
                if headphoneRemote.isHeadMotionEnabled {
                    Button {
                        showHeadphoneSettings = true
                    } label: {
                        trackpadHeadMotionStrip
                    }
                    .buttonStyle(.plain)
                }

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

    // MARK: - Actions (with FIFO 3-Item Command Queue + Distinct Next/Prev Haptics)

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
            guard browserServer.isConnected else {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                browserServer.start()
                return
            }
        } else {
            guard selectedTarget != nil else {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showDevicePicker = true
                return
            }
        }

        playDistinctTurnHaptic(for: command)
        flashPressedDirection(command)

        if isSending {
            if pendingTurnCommands.count < 3 {
                pendingTurnCommands.append(command)
            }
            return
        }

        dispatchTurn(command, inputMethod: inputMethod)
    }

    private func dispatchTurn(_ command: PageCommand, inputMethod: PhoneControlInputMethod) {
        if isBrowserMode {
            dispatchBrowserTurn(command, inputMethod: inputMethod)
        } else {
            dispatchNearbyTurn(command, inputMethod: inputMethod)
        }
    }

    private func drainNextQueuedTurn() {
        guard !pendingTurnCommands.isEmpty else { return }
        refreshRemainingFreeTurns()
        guard canControlRemote else {
            pendingTurnCommands.removeAll()
            return
        }
        let nextCommand = pendingTurnCommands.removeFirst()
        dispatchTurn(nextCommand, inputMethod: .tap)
    }

    private func dispatchNearbyTurn(_ command: PageCommand, inputMethod: PhoneControlInputMethod) {
        isSending = true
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
                pendingTurnCommands.removeAll()
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                if snapshot.errorCode == WatchPageTurnErrorCode.proRequired && !proPurchase.hasProAccess {
                    paywallSource = "phone_control_trial_exhausted"
                    showPaywall = true
                }
            } else {
                drainNextQueuedTurn()
            }
        }
    }

    private func dispatchBrowserTurn(_ command: PageCommand, inputMethod: PhoneControlInputMethod) {
        isSending = true
        let wasFreeTrialTurn = !proPurchase.hasProAccess
        browserServer.sendTurnCommand(command, source: "iphone") { snapshot in
            isSending = false
            if snapshot.ok && snapshot.didTurnPage {
                RemoteControlTrialQuota.recordSuccessfulFreeTurn(hasProAccess: proPurchase.hasProAccess)
            }
            refreshRemainingFreeTurns()
            PostHogAnalytics.shared.capture("browser_remote_page_turn", properties: [
                "direction": command.rawValue,
                "input_method": inputMethod.rawValue,
                "source": "iphone",
                "ok": snapshot.ok,
                "did_turn_page": snapshot.didTurnPage,
                "is_free_trial_turn": wasFreeTrialTurn,
                "remaining_free_turns": proPurchase.hasProAccess ? -1 : remainingFreeTurns,
            ])
            if !snapshot.ok {
                pendingTurnCommands.removeAll()
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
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

    private func refreshRemainingFreeTurns() {
        remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: proPurchase.hasProAccess)
    }

    private var topBarPlatformTitle: String {
        switch preferredPlatform {
        case .iPad:
            return NSLocalizedString("remote_hub_ipad_entry_title", comment: "")
        case .mac:
            return NSLocalizedString("remote_hub_mac_entry_title", comment: "")
        case nil:
            return NSLocalizedString("remote_hub_ipad_title", comment: "")
        }
    }

    private var chooseDeviceCTATitle: String {
        switch preferredPlatform {
        case .iPad:
            return NSLocalizedString("nearby_choose_ipad_cta", comment: "")
        case .mac:
            return NSLocalizedString("nearby_choose_mac_cta", comment: "")
        case nil:
            return NSLocalizedString("nearby_ipad_choose", comment: "")
        }
    }

    private func refreshSelectedDeviceAndStatus() {
        refreshRemainingFreeTurns()
        let storedTarget = PagePilotNearbySelectionStore.selectedTarget()
        selectedTarget = storedTarget?.matches(preferredPlatform) == true ? storedTarget : nil
        watchService.prepareIPadRelay()
        if selectedTarget == nil {
            remoteBookTitle = ""
            remoteProgress = 0
            remoteReaderReady = false
            switch preferredPlatform {
            case .iPad:
                statusMessage = NSLocalizedString("phone_control_no_ipad_subtitle", comment: "")
            case .mac:
                statusMessage = NSLocalizedString("phone_control_no_mac_subtitle", comment: "")
            case nil:
                statusMessage = NSLocalizedString("phone_control_no_device_subtitle", comment: "")
            }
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

/// Tactile ripple ring radiating smoothly from finger tap coordinates on the browser trackpad.
private struct TrackpadRippleRing: View {
    let tint: Color
    @State private var expanded = false

    var body: some View {
        Circle()
            .stroke(tint.opacity(expanded ? 0 : 0.48), lineWidth: expanded ? 1 : 2.5)
            .background(Circle().fill(tint.opacity(expanded ? 0 : 0.12)))
            .frame(width: 24, height: 24)
            .scaleEffect(expanded ? 4.4 : 0.55)
            .onAppear {
                withAnimation(.easeOut(duration: 0.44)) {
                    expanded = true
                }
            }
    }
}
