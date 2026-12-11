//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Dedicated "遥控" (Remote) tab unifying multi-device remote control (Chrome / Edge, nearby iPad / Mac)
/// and hands-free accessories (AirPods Head Motion, Apple Watch, Headphone Buttons, Volume Keys)
/// in PagePilot's native editorial visual language.
struct RemoteHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @ObservedObject private var browserServer = BrowserRemoteServer.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared
    @ObservedObject private var headphoneRemote = HeadphoneRemoteService.shared
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey) private var volumeKeyEnabled = false
    @AppStorage("pagepilot.remoteHub.guideBannerDismissed") private var guideBannerDismissed = false

    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var activePhoneControlDestination: PhoneControlDestination?
    @State private var showHeadphoneSettings = false
    @State private var showWatchSettings = false
    @State private var showVolumeSettings = false
    @State private var showPaywall = false
    @State private var showSettingsSheet = false
    @State private var showPageTurnGuide = false
    @State private var guideInitialTopic: PageTurnGuideTopic = .watch
    @State private var pendingGuideAction: (() -> Void)?
    @State private var remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(
        hasProAccess: ProPurchaseManager.shared.hasProAccess
    )

    private var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    private var selectedNearbyTarget: PagePilotNearbyTarget? {
        PagePilotNearbySelectionStore.selectedTarget()
    }

    var body: some View {
        VerticalBarAwareReader { hasVerticalBar in
            GeometryReader { proxy in
                let width = proxy.size.width
                let isWide = width >= 720
                let horizontalPadding: CGFloat = isWide ? 28 : 18
                let maxContentWidth: CGFloat = isWide ? 980 : 620
                let bottomClearance: CGFloat = (horizontalSizeClass == .regular || hasVerticalBar) ? 28 : 96

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        hubHeader(showsInlineSettings: !hasVerticalBar)

                        if !guideBannerDismissed {
                            quickGuideBanner
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if isWide {
                            HStack(alignment: .top, spacing: 18) {
                                remoteTargetsSection(stackVertically: true)
                                    .frame(maxWidth: .infinity)
                                handsFreeAccessoriesSection
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            remoteTargetsSection(stackVertically: false)
                            handsFreeAccessoriesSection
                        }

                        if !proPurchase.hasProAccess {
                            trialQuotaCard
                        }

                        Spacer(minLength: bottomClearance)
                    }
                    .frame(maxWidth: maxContentWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 10)
                }
            }
            .toolbar {
                if hasVerticalBar {
                    if #available(iOS 27.0, *) {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button(NSLocalizedString("guide_sheet_title", comment: ""), systemImage: "questionmark") {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                guideInitialTopic = .watch
                                showPageTurnGuide = true
                            }

                            Button(NSLocalizedString("settings_title", comment: ""), systemImage: "gearshape") {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showSettingsSheet = true
                            }
                        }
                        .visibilityPriority(.high)
                    }
                }
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .id(localizationRefreshID)
        .onAppear {
            watchService.activate()
            headphoneRemote.refreshConnectedHeadphoneName()
            remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: proPurchase.hasProAccess)
            PostHogAnalytics.shared.screen("remote_hub")
        }
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .onChange(of: proPurchase.hasProAccess) { _, hasPro in
            remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: hasPro)
        }
        .fullScreenCover(item: $activePhoneControlDestination, onDismiss: {
            remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: proPurchase.hasProAccess)
        }) { dest in
            PhoneControlView(initialDestination: dest)
        }
        .sheet(isPresented: $showHeadphoneSettings) {
            NavigationStack {
                HeadphoneRemoteSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done_button", comment: "")) {
                                showHeadphoneSettings = false
                            }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showWatchSettings) {
            NavigationStack {
                Group {
                    if isPhone {
                        WatchSettingsView()
                    } else {
                        IPadWatchConnectionView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(NSLocalizedString("done_button", comment: "")) {
                            showWatchSettings = false
                        }
                    }
                }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showVolumeSettings) {
            NavigationStack {
                VolumeKeySettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done_button", comment: "")) {
                                showVolumeSettings = false
                            }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "remote_hub_trial_card")
        }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack {
                MeView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            SheetCloseButton { showSettingsSheet = false }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showPageTurnGuide, onDismiss: {
            let action = pendingGuideAction
            pendingGuideAction = nil
            action?()
        }) {
            PageTurnGuideView(
                initialTopic: guideInitialTopic,
                onOpenWatchSettings: {
                    pendingGuideAction = { showWatchSettings = true }
                },
                onOpenHeadphoneSettings: {
                    pendingGuideAction = { showHeadphoneSettings = true }
                },
                onOpenBrowserRemote: isPhone ? {
                    pendingGuideAction = { activePhoneControlDestination = .nearbyDevice }
                } : nil
            )
            .appSheetStyle(.content)
        }
    }

    // MARK: - Editorial Header

    private func hubHeader(showsInlineSettings: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(NSLocalizedString("remote_tab", comment: ""))
                    .font(.system(size: 31, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if showsInlineSettings {
                    HStack(spacing: 8) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            guideInitialTopic = .watch
                            showPageTurnGuide = true
                        } label: {
                            Image(systemName: "questionmark")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(AppColors.primaryText)
                                .frame(width: 34, height: 34)
                                .background(AppColors.cardBackground, in: Circle())
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.07), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(PremiumButtonStyle())
                        .accessibilityLabel(NSLocalizedString("guide_sheet_title", comment: ""))

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showSettingsSheet = true
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppColors.primaryText)
                                .frame(width: 34, height: 34)
                                .background(AppColors.cardBackground, in: Circle())
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.07), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(PremiumButtonStyle())
                        .accessibilityLabel(NSLocalizedString("settings_title", comment: ""))
                    }
                }
            }

            Text(NSLocalizedString("remote_hub_subtitle", comment: ""))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.secondaryText)
                .lineLimit(2)
        }
    }

    // MARK: - Dismissible New-User Quick Guide Banner

    private var quickGuideBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.accentGradient)
                    .frame(width: 40, height: 40)
                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(NSLocalizedString("guide_banner_title", comment: ""))
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                Text(NSLocalizedString("guide_banner_subtitle", comment: ""))
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                guideInitialTopic = .watch
                showPageTurnGuide = true
            } label: {
                Text(NSLocalizedString("guide_banner_cta", comment: ""))
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(AppColors.accentBlue, in: Capsule())
            }
            .buttonStyle(PremiumButtonStyle())

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.22)) {
                    guideBannerDismissed = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppColors.tertiaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NSLocalizedString("close_button", comment: ""))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            LinearGradient(
                colors: [
                    AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.08),
                    AppColors.accentTeal.opacity(colorScheme == .dark ? 0.14 : 0.06),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.28 : 0.16), lineWidth: 0.85)
        )
    }

    // MARK: - Section 1: Remote Targets (Nearby iPad / Mac Reader)

    private func remoteTargetsSection(stackVertically: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(NSLocalizedString("remote_hub_targets_section", comment: ""))
            nearbyDeviceTargetCard
        }
    }

    private var browserTargetCard: some View {
        let connected = browserServer.isConnected
        let subtitle: String = {
            if connected {
                if !browserServer.currentPageTitle.isEmpty {
                    return browserServer.currentPageTitle
                }
                return browserServer.connectedClientName.isEmpty
                    ? NSLocalizedString("browser_remote_ready_title", comment: "")
                    : browserServer.connectedClientName
            }
            return NSLocalizedString("remote_hub_browser_subtitle", comment: "")
        }()

        return targetActionCard(
            icon: "globe",
            tint: AppColors.accentTeal,
            title: NSLocalizedString("remote_hub_browser_title", comment: ""),
            subtitle: subtitle,
            badgeText: connected
                ? "\(Int((browserServer.currentProgress * 100).rounded()))%"
                : nil,
            isConnected: connected
        ) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activePhoneControlDestination = .desktopBrowser
        }
    }

    private var nearbyDeviceTargetCard: some View {
        let isHost = !isPhone
        let connected: Bool = isHost
            ? watchService.peerHostState.connectedPeerCount > 0
            : (selectedNearbyTarget != nil && watchService.isIPadLinkConnected)
        let title = isHost
            ? NSLocalizedString("remote_hub_receive_title", comment: "")
            : NSLocalizedString("remote_hub_ipad_title", comment: "")
        let subtitle: String = {
            if isHost {
                return connected
                    ? NSLocalizedString("remote_hub_receive_connected", comment: "")
                    : NSLocalizedString("remote_hub_receive_subtitle", comment: "")
            }
            if let target = selectedNearbyTarget {
                return target.name
            }
            return NSLocalizedString("remote_hub_ipad_subtitle", comment: "")
        }()

        return targetActionCard(
            icon: isHost ? "ipad.and.iphone" : "ipad.landscape",
            tint: AppColors.accentBlue,
            title: title,
            subtitle: subtitle,
            badgeText: connected ? NSLocalizedString("settings_watch_connected", comment: "") : nil,
            isConnected: connected
        ) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if isHost {
                showWatchSettings = true
            } else {
                activePhoneControlDestination = .nearbyDevice
            }
        }
    }

    private func targetActionCard(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        badgeText: String?,
        isConnected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(tint.opacity(colorScheme == .dark ? 0.20 : 0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: icon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(tint)
                    }

                    Spacer(minLength: 4)

                    if let badgeText {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(AppColors.accentTeal)
                                .frame(width: 6, height: 6)
                            Text(badgeText)
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(AppColors.accentTeal)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            AppColors.accentTeal.opacity(colorScheme == .dark ? 0.18 : 0.10),
                            in: Capsule()
                        )
                    } else {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        isConnected
                            ? tint.opacity(colorScheme == .dark ? 0.42 : 0.32)
                            : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                        lineWidth: isConnected ? 1.2 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 10, y: 4)
        }
        .buttonStyle(PremiumButtonStyle())
    }

    // MARK: - Section 2: Hands-Free Accessories

    private var handsFreeAccessoriesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(NSLocalizedString("remote_hub_accessories_section", comment: ""))

            VStack(spacing: 0) {
                // 1. AirPods Head Motion (direct toggle + tap to configure)
                HStack(spacing: 12) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showHeadphoneSettings = true
                    } label: {
                        accessoryRowLabel(
                            icon: "airpodspro",
                            iconColor: AppColors.accentTeal,
                            title: NSLocalizedString("headphone_motion_enable_toggle", comment: ""),
                            subtitle: NSLocalizedString("remote_hub_airpods_motion_sub", comment: "")
                        )
                    }
                    .buttonStyle(.plain)

                    Toggle("", isOn: $headphoneRemote.isHeadMotionEnabled)
                        .labelsHidden()
                        .tint(AppColors.accentTeal)
                        .accessibilityLabel(NSLocalizedString("headphone_motion_enable_toggle", comment: ""))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                rowDivider

                // 2. Headphone Stem Buttons (direct toggle + tap to configure)
                HStack(spacing: 12) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showHeadphoneSettings = true
                    } label: {
                        accessoryRowLabel(
                            icon: "headphones",
                            iconColor: AppColors.accentBlue,
                            title: NSLocalizedString("headphone_remote_enable_toggle", comment: ""),
                            subtitle: NSLocalizedString("remote_hub_headphone_button_sub", comment: "")
                        )
                    }
                    .buttonStyle(.plain)

                    Toggle("", isOn: $headphoneRemote.isButtonRemoteEnabled)
                        .labelsHidden()
                        .tint(AppColors.accentTeal)
                        .accessibilityLabel(NSLocalizedString("headphone_remote_enable_toggle", comment: ""))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                rowDivider

                // 3. Apple Watch
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showWatchSettings = true
                } label: {
                    HStack(spacing: 12) {
                        accessoryRowLabel(
                            icon: "applewatch",
                            iconColor: Color(uiColor: .label),
                            title: NSLocalizedString("watch_settings_title", comment: ""),
                            subtitle: watchRowSubtitle
                        )
                        if isWatchReady {
                            Text(NSLocalizedString("settings_watch_connected", comment: ""))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppColors.accentTeal)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isPhone {
                    rowDivider

                    // 4. Physical Volume Keys (local reader)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showVolumeSettings = true
                    } label: {
                        HStack(spacing: 12) {
                            accessoryRowLabel(
                                icon: "speaker.wave.2",
                                iconColor: .orange,
                                title: NSLocalizedString("settings_volume_key_turn_page", comment: ""),
                                subtitle: NSLocalizedString("remote_hub_volume_sub", comment: "")
                            )
                            Text(NSLocalizedString(volumeKeyEnabled ? "settings_status_on" : "settings_status_off", comment: ""))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(volumeKeyEnabled ? AppColors.accentTeal : AppColors.tertiaryText)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppColors.tertiaryText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.04), radius: 10, y: 4)
        }
    }

    private var isWatchReady: Bool {
        isPhone
            ? watchService.watchAvailability == .ready
            : watchService.peerHostState.connectedPeerCount > 0
    }

    private var watchRowSubtitle: String {
        if isWatchReady {
            return NSLocalizedString("remote_hub_watch_ready_sub", comment: "")
        }
        return NSLocalizedString("remote_hub_watch_sub", comment: "")
    }

    private func accessoryRowLabel(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(iconColor.opacity(colorScheme == .dark ? 0.20 : 0.11))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 62)
            .opacity(colorScheme == .dark ? 0.35 : 0.6)
    }

    private var trialQuotaCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showPaywall = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(
                    remainingFreeTurns > 0
                        ? String(format: NSLocalizedString("phone_control_free_trial_banner_format", comment: ""), remainingFreeTurns)
                        : NSLocalizedString("phone_control_pro_banner", comment: "")
                )
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppColors.primaryText)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(red: 0.14, green: 0.20, blue: 0.34), Color(red: 0.10, green: 0.18, blue: 0.24)]
                        : [AppColors.accentBlue.opacity(0.08), AppColors.accentTeal.opacity(0.09)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.28 : 0.18), lineWidth: 0.75)
            )
        }
        .buttonStyle(PremiumButtonStyle())
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(AppColors.secondaryText)
            .padding(.leading, 2)
    }
}

extension PhoneControlDestination: Identifiable {
    var id: String { rawValue }
}
