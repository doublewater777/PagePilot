//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Dedicated "遥控" (Remote) tab — clean 3-tier editorial Bento layout:
/// 1. Hero 2-column Bento: Nearby iPad/Mac Remote + AirPods Head Motion (with instant toggle)
/// 2. Flagship Apple Watch horizontal card
/// 3. Compact "More Ways" list (Headphone Buttons, Volume Keys, 30s Quick Guide)
struct RemoteHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @ObservedObject private var watchService = WatchPageTurnService.shared
    @ObservedObject private var headphoneRemote = HeadphoneRemoteService.shared
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey) private var volumeKeyEnabled = false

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
                let maxContentWidth: CGFloat = isWide ? 860 : 620
                let bottomClearance: CGFloat = (horizontalSizeClass == .regular || hasVerticalBar) ? 28 : 96

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        hubHeader(showsInlineSettings: !hasVerticalBar)

                        // Tier 1: Balanced 2-Column Hero Bento (Nearby iPad + AirPods Head Motion)
                        heroBentoRow

                        // Tier 2: Flagship Apple Watch Feature Card
                        appleWatchFeatureCard

                        // Tier 3: Compact Secondary Controls + Built-in Quick Guide
                        moreWaysSection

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

    // MARK: - Tier 1: Hero 2-Column Bento (Nearby iPad + AirPods Head Motion)

    private var heroBentoRow: some View {
        HStack(alignment: .top, spacing: 12) {
            nearbyDeviceBentoCard
            airPodsMotionBentoCard
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var nearbyDeviceBentoCard: some View {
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

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if isHost {
                showWatchSettings = true
            } else {
                activePhoneControlDestination = .nearbyDevice
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.22 : 0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: isHost ? "ipad.and.iphone" : "ipad.landscape")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AppColors.accentBlue)
                    }

                    Spacer(minLength: 4)

                    if connected {
                        statusPill(
                            text: NSLocalizedString("settings_watch_connected", comment: ""),
                            tint: AppColors.accentTeal
                        )
                    } else {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: Circle())
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 2)

                HStack(spacing: 4) {
                    Text(
                        isHost
                            ? NSLocalizedString("settings_watch_connected", comment: "")
                            : NSLocalizedString("remote_hub_open_pad_cta", comment: "")
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppColors.accentBlue.opacity(0.8))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.09),
                    in: Capsule()
                )
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 164, maxHeight: .infinity, alignment: .topLeading)
            .background {
                ZStack {
                    AppColors.cardBackground
                    if connected {
                        LinearGradient(
                            colors: [
                                AppColors.accentBlue.opacity(colorScheme == .dark ? 0.14 : 0.05),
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
                        connected
                            ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.45 : 0.30)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                        lineWidth: connected ? 1.2 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 10, y: 4)
        }
        .buttonStyle(PremiumButtonStyle())
    }

    private var airPodsMotionBentoCard: some View {
        let isOn = headphoneRemote.isHeadMotionEnabled
        let subtitle: String = {
            if isOn {
                if let name = headphoneRemote.connectedHeadphoneName, !name.isEmpty {
                    return name
                }
                return NSLocalizedString("headphone_remote_local_ready_hint", comment: "")
            }
            return NSLocalizedString("remote_hub_airpods_motion_sub", comment: "")
        }()

        return ZStack(alignment: .topTrailing) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showHeadphoneSettings = true
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    isOn
                                        ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.28 : 0.16)
                                        : AppColors.accentTeal.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                )
                                .frame(width: 40, height: 40)
                            Image(systemName: "airpodspro")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AppColors.accentTeal)
                        }

                        Spacer(minLength: 48)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(NSLocalizedString("remote_hub_airpods_short_title", comment: ""))
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.86)
                        Text(subtitle)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(AppColors.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 2)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(isOn ? AppColors.accentTeal : Color.secondary.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(NSLocalizedString(isOn ? "settings_status_on" : "settings_status_off", comment: ""))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isOn ? AppColors.accentTeal : AppColors.secondaryText)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 164, maxHeight: .infinity, alignment: .topLeading)
                .background {
                    ZStack {
                        AppColors.cardBackground
                        if isOn {
                            LinearGradient(
                                colors: [
                                    AppColors.accentTeal.opacity(colorScheme == .dark ? 0.16 : 0.065),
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
                                ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.45 : 0.32)
                                : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                            lineWidth: isOn ? 1.2 : 0.75
                        )
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 10, y: 4)
            }
            .buttonStyle(PremiumButtonStyle())

            // Instant 1-tap toggle in top-right corner of the AirPods card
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
            .scaleEffect(0.84, anchor: .trailing)
            .padding(.top, 18)
            .padding(.trailing, 14)
            .accessibilityLabel(NSLocalizedString("headphone_motion_enable_toggle", comment: ""))
        }
    }

    // MARK: - Tier 2: Flagship Apple Watch Horizontal Card

    private var appleWatchFeatureCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showWatchSettings = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            isWatchReady
                                ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.22 : 0.12)
                                : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.065)
                        )
                        .frame(width: 46, height: 46)
                    Image(systemName: "applewatch")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(isWatchReady ? AppColors.accentTeal : AppColors.primaryText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(NSLocalizedString("watch_settings_title", comment: ""))
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                    Text(watchRowSubtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if isWatchReady {
                    statusPill(
                        text: NSLocalizedString("settings_watch_connected", comment: ""),
                        tint: AppColors.accentTeal
                    )
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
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

    // MARK: - Tier 3: Compact More Ways + Built-in Quick Guide

    private var moreWaysSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(NSLocalizedString("remote_hub_more_section", comment: ""))

            VStack(spacing: 0) {
                // 1. Headphone Stem Buttons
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

                if isPhone {
                    rowDivider

                    // 2. Physical Volume Keys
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

                rowDivider

                // 3. Built-in 30s Quick Guide (cleanly integrated, zero top clutter)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    guideInitialTopic = .watch
                    showPageTurnGuide = true
                } label: {
                    HStack(spacing: 12) {
                        accessoryRowLabel(
                            icon: "sparkles",
                            iconColor: AppColors.accentTeal,
                            title: NSLocalizedString("guide_banner_title", comment: ""),
                            subtitle: NSLocalizedString("guide_banner_subtitle", comment: "")
                        )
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
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.04), radius: 10, y: 4)
        }
    }

    // MARK: - Helpers

    private func statusPill(text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .bold))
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
