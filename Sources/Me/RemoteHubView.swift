//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Dedicated "遥控" (Remote) tab — Concept B modular spatial dashboard:
/// 1. Full-width Hero Card: Nearby iPad / Mac Remote with vector device ecosystem illustration & blue CTA pill
/// 2. 2-Column Wearable Bento: AirPods Head Motion (live toggle + teal active border) & Apple Watch Page Turn
/// 3. Compact "Quick Buttons" grouped card: Headphone Stem Buttons + Volume Keys
/// 4. Soft-tinted 30s Quick Guide bar
struct RemoteHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @ObservedObject private var watchService = WatchPageTurnService.shared
    @ObservedObject private var headphoneRemote = HeadphoneRemoteService.shared
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey) private var volumeKeyEnabled = false

    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var activeRemoteLaunch: RemoteLaunchTarget?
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
                let maxContentWidth: CGFloat = isWide ? 820 : 620
                let bottomClearance: CGFloat = (horizontalSizeClass == .regular || hasVerticalBar) ? 28 : 96

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        hubHeader(showsInlineSettings: !hasVerticalBar)

                        // Tier 1: Full-Width Nearby iPad / Mac Hero Card
                        nearbyHeroCard

                        // Tier 2: 2-Column Wearable Bento (AirPods + Apple Watch)
                        wearablesBentoRow

                        // Tier 3: Quick Buttons Grouped Card
                        quickButtonsSection

                        // Tier 4: Soft-Tinted 30s Quick Guide Bar
                        quickGuideBar

                        // Non-Pro Free Trial Strip (completely hidden for Pro users)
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
        .fullScreenCover(item: $activeRemoteLaunch, onDismiss: {
            remainingFreeTurns = RemoteControlTrialQuota.remainingFreeTurns(hasProAccess: proPurchase.hasProAccess)
        }) { launch in
            PhoneControlView(
                initialDestination: launch.destination,
                preferredPlatform: launch.platform
            )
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
                    pendingGuideAction = { activeRemoteLaunch = RemoteLaunchTarget(destination: .nearbyDevice, platform: .iPad) }
                } : nil
            )
            .appSheetStyle(.content)
        }
    }

    // MARK: - Editorial Header

    private func hubHeader(showsInlineSettings: Bool) -> some View {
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
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.04), radius: 6, y: 2)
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
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.04), radius: 6, y: 2)
                    }
                    .buttonStyle(PremiumButtonStyle())
                    .accessibilityLabel(NSLocalizedString("settings_title", comment: ""))
                }
            }
        }
    }

    // MARK: - Tier 1: Nearby iPad & Mac Hero Card (Split Clean Entries)

    private var nearbyHeroCard: some View {
        let isHost = !isPhone
        if isHost {
            return AnyView(hostReceiveHeroCard)
        }

        let target = selectedNearbyTarget
        let isIPadSelected = target?.devicePlatform == .iPad
        let isMacSelected = target?.devicePlatform == .mac
        let iPadConnected = isIPadSelected && watchService.isIPadLinkConnected
        let macConnected = isMacSelected && watchService.isIPadLinkConnected
        let anyConnected = iPadConnected || macConnected

        return AnyView(
            VStack(spacing: 16) {
                nearbyDevicesIllustration(connected: anyConnected)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)

                HStack(spacing: 10) {
                    platformEntryButton(
                        platform: .iPad,
                        title: NSLocalizedString("remote_hub_ipad_entry_title", comment: ""),
                        subtitle: isIPadSelected
                            ? (target?.name ?? "iPad")
                            : NSLocalizedString("remote_hub_tap_to_connect", comment: ""),
                        isConnected: iPadConnected,
                        isSelected: isIPadSelected
                    )

                    platformEntryButton(
                        platform: .mac,
                        title: NSLocalizedString("remote_hub_mac_entry_title", comment: ""),
                        subtitle: isMacSelected
                            ? (target?.name ?? "Mac")
                            : NSLocalizedString("remote_hub_tap_to_connect", comment: ""),
                        isConnected: macConnected,
                        isSelected: isMacSelected
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    AppColors.cardBackground
                    RadialGradient(
                        colors: [
                            (anyConnected ? AppColors.accentTeal : AppColors.accentBlue)
                                .opacity(colorScheme == .dark ? 0.14 : 0.065),
                            .clear,
                        ],
                        center: .top,
                        startRadius: 8,
                        endRadius: 170
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(
                        anyConnected
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.30)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06),
                        lineWidth: anyConnected ? 1.15 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.05), radius: 14, y: 5)
        )
    }

    private func platformEntryButton(
        platform: PagePilotNearbyPlatform,
        title: String,
        subtitle: String,
        isConnected: Bool,
        isSelected: Bool
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeRemoteLaunch = RemoteLaunchTarget(destination: .nearbyDevice, platform: platform)
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            isConnected
                                ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.26 : 0.14)
                                : AppColors.accentBlue.opacity(colorScheme == .dark ? 0.22 : 0.11)
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: platform.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isConnected ? AppColors.accentTeal : AppColors.accentBlue)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.86)
                        if isConnected {
                            Circle()
                                .fill(AppColors.accentTeal)
                                .frame(width: 6, height: 6)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(isConnected ? AppColors.accentTeal : AppColors.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isConnected
                    ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.14 : 0.06)
                    : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        isConnected
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.45 : 0.30)
                            : (isSelected
                                ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.32 : 0.20)
                                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)),
                        lineWidth: isConnected ? 1.1 : 0.75
                    )
            )
        }
        .buttonStyle(PremiumButtonStyle())
    }

    private var hostReceiveHeroCard: some View {
        let connected = watchService.peerHostState.connectedPeerCount > 0
        let title = NSLocalizedString("remote_hub_receive_title", comment: "")
        let subtitle = connected
            ? NSLocalizedString("remote_hub_receive_connected", comment: "")
            : NSLocalizedString("remote_hub_receive_subtitle", comment: "")

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showWatchSettings = true
        } label: {
            VStack(spacing: 16) {
                nearbyDevicesIllustration(connected: connected)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.system(size: 16.5, weight: .bold))
                                .foregroundStyle(AppColors.primaryText)
                                .lineLimit(1)
                            if connected {
                                Circle()
                                    .fill(AppColors.accentTeal)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        Text(subtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(NSLocalizedString(connected ? "settings_watch_connected" : "remote_hub_check_status_cta", comment: ""))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(AppColors.accentBlue, in: Capsule())
                        .shadow(color: AppColors.accentBlue.opacity(colorScheme == .dark ? 0.35 : 0.25), radius: 8, y: 3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    AppColors.cardBackground
                    RadialGradient(
                        colors: [
                            (connected ? AppColors.accentTeal : AppColors.accentBlue)
                                .opacity(colorScheme == .dark ? 0.14 : 0.065),
                            .clear,
                        ],
                        center: .top,
                        startRadius: 8,
                        endRadius: 170
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(
                        connected
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.30)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06),
                        lineWidth: connected ? 1.15 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.05), radius: 14, y: 5)
        }
        .buttonStyle(PremiumButtonStyle())
    }

    /// Clean native vector illustration of iPad + MacBook with soft wireless arcs.
    private func nearbyDevicesIllustration(connected: Bool) -> some View {
        let frameStroke = colorScheme == .dark
            ? Color.white.opacity(0.55)
            : Color(red: 0.27, green: 0.34, blue: 0.44)
        let screenFillTop = colorScheme == .dark
            ? Color.white.opacity(0.10)
            : Color(red: 0.94, green: 0.96, blue: 0.98)
        let screenFillBottom = colorScheme == .dark
            ? Color.white.opacity(0.04)
            : Color(red: 0.89, green: 0.92, blue: 0.96)
        let waveColor = connected
            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.72 : 0.58)
            : AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.34)

        return HStack(spacing: 12) {
            Image(systemName: "wave.3.left")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(waveColor)

            ZStack(alignment: .bottomLeading) {
                // MacBook silhouette in back-right
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [screenFillTop, screenFillBottom],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 96, height: 64)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(frameStroke, lineWidth: 2.2)
                        )

                    Capsule()
                        .fill(frameStroke.opacity(0.45))
                        .frame(width: 112, height: 4.5)
                        .padding(.top, 2)
                }
                .padding(.leading, 22)

                // iPad silhouette overlapping front-left
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                colorScheme == .dark ? Color(red: 0.16, green: 0.19, blue: 0.24) : Color.white,
                                screenFillBottom,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 44, height: 58)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(frameStroke, lineWidth: 2.2)
                    )
                    .overlay(alignment: .bottom) {
                        Capsule()
                            .fill(frameStroke.opacity(0.4))
                            .frame(width: 14, height: 2)
                            .padding(.bottom, 4)
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 6, y: 2)
                    .offset(y: 2)
            }

            Image(systemName: "wave.3.right")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(waveColor)
        }
        .frame(height: 82)
        .accessibilityHidden(true)
    }

    // MARK: - Tier 2: 2-Column Wearable Bento (AirPods + Apple Watch)

    private var wearablesBentoRow: some View {
        HStack(alignment: .top, spacing: 12) {
            appleWatchBentoCard
            airPodsBentoCard
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var airPodsBentoCard: some View {
        let isOn = headphoneRemote.isHeadMotionEnabled
        let subtitle: String = {
            if isOn, let name = headphoneRemote.connectedHeadphoneName, !name.isEmpty {
                return name
            }
            return NSLocalizedString("remote_hub_airpods_motion_sub", comment: "")
        }()

        return ZStack(alignment: .bottomLeading) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showHeadphoneSettings = true
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center) {
                        Image(systemName: "airpodspro")
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(
                                isOn
                                    ? AppColors.accentTeal
                                    : (colorScheme == .dark ? Color.white.opacity(0.75) : Color(red: 0.33, green: 0.39, blue: 0.48))
                            )
                            .frame(width: 32, height: 32, alignment: .leading)

                        Spacer(minLength: 4)

                        statusPill(
                            text: NSLocalizedString(isOn ? "settings_status_on" : "settings_status_off", comment: ""),
                            tint: isOn ? AppColors.accentTeal : AppColors.secondaryText,
                            showDot: false
                        )
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(NSLocalizedString("remote_hub_airpods_short_title", comment: ""))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.86)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(AppColors.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 36)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 162, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    ZStack {
                        AppColors.cardBackground
                        if isOn {
                            LinearGradient(
                                colors: [
                                    AppColors.accentTeal.opacity(colorScheme == .dark ? 0.14 : 0.055),
                                    .clear,
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(
                            isOn
                                ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.72 : 0.65)
                                : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                            lineWidth: isOn ? 1.5 : 0.75
                        )
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 10, y: 4)
            }
            .buttonStyle(PremiumButtonStyle())

            // Bottom-left instant toggle (Concept B signature placement)
            HStack {
                Toggle("", isOn: Binding(
                    get: { headphoneRemote.isHeadMotionEnabled },
                    set: { newValue in
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            headphoneRemote.isHeadMotionEnabled = newValue
                        }
                    }
                ))
                .labelsHidden()
                .tint(AppColors.accentTeal)
                .scaleEffect(0.86, anchor: .leading)
                .accessibilityLabel(NSLocalizedString("headphone_motion_enable_toggle", comment: ""))

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private var appleWatchBentoCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showWatchSettings = true
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Image(systemName: "applewatch")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(
                            isWatchReady
                                ? AppColors.accentTeal
                                : (colorScheme == .dark ? Color.white.opacity(0.75) : Color(red: 0.33, green: 0.39, blue: 0.48))
                        )
                        .frame(width: 32, height: 32, alignment: .leading)

                    Spacer(minLength: 4)

                    if isWatchReady {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(AppColors.accentTeal)
                                .frame(width: 6, height: 6)
                            Text(NSLocalizedString("settings_watch_connected", comment: ""))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(AppColors.accentTeal)
                                .lineLimit(1)
                        }
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(NSLocalizedString("watch_settings_title", comment: ""))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                    Text(watchRowSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                HStack {
                    Text(NSLocalizedString("remote_hub_watch_sync_pill", comment: ""))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10),
                            in: Capsule()
                        )

                    Spacer()

                    if isWatchReady {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 162, maxHeight: .infinity, alignment: .topLeading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        isWatchReady
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.36 : 0.24)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                        lineWidth: isWatchReady ? 1.1 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 10, y: 4)
        }
        .buttonStyle(PremiumButtonStyle())
    }

    // MARK: - Tier 3: Quick Buttons Grouped Card

    private var quickButtonsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(NSLocalizedString("remote_hub_shortcuts_section", comment: ""))

            VStack(spacing: 0) {
                // 1. Headphone Stem Buttons
                HStack(spacing: 12) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showHeadphoneSettings = true
                    } label: {
                        shortcutRowLabel(
                            icon: "headphones",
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
                .padding(.horizontal, 15)
                .padding(.vertical, 13)

                if isPhone {
                    rowDivider

                    // 2. Physical Volume Keys (inline toggle + tap label for details)
                    HStack(spacing: 12) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showVolumeSettings = true
                        } label: {
                            shortcutRowLabel(
                                icon: "speaker.wave.2.fill",
                                title: NSLocalizedString("settings_volume_key_turn_page", comment: ""),
                                subtitle: NSLocalizedString("remote_hub_volume_sub", comment: "")
                            )
                        }
                        .buttonStyle(.plain)

                        Toggle("", isOn: $volumeKeyEnabled)
                            .labelsHidden()
                            .tint(AppColors.accentBlue)
                            .accessibilityLabel(NSLocalizedString("settings_volume_key_turn_page", comment: ""))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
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

    // MARK: - Tier 4: Soft-Tinted Quick Guide Bar

    private var quickGuideBar: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            guideInitialTopic = .watch
            showPageTurnGuide = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.24 : 0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.accentTeal)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("guide_banner_title", comment: ""))
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                    Text(NSLocalizedString("guide_banner_subtitle", comment: ""))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: [
                        AppColors.accentTeal.opacity(colorScheme == .dark ? 0.16 : 0.08),
                        AppColors.accentBlue.opacity(colorScheme == .dark ? 0.12 : 0.05),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.28 : 0.18), lineWidth: 0.8)
            )
        }
        .buttonStyle(PremiumButtonStyle())
    }

    // MARK: - Helpers

    private func statusPill(text: String, tint: Color, showDot: Bool = true) -> some View {
        HStack(spacing: 4) {
            if showDot {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            tint.opacity(colorScheme == .dark ? 0.18 : 0.11),
            in: Capsule()
        )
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

    private func shortcutRowLabel(
        icon: String,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(
                    colorScheme == .dark
                        ? Color.white.opacity(0.72)
                        : Color(red: 0.35, green: 0.42, blue: 0.52)
                )
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 55)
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
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppColors.secondaryText)
            .padding(.leading, 4)
    }
}

private struct RemoteLaunchTarget: Identifiable {
    let id = UUID()
    let destination: PhoneControlDestination
    let platform: PagePilotNearbyPlatform?
}

extension PhoneControlDestination: Identifiable {
    var id: String { rawValue }
}
