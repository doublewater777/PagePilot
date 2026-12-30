//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import SafariServices
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Root Me View

struct MeView: View {
    private enum ActiveSheet: Identifiable {
        case paywall(PaywallContext, String)
        case pageTurnGuide
        case proStatus(String)
        case share
        case rescueOffer(ProResolvedOffer, String, clearOnSuccess: Bool)
        #if DEBUG
        case whatsNewPreview
        case cancelSurveyPreview
        #endif

        var id: String {
            switch self {
            case .paywall(let ctx, let src): return "paywall-\(ctx)-\(src)"
            case .pageTurnGuide: return "guide"
            case .proStatus(let src): return "proStatus-\(src)"
            case .share: return "share"
            case .rescueOffer(let offer, let src, _): return "rescue-\(offer.id)-\(src)"
            #if DEBUG
            case .whatsNewPreview: return "whatsNew"
            case .cancelSurveyPreview: return "cancelSurvey"
            #endif
            }
        }
    }

    @AppStorage(AppAppearancePreferences.Keys.theme) private var selectedTheme = AppTheme.system.rawValue
    @AppStorage(ReadingPreferences.Keys.dailyGoalMinutes) private var dailyGoalMinutes = ReadingPreferences.defaultDailyGoalMinutes
    @AppStorage(ReadingPreferences.Keys.reminderEnabled) private var reminderEnabled = ReadingPreferences.defaultReminderEnabled
    @AppStorage(ReadingPreferences.Keys.launchDirectlyToReader) private var launchDirectlyToReader = ReadingPreferences.defaultLaunchDirectlyToReader
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var activeSheet: ActiveSheet?
    @State private var showIntelligenceStatusAlert = false
    @State private var notificationAuthStatus: UNAuthorizationStatus = .notDetermined
    @State private var proactiveOffer: ProResolvedOffer?
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var intelligenceEngine = ReadingIntelligenceEngine.shared
    @Environment(\.colorScheme) private var colorScheme
    private static var hasAutoShownPaywall = false

    private var goalSummaryText: String {
        let base = meL10n("home_minutes", dailyGoalMinutes)
        guard reminderEnabled else { return base }
        return "\(base) · \(String(format: "%02d:%02d", ReadingPreferences.reminderHour, ReadingPreferences.reminderMinute))"
    }

    private var ttsRateSummary: String {
        let prefs = TTSPreferences()
        if prefs.engineMode == .customAPI {
            return String(format: "API · %.1f×", prefs.customSpeed)
        }
        let ratio = Double(prefs.rate / AVSpeechUtteranceDefaultSpeechRate)
        return String(format: "%.1f×", max(0.5, min(2.0, ratio)))
    }

    private var intelligenceRowTrailing: String {
        switch intelligenceEngine.nativeAvailability {
        case .available: return meL10n("ai_settings_status_ready")
        case .simulated: return meL10n("ai_badge_simulated_preview")
        case .unavailable:
            switch intelligenceEngine.nativeUnavailableKind {
            case .notEnabled: return meL10n("ai_settings_status_not_enabled")
            case .modelNotReady: return meL10n("ai_settings_status_preparing")
            default: return meL10n("ai_settings_status_unavailable")
            }
        }
    }

    private var intelligenceAlertMessage: String {
        switch intelligenceEngine.nativeAvailability {
        case .available, .simulated: return meL10n("ai_settings_ready_message")
        case .unavailable:
            switch intelligenceEngine.nativeUnavailableKind {
            case .notEnabled: return meL10n("ai_settings_not_enabled_message")
            case .modelNotReady: return meL10n("ai_settings_preparing_message")
            default: return meL10n("ai_settings_ineligible_message")
            }
        }
    }

    private var nativeIntelligenceStatusText: String {
        switch intelligenceEngine.nativeAvailability {
        case .available: return meL10n("ai_status_native_available")
        case .simulated: return meL10n("ai_badge_simulated_preview")
        case .unavailable(let reason): return reason
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                paintedStudyHeader

                VStack(alignment: .leading, spacing: 18) {
                    proSecondarySection
                    readingExperienceSection
                    syncAndAppearanceSection
                    supportAndAboutSection
                    debugSection
                    versionFooterSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 32)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(AppColors.paper.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await refreshNotificationAuthStatus() }
        }
        .sheet(item: $activeSheet) { sheetContent(for: $0) }
        .alert(meL10n("ai_badge_apple_intelligence"), isPresented: $showIntelligenceStatusAlert) {
            if intelligenceEngine.nativeUnavailableKind == .notEnabled {
                Button(meL10n("ai_settings_open_system_settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            Button(meL10n("ai_settings_check_again")) {
                intelligenceEngine.refreshAvailability(prewarm: true)
            }
            Button(meL10n("ok_button"), role: .cancel) {}
        } message: {
            Text(intelligenceAlertMessage)
        }
        .task {
            await refreshNotificationAuthStatus()
            let status = await ProPurchaseManager.shared.refreshSubscriptionStatus(forceRefresh: false)
            if status.isCancelledPendingExpiry {
                proactiveOffer = await ProPurchaseManager.shared.resolveCancelRetentionOffer(forceRefresh: false)
            } else if status.isLapsedSubscriber {
                proactiveOffer = await ProPurchaseManager.shared.resolveWinBackOffer()
            } else {
                proactiveOffer = nil
            }
        }
        .onAppear(perform: handleLaunchArguments)
    }

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .paywall(let context, let source):
            PaywallView(context: context, analyticsSource: source)
        case .pageTurnGuide:
            PageTurnGuideView(initialTopic: .watch).appSheetStyle(.content)
        case .proStatus(let source):
            ProStatusView(source: source)
        case .share:
            ActivityViewController(activityItems: [meL10n("settings_share_app_message")])
        case .rescueOffer(let offer, let source, let clearOnSuccess):
            AbandonedCheckoutRescueSheet(offer: offer, analyticsSource: source) {
                if clearOnSuccess { proactiveOffer = nil }
            }
        #if DEBUG
        case .whatsNewPreview:
            RemoteBlindTapWhatsNewSheet(isDebugPreview: true)
        case .cancelSurveyPreview:
            CancelSubscriptionSurveySheet(
                subscriptionStatus: proPurchase.subscriptionStatus,
                readingSeconds: 2700,
                bookCount: 5,
                onSkipToManage: { activeSheet = nil },
                onCompleted: { _ in activeSheet = nil }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        #endif
        }
    }

    private func handleLaunchArguments() {
        guard !Self.hasAutoShownPaywall else { return }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-ShowPaywall") {
            activeSheet = .paywall(.general, "settings_upgrade_row")
        }
        #if DEBUG
        if activeSheet == nil {
            if args.contains("-ShowWelcomeSpecialOfferPreview") {
                proPurchase.setPaywallExperimentOverride(.welcomeSpecialOffer)
                _ = proPurchase.activateWelcomeSpecialOfferIfEligible()
                activeSheet = .rescueOffer(
                    ProOfferBuilder.debugPreviewOffer(kind: .welcomeSpecialOffer, expiresAt: proPurchase.welcomeOfferState.expiresAt),
                    "debug_welcome_preview",
                    clearOnSuccess: false
                )
            } else if args.contains("-ShowRescueOfferPreview") {
                activeSheet = .rescueOffer(ProOfferBuilder.debugPreviewOffer(kind: .abandonedCheckoutRescue), "debug_preview", clearOnSuccess: false)
            } else if args.contains("-ShowManageSubscriptionPreview") {
                activeSheet = .proStatus("debug_preview")
            } else if args.contains("-ShowCancelSurveyPreview") {
                activeSheet = .cancelSurveyPreview
            }
        }
        #endif
        if activeSheet != nil { Self.hasAutoShownPaywall = true }
    }

    // MARK: - Sections

    private func navRow<Destination: View>(
        icon: String, color: Color, titleKey: String, trailing: String? = nil,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            LazyView(destination()).navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack(spacing: 10) {
                MeRow(icon: icon, iconColor: color, title: meL10n(titleKey), trailingText: trailing)
                if trailing == nil { Spacer(minLength: 4) }
                MeChevron()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 50)
            .opacity(colorScheme == .dark ? 0.32 : 0.55)
    }

    private var paintedStudyHeader: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 112)
                .overlay {
                    Image("DeskStand")
                        .resizable()
                        .scaledToFill()
                        .offset(y: -18)
                }
                .clipped()
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), location: 0.0),
                            .init(color: AppColors.paper.opacity(0.72), location: 0.56),
                            .init(color: AppColors.paper, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

            HStack(alignment: .bottom, spacing: 12) {
                Text(meL10n("settings_title"))
                    .font(.system(size: 30, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.primaryText)

                Spacer(minLength: 8)

                proHeaderPill
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            .frame(maxWidth: 660)
        }
    }

    private var proHeaderPill: some View {
        Button {
            meImpact()
            if proPurchase.hasPaidProAccess {
                activeSheet = .proStatus("settings_pro_card")
            } else if proPurchase.isWelcomeOfferActive {
                Task { @MainActor in
                    if let offer = await proPurchase.resolveWelcomeSpecialOffer(activateIfEligible: false) {
                        activeSheet = .rescueOffer(offer, "settings_welcome_offer_card", clearOnSuccess: true)
                    } else {
                        activeSheet = .paywall(.general, "settings_welcome_offer_card")
                    }
                }
            } else {
                activeSheet = .paywall(.general, "settings_upgrade_row")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: proPurchase.hasPaidProAccess ? "checkmark.seal.fill" : "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(proPillLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.75)
            }
            .foregroundStyle(Color(red: 0.97, green: 0.87, blue: 0.70))
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(Color(red: 0.15, green: 0.10, blue: 0.06).opacity(colorScheme == .dark ? 0.90 : 0.82))
            )
            .overlay(
                Capsule()
                    .stroke(Color(red: 0.97, green: 0.87, blue: 0.70).opacity(0.28), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
    }

    private var proPillLabel: String {
        if proPurchase.hasPaidProAccess {
            return "PagePilot Pro"
        }
        if proPurchase.isWelcomeOfferActive, let remaining = proPurchase.welcomeOfferState.remainingTimeText() {
            return "Pro · \(remaining)"
        }
        return "PagePilot Pro"
    }

    @ViewBuilder
    private var proSecondarySection: some View {
        if proPurchase.hasPaidProAccess {
            VStack(spacing: 12) {
                ProEntitlementCard(subscriptionStatus: proPurchase.subscriptionStatus) {
                    activeSheet = .proStatus("settings_pro_card")
                }
                .meElevatedCard(cornerRadius: 18)
                offerRow
            }
        } else {
            offerRow
        }
    }

    private var readingExperienceSection: some View {
        EditorialSettingsGroup(caption: meL10n("settings_reading_section")) {
            Toggle(isOn: $launchDirectlyToReader) {
                MeRow(icon: "bolt.fill", iconColor: AppColors.accentBlue,
                      title: meL10n("settings_launch_to_reader"), subtitle: meL10n("settings_launch_to_reader_subtitle"))
            }
            .tint(AppColors.actionFill)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            rowDivider

            navRow(icon: "target", color: AppColors.primaryText.opacity(0.72), titleKey: "settings_goal_reminder", trailing: goalSummaryText) {
                ReadingGoalSettingsView()
            }

            rowDivider

            Toggle(isOn: notificationPermissionBinding) {
                MeRow(
                    icon: "bell", iconColor: AppColors.primaryText.opacity(0.72),
                    title: meL10n("settings_notifications_title"),
                    subtitle: notificationPermissionSubtitle
                )
            }
            .tint(AppColors.actionFill)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            rowDivider

            navRow(icon: "waveform", color: AppColors.accentBlue, titleKey: "settings_tts_voice", trailing: ttsRateSummary) {
                TTSSettingsView()
            }

            rowDivider

            navRow(icon: "command", color: AppColors.primaryText.opacity(0.72), titleKey: "settings_shortcuts_title") {
                ShortcutsGuideView()
            }

            if #available(iOS 26.0, macCatalyst 26.0, *) {
                rowDivider
                MeActionRow(
                    icon: "sparkles", iconColor: AppColors.primaryText.opacity(0.72),
                    title: meL10n("ai_badge_apple_intelligence"),
                    trailingText: intelligenceRowTrailing
                ) {
                    meImpact()
                    intelligenceEngine.refreshAvailability(prewarm: true)
                    showIntelligenceStatusAlert = true
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 52)
            }
        }
    }

    private var syncAndAppearanceSection: some View {
        EditorialSettingsGroup(caption: meL10n("settings_sync_appearance_section")) {
            if proPurchase.hasProAccess {
                NavigationLink {
                    CloudSyncSettingsView(service: AppModule.shared?.cloudSync).navigationBarTitleDisplayMode(.inline)
                } label: {
                    HStack(spacing: 8) {
                        CloudSyncRow(locked: false, isEnabled: CloudSyncPreferences.isEnabled)
                        MeChevron()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 52)
                }
                .buttonStyle(.plain)
            } else {
                Button { activeSheet = .paywall(.cloudSync, "settings_cloud_sync") } label: {
                    CloudSyncRow(locked: true, isEnabled: false)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 52)
                }
                .buttonStyle(.plain)
            }

            rowDivider

            NavigationLink {
                LazyView(KnowledgeSyncSettingsView()).navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack(spacing: 10) {
                    MeRow(
                        icon: "arrow.triangle.2.circlepath.doc.on.clipboard",
                        iconColor: AppColors.accentBlue,
                        title: meL10n("knowledge_sync_title"),
                        trailingText: "Obsidian · Notion"
                    )
                    if !proPurchase.hasProAccess {
                        Text("PRO")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(AppColors.horizontalGradient, in: Capsule())
                    }
                    MeChevron()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            rowDivider

            MeActionRow(
                icon: "globe", iconColor: AppColors.primaryText.opacity(0.72), title: meL10n("settings_language"),
                trailingText: AppAppearancePreferences.language.localizedName,
                disclosure: MeChevron(systemName: "arrow.up.forward", size: 12), spacing: 6
            ) {
                meImpact()
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)

            rowDivider

            HStack(spacing: 12) {
                MeRow(icon: "circle.lefthalf.filled", iconColor: AppColors.primaryText.opacity(0.72), title: meL10n("settings_theme"))
                Spacer(minLength: 8)
                HStack(spacing: 3) {
                    ForEach(AppTheme.allCases) { theme in
                        let isSelected = selectedTheme == theme.rawValue
                        Button {
                            meImpact()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                themeBinding.wrappedValue = theme.rawValue
                            }
                        } label: {
                            Text(theme.localizedName)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? AppColors.primaryText : AppColors.secondaryText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? AppColors.cardBackground : .clear)
                                        .shadow(
                                            color: isSelected ? Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08) : .clear,
                                            radius: 3,
                                            y: 1
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : AppColors.paper)
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
        }
    }

    private var proLine: String {
        let status = proPurchase.subscriptionStatus
        guard status.isAutoRenewingSubscription, status.isInTrial || !status.willRenew, let end = status.expirationDate else {
            return CloudSyncL10n.text("pro_settings_active_body")
        }
        return meL10n(status.willRenew ? "pro_trial_until" : "pro_until", end.dayText)
    }

    @ViewBuilder
    private var offerRow: some View {
        let status = proPurchase.subscriptionStatus
        if status.isCancelledPendingExpiry || status.isLapsedSubscriber, let offer = proactiveOffer {
            MeActionRow(
                icon: "tag.fill", iconColor: AppColors.accentBlue, title: meL10n("rescue_offer_title"),
                trailingText: meL10n("rescue_offer_badge_format", offer.savingsPercent)
            ) { activeSheet = .rescueOffer(offer, "settings_winback", clearOnSuccess: true) }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .meElevatedCard(cornerRadius: 18, padding: nil)
        }
    }

    private func proStudyBanner(title: String, line: String, showsChevron: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ProStudyWords(title: title, line: line)
                if showsChevron { MeChevron(tint: .white.opacity(0.85)) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(ProStudyBackground())
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 16, y: 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var proSection: some View {
        if proPurchase.hasPaidProAccess {
            VStack(spacing: 12) {
                proStudyBanner(title: "paywall_success_title", line: proLine, showsChevron: false) {
                    activeSheet = .proStatus("settings_pro_card")
                }
                ProEntitlementCard(subscriptionStatus: proPurchase.subscriptionStatus) {
                    activeSheet = .proStatus("settings_pro_card")
                }
                .meElevatedCard(cornerRadius: 18)
                offerRow
            }
        } else if proPurchase.isWelcomeOfferActive, let remaining = proPurchase.welcomeOfferState.remainingTimeText() {
            proStudyBanner(title: "welcome_offer_settings_title", line: meL10n("welcome_offer_settings_body", remaining), showsChevron: true) {
                Task { @MainActor in
                    if let offer = await proPurchase.resolveWelcomeSpecialOffer(activateIfEligible: false) {
                        activeSheet = .rescueOffer(offer, "settings_welcome_offer_card", clearOnSuccess: true)
                    } else {
                        activeSheet = .paywall(.general, "settings_welcome_offer_card")
                    }
                }
            }
        } else {
            VStack(spacing: 12) {
                proStudyBanner(title: "paywall_title", line: CloudSyncL10n.text("pro_settings_upgrade_body"), showsChevron: true) {
                    activeSheet = .paywall(.general, "settings_upgrade_row")
                }
                offerRow
            }
        }
    }

    private var paywallABDebugSummary: String {
        let variantName = meL10n(proPurchase.paywallExperimentVariant == .welcomeSpecialOffer
            ? "paywall_ab_override_welcome_offer" : "paywall_ab_override_traditional")
        return "\(variantName) · \(proPurchase.welcomeOfferState.analyticsValue)"
    }

    @ViewBuilder
    private var debugSection: some View {
        if proPurchase.isDeveloperModeEnabled {
            EditorialSettingsGroup(
                caption: meL10n("settings_developer_testing_section"),
                footer: meL10n("settings_developer_testing_footer")
            ) {
                HStack {
                    MeRow(icon: "wrench.and.screwdriver.fill", iconColor: .purple, title: meL10n("settings_pro_status_switch"))
                    Spacer()
                    Picker("", selection: Binding(get: { proPurchase.overrideMode }, set: { proPurchase.setOverrideMode($0) })) {
                        ForEach(ProAccessOverride.allCases) { Text($0.localizedTitle).tag($0) }
                    }
                    .labelsHidden()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                rowDivider

                HStack {
                    MeRow(icon: "flask.fill", iconColor: AppColors.accentTeal,
                          title: meL10n("paywall_ab_settings_title"), subtitle: paywallABDebugSummary)
                    Spacer()
                    Picker("", selection: Binding(get: { proPurchase.paywallExperimentOverride }, set: { proPurchase.setPaywallExperimentOverride($0) })) {
                        ForEach(PaywallExperimentOverride.allCases) { Text($0.localizedTitle).tag($0) }
                    }
                    .labelsHidden()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if proPurchase.isWelcomeOfferActive {
                    rowDivider
                    Button { proPurchase.expireWelcomeOfferNowForTesting() } label: {
                        MeRow(icon: "hourglass.bottomhalf.filled", iconColor: .orange, title: meL10n("settings_debug_expire_welcome_offer"))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                if proPurchase.paywallExperimentVariant == .welcomeSpecialOffer {
                    rowDivider
                    Button { proPurchase.resetWelcomeOfferForTesting() } label: {
                        MeRow(icon: "clock.arrow.circlepath", iconColor: AppColors.accentBlue, title: meL10n("settings_debug_reset_welcome_offer"))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }

                rowDivider
                MeActionRow(icon: "cart.fill", iconColor: AppColors.accentBlue, title: meL10n("settings_open_paywall")) {
                    activeSheet = .paywall(.general, "settings_upgrade_row")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                #if DEBUG
                rowDivider
                MeActionRow(icon: "sparkles", iconColor: .orange, title: meL10n("settings_debug_preview_welcome_offer")) {
                    activeSheet = .rescueOffer(ProOfferBuilder.debugPreviewOffer(kind: .welcomeSpecialOffer), "debug_welcome_preview", clearOnSuccess: false)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                rowDivider
                MeActionRow(icon: "tag.fill", iconColor: AppColors.accentTeal, title: meL10n("settings_debug_preview_rescue")) {
                    activeSheet = .rescueOffer(ProOfferBuilder.debugPreviewOffer(kind: .abandonedCheckoutRescue), "debug_preview", clearOnSuccess: false)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                rowDivider
                MeActionRow(icon: "arrow.triangle.2.circlepath", iconColor: .orange, title: meL10n("settings_debug_preview_retention")) {
                    activeSheet = .proStatus("debug_preview")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                rowDivider
                MeActionRow(icon: "list.bullet.clipboard", iconColor: AppColors.accentBlue, title: "预览取消订阅 3 步问卷") {
                    activeSheet = .cancelSurveyPreview
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                rowDivider
                MeActionRow(icon: "applewatch.radiowaves.left.and.right", iconColor: AppColors.accentBlue, title: meL10n("settings_debug_preview_whats_new")) {
                    activeSheet = .whatsNewPreview
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                #endif

                rowDivider
                Toggle(isOn: Binding(get: { intelligenceEngine.simulationEnabled }, set: { intelligenceEngine.setSimulationEnabled($0) })) {
                    MeRow(icon: "sparkles", iconColor: AppColors.accentBlue,
                          title: meL10n("settings_debug_simulate_ai"), subtitle: nativeIntelligenceStatusText)
                }
                .tint(AppColors.actionFill)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                rowDivider
                Button(role: .destructive) { proPurchase.resetLocalPurchaseState() } label: {
                    MeRow(icon: "arrow.counterclockwise", iconColor: .red, title: meL10n("settings_reset_purchase_cache"))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var supportAndAboutSection: some View {
        EditorialSettingsGroup(caption: meL10n("settings_support_about_section")) {
            MeActionRow(
                icon: "sparkles", iconColor: AppColors.primaryText.opacity(0.72),
                title: meL10n("guide_sheet_title"), subtitle: meL10n("guide_settings_row_subtitle"),
                disclosure: MeChevron(size: 12, tint: AppColors.tertiaryText), spacing: 12
            ) {
                meImpact()
                activeSheet = .pageTurnGuide
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            rowDivider

            navRow(icon: "envelope", color: AppColors.primaryText.opacity(0.72), titleKey: "settings_feedback_section") { FeedbackView() }

            rowDivider

            MeActionRow(icon: "star", iconColor: AppColors.primaryText.opacity(0.72), title: meL10n("settings_rate_app"), action: AppStoreReviewLink.open)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 52)

            rowDivider

            MeActionRow(icon: "square.and.arrow.up", iconColor: AppColors.primaryText.opacity(0.72), title: meL10n("settings_share_app")) {
                activeSheet = .share
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)

            rowDivider

            navRow(icon: "info.circle", color: AppColors.primaryText.opacity(0.72), titleKey: "settings_about") {
                AboutDetailView().navigationTitle(meL10n("settings_about"))
            }
        }
    }

    private var versionFooterSection: some View {
        VStack(spacing: 4) {
            Text("PagePilot \(Bundle.main.appVersion)")
                .font(.system(size: 13, weight: .semibold, design: .serif))
                .foregroundStyle(AppColors.secondaryText)
            Text(meL10n("about_tagline"))
                .font(.system(size: 11.5))
                .foregroundStyle(AppColors.tertiaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var themeBinding: Binding<String> {
        Binding(get: { selectedTheme }, set: {
            selectedTheme = $0
            AppAppearancePreferences.theme = AppTheme(rawValue: $0) ?? .system
        })
    }

    private var isNotificationPermissionOn: Bool {
        switch notificationAuthStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    private var notificationPermissionSubtitle: String {
        switch notificationAuthStatus {
        case .authorized, .provisional, .ephemeral: return meL10n("settings_notifications_subtitle_on")
        case .denied: return meL10n("settings_notifications_subtitle_denied")
        default: return meL10n("settings_notifications_subtitle_off")
        }
    }

    private var notificationPermissionBinding: Binding<Bool> {
        Binding(
            get: { isNotificationPermissionOn },
            set: { wantsEnabled in
                meImpact()
                Task { @MainActor in
                    let current = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                    notificationAuthStatus = current
                    if wantsEnabled {
                        if current == .notDetermined || current == .provisional {
                            let granted = await ReadingReminderScheduler.shared.requestAuthorization(source: "settings_permission_toggle")
                            await refreshNotificationAuthStatus()
                            if granted { await ReadingReminderScheduler.shared.reschedule() }
                        } else if current == .denied {
                            openSystemNotificationSettings()
                        }
                    } else {
                        openSystemNotificationSettings()
                    }
                }
            }
        )
    }

    private func openSystemNotificationSettings() {
        let target = URL(string: UIApplication.openNotificationSettingsURLString)
            ?? URL(string: UIApplication.openSettingsURLString)
        if let target { UIApplication.shared.open(target) }
    }

    private func refreshNotificationAuthStatus() async {
        notificationAuthStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}

// MARK: - Reading Goal & Reminder

private struct ReadingGoalSettingsView: View {
    @AppStorage(ReadingPreferences.Keys.dailyGoalMinutes) private var dailyGoalMinutes = ReadingPreferences.defaultDailyGoalMinutes
    @AppStorage(ReadingPreferences.Keys.reminderEnabled) private var reminderEnabled = ReadingPreferences.defaultReminderEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var showNotificationDeniedAlert = false

    private var ringProgress: Double {
        let lower = Double(ReadingPreferences.dailyGoalRange.lowerBound)
        let upper = Double(max(60, ReadingPreferences.dailyGoalRange.upperBound))
        return min(max((Double(dailyGoalMinutes) - lower) / max(upper - lower, 1), 0.12), 1.0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EditorialSettingsHeader(
                    title: meL10n("settings_goal_reminder"),
                    badgeText: meL10n("home_minutes", dailyGoalMinutes),
                    badgeColor: AppColors.accentBlue
                )

                // Goal Dial & Presets Card
                VStack(spacing: 20) {
                    ZStack {
                        Circle()
                            .stroke(
                                colorScheme == .dark ? Color.white.opacity(0.08) : AppColors.paper,
                                lineWidth: 11
                            )
                        Circle()
                            .trim(from: 0, to: ringProgress)
                            .stroke(
                                AppColors.accentGradient,
                                style: StrokeStyle(lineWidth: 11, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: ringProgress)

                        VStack(spacing: 4) {
                            Text(meL10n("settings_daily_goal"))
                                .font(.system(size: 11, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(AppColors.secondaryText)
                                .textCase(.uppercase)
                            Text(meL10n("home_minutes", dailyGoalMinutes))
                                .font(.system(size: 32, weight: .bold, design: .serif))
                                .monospacedDigit()
                                .foregroundStyle(AppColors.primaryText)
                        }
                    }
                    .frame(width: 158, height: 158)
                    .padding(.top, 6)

                    HStack(spacing: 8) {
                        ForEach([15, 30, 45, 60], id: \.self) { preset in
                            let isSelected = dailyGoalMinutes == preset
                            Button {
                                meImpact()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { dailyGoalMinutes = preset }
                            } label: {
                                Text(meL10n("home_minutes", preset))
                                    .font(.system(size: 13, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? .white : AppColors.primaryText)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(
                                        Capsule()
                                            .fill(
                                                isSelected
                                                    ? AppColors.accentBlue
                                                    : (colorScheme == .dark ? Color.white.opacity(0.08) : AppColors.paper)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            meImpact()
                            dailyGoalMinutes = max(ReadingPreferences.dailyGoalRange.lowerBound, dailyGoalMinutes - 5)
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(AppColors.primaryText)
                                .frame(width: 38, height: 34)
                                .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(dailyGoalMinutes <= ReadingPreferences.dailyGoalRange.lowerBound)

                        Spacer()
                        Text(meL10n("settings_goal_presets"))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                        Spacer()

                        Button {
                            meImpact()
                            dailyGoalMinutes = min(ReadingPreferences.dailyGoalRange.upperBound, dailyGoalMinutes + 5)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(AppColors.primaryText)
                                .frame(width: 38, height: 34)
                                .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(dailyGoalMinutes >= ReadingPreferences.dailyGoalRange.upperBound)
                    }
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.06) : AppColors.paper)
                    )
                }
                .padding(18)
                .meElevatedCard(cornerRadius: 20, padding: nil)

                // Daily Reminder Card
                EditorialSettingsGroup(footer: reminderEnabled ? meL10n("settings_reminder_footer") : nil) {
                    Toggle(isOn: $reminderEnabled) {
                        MeRow(icon: "bell.fill", iconColor: .orange, title: meL10n("settings_reminder"))
                    }
                    .tint(AppColors.actionFill)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    if reminderEnabled {
                        Divider()
                            .padding(.leading, 58)
                            .opacity(colorScheme == .dark ? 0.35 : 0.6)
                        DatePicker(
                            meL10n("settings_reminder_time"),
                            selection: reminderTimeBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .font(.system(size: 15.5, weight: .medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.paper.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert(meL10n("settings_reminder_denied_title"), isPresented: $showNotificationDeniedAlert) {
            Button(meL10n("cancel_button"), role: .cancel) {}
            Button(meL10n("settings_reminder_open_settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        } message: { Text(meL10n("settings_reminder_denied_body")) }
        .onChange(of: dailyGoalMinutes) { _, newValue in
            NotificationCenter.default.post(name: ReadingPreferences.dailyGoalDidChange, object: newValue)
        }
        .onChange(of: reminderEnabled) { _, newValue in
            Task {
                if newValue {
                    if UserDefaults.standard.object(forKey: ReadingPreferences.Keys.reminderHour) == nil {
                        ReadingPreferences.reminderHour = ReadingPreferences.defaultReminderHour
                    }
                    if UserDefaults.standard.object(forKey: ReadingPreferences.Keys.reminderMinute) == nil {
                        ReadingPreferences.reminderMinute = ReadingPreferences.defaultReminderMinute
                    }
                    guard await ReadingReminderScheduler.shared.requestAuthorization(source: "settings") else {
                        await MainActor.run { reminderEnabled = false; showNotificationDeniedAlert = true }
                        return
                    }
                }
                await ReadingReminderScheduler.shared.reschedule()
            }
        }
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(from: DateComponents(hour: ReadingPreferences.reminderHour, minute: ReadingPreferences.reminderMinute)) ?? Date() },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                ReadingPreferences.reminderHour = c.hour ?? ReadingPreferences.defaultReminderHour
                ReadingPreferences.reminderMinute = c.minute ?? ReadingPreferences.defaultReminderMinute
                Task { await ReadingReminderScheduler.shared.reschedule() }
            }
        )
    }
}

private struct CloudSyncRow: View {
    let locked: Bool
    let isEnabled: Bool

    var body: some View {
        HStack(spacing: 12) {
            MeRow(
                icon: "icloud.fill", iconColor: AppColors.accentBlue, title: CloudSyncL10n.text("cloud_sync_section"),
                trailingText: locked ? nil : meL10n(isEnabled ? "settings_status_on" : "settings_status_off"),
                trailingTint: (!locked && isEnabled) ? AppColors.accentTeal : nil
            )
            if locked {
                Spacer(minLength: 8)
                Text("PRO")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(AppColors.horizontalGradient, in: Capsule())
                MeChevron()
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - App Appearance Preferences

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", simplifiedChinese = "zh-Hans", spanish = "es", french = "fr", german = "de"
    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .english: return meL10n("settings_language_english")
        case .simplifiedChinese: return meL10n("settings_language_chinese")
        case .spanish: return meL10n("settings_language_spanish")
        case .french: return meL10n("settings_language_french")
        case .german: return meL10n("settings_language_german")
        }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .system: return meL10n("settings_theme_system")
        case .light: return meL10n("settings_theme_light")
        case .dark: return meL10n("settings_theme_dark")
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AppAppearancePreferences {
    enum Keys {
        static let language = "app_language"
        static let theme = "app_theme"
    }

    static let languageDidChange = Notification.Name("AppAppearancePreferencesLanguageDidChange")
    static let themeDidChange = Notification.Name("AppAppearancePreferencesThemeDidChange")
    private static let languagePrefixes: [(String, AppLanguage)] = [
        ("zh", .simplifiedChinese), ("es", .spanish), ("fr", .french), ("de", .german), ("en", .english),
    ]

    static func resolvedLanguage(
        preferredLocalizations: [String] = Bundle.main.preferredLocalizations,
        fallbackLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        for candidate in preferredLocalizations + fallbackLanguages {
            let normalized = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let match = languagePrefixes.first(where: { normalized.hasPrefix($0.0) }) { return match.1 }
        }
        return .english
    }

    static var language: AppLanguage { resolvedLanguage() }

    static var theme: AppTheme {
        get { UserDefaults.standard.string(forKey: Keys.theme).flatMap(AppTheme.init(rawValue:)) ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Keys.theme)
            NotificationCenter.default.post(name: themeDidChange, object: newValue)
        }
    }

    static func configureLocalization(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: Keys.language) }
    static func applyTheme(to window: UIWindow?) { window?.overrideUserInterfaceStyle = theme.interfaceStyle }
    static var locale: Locale { Locale(identifier: language.rawValue) }
}

// MARK: - Pro Entitlement Card

private struct ProStudyWords: View {
    let title: String
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("settings_pro_unlocked").font(.system(.footnote, design: .serif, weight: .semibold)).opacity(0.8)
            Text(meL10n(title).replacingOccurrences(of: "，", with: "，\n")).font(.serifTitle(size: 20))
            Text(line.replacingOccurrences(of: "，", with: "，\n")).font(.footnote).opacity(0.8)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 190, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct ProStudyBackground: View {
    var body: some View {
        GeometryReader { proxy in
            PaintedScene(name: "PaywallStudy", scale: 3.1, point: UnitPoint(x: 0.8, y: 0.53), spot: UnitPoint(x: 1, y: 0.5)) { _ in }
                .frame(width: min(proxy.size.width * 0.82, proxy.size.height * 2.6))
                .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .background(Color(red: 0.13, green: 0.075, blue: 0.04))
    }
}

private struct ProEntitlementCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let subscriptionStatus: ProSubscriptionStatus
    let onManageSubscription: () -> Void

    var body: some View {
        let benefits: [(String, String)] = [
            ("icloud.fill", CloudSyncL10n.text("cloud_sync_section")),
            ("books.vertical.fill", meL10n("settings_pro_benefit_library")),
            ("highlighter", meL10n("settings_pro_benefit_notes")),
            ("ipad.and.iphone", meL10n("settings_pro_benefit_watch")),
        ]
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(benefits.enumerated()), id: \.offset) { _, benefit in
                    VStack(spacing: 4) {
                        Image(systemName: benefit.0)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppColors.accentBlue)
                            .frame(width: 28, height: 28)
                            .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.2 : 0.12), in: Circle())
                        Text(benefit.1)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            if !subscriptionStatus.isLifetime {
                Divider()
                Button { meImpact(); onManageSubscription() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "creditcard").font(.system(size: 12.5, weight: .semibold))
                        Text(meL10n("manage_subscription_button")).font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        MeChevron(size: 11.5, tint: AppColors.tertiaryText)
                    }
                    .foregroundStyle(AppColors.secondaryText)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Reusable Rows & Actions

private struct MeRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    var trailingText: String? = nil
    var trailingTint: Color? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16.5, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 24, height: 24, alignment: .center)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15.5, weight: .medium)).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.88)
                }
            }
            if let trailingText {
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    if let trailingTint { Circle().fill(trailingTint).frame(width: 6, height: 6) }
                    Text(trailingText)
                        .font(.system(size: 14, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(trailingTint ?? .secondary)
                        .lineLimit(1)
                }
                .layoutPriority(1)
            }
        }
        .padding(.vertical, subtitle == nil ? 0 : 2)
    }
}

private struct MeActionRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    var trailingText: String? = nil
    var disclosure = MeChevron()
    var spacing: CGFloat? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: spacing) {
                MeRow(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle, trailingText: trailingText)
                if trailingText == nil { Spacer(minLength: 4) }
                disclosure
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private enum AppStoreReviewLink {
    static func open() {
        guard let native = URL(string: "itms-apps://apps.apple.com/app/id6760964443?action=write-review") else { return }
        UIApplication.shared.open(native) { success in
            if !success, let web = URL(string: "https://apps.apple.com/app/id6760964443?action=write-review") {
                UIApplication.shared.open(web)
            }
        }
    }
}

private struct ActivityViewController: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private extension Bundle {
    var appVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    var buildVersion: String { infoDictionary?["CFBundleVersion"] as? String ?? "?" }
}

// MARK: - About Detail Page

private struct AboutDetailView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var safariURL: IdentifiableURL?
    @State private var versionTapCount = 0
    @State private var showDeveloperModeAlert = false
    @ObservedObject private var proPurchase = ProPurchaseManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 12) {
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(AppColors.accentGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: AppColors.accentBlue.opacity(0.28), radius: 14, y: 6)
                    Text("PagePilot")
                        .font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundStyle(AppColors.primaryText)
                    Text(meL10n("about_tagline"))
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .meElevatedCard(cornerRadius: 20, padding: nil)

                EditorialSettingsGroup {
                    infoRow(icon: "number", titleKey: "settings_version", value: "\(Bundle.main.appVersion) (\(Bundle.main.buildVersion))")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            versionTapCount += 1
                            if versionTapCount >= 5 {
                                versionTapCount = 0
                                proPurchase.toggleDeveloperMode()
                                showDeveloperModeAlert = true
                            }
                        }

                    Divider().padding(.leading, 58).opacity(colorScheme == .dark ? 0.35 : 0.6)

                    infoRow(icon: "doc.text", titleKey: "settings_icp_filing", value: "浙ICP备2026041359号-1A")
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 52)
                }

                EditorialSettingsGroup {
                    MeActionRow(icon: "lock.shield", iconColor: AppColors.accentBlue, title: meL10n("paywall_privacy_policy")) {
                        safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/privacy.html")!)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 52)

                    Divider().padding(.leading, 58).opacity(colorScheme == .dark ? 0.35 : 0.6)

                    MeActionRow(icon: "doc.text", iconColor: AppColors.accentBlue, title: meL10n("paywall_terms_of_use")) {
                        safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/terms.html")!)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 52)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $safariURL) { SafariView(url: $0.url) }
        .alert(
            meL10n(proPurchase.isDeveloperModeEnabled ? "settings_developer_mode_enabled_title" : "settings_developer_mode_disabled_title"),
            isPresented: $showDeveloperModeAlert
        ) { Button(meL10n("ok_button"), role: .cancel) {} }
    }

    private func infoRow(icon: String, titleKey: String, value: String) -> some View {
        HStack {
            MeRow(icon: icon, iconColor: .secondary, title: meL10n(titleKey))
            Spacer()
            Text(value).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

// MARK: - Editorial Settings Primitives

struct EditorialSettingsHeader: View {
    let title: String
    var badgeText: String? = nil
    var badgeColor: Color = .green
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 28, weight: .bold, design: .serif))
                .foregroundStyle(AppColors.primaryText)

            Spacer(minLength: 8)

            if let badgeText {
                HStack(spacing: 6) {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 7, height: 7)
                    Text(badgeText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                )
            }
        }
        .padding(.top, 4)
    }
}

struct EditorialSettingsGroup<Content: View>: View {
    var caption: String? = nil
    var footer: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let caption {
                Text(caption)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(colorScheme == .dark ? AppColors.cardBackground : Color(red: 1.0, green: 0.992, blue: 0.976))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color(red: 0.31, green: 0.24, blue: 0.16).opacity(0.07), lineWidth: 0.75)
            )
            .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.07).opacity(colorScheme == .dark ? 0.24 : 0.045), radius: 14, y: 4)

            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(AppColors.secondaryText)
                    .padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Shared Wrappers & Me UI Primitives

struct LazyView<Content: View>: View {
    private let build: () -> Content
    init(_ build: @autoclosure @escaping () -> Content) { self.build = build }
    var body: Content { build() }
}

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

func meL10n(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func meL10n(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: args)
}
@MainActor func meImpact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}

struct MeIconBadge: View {
    let icon: String
    let tint: Color
    var foreground: Color? = nil
    var size: CGFloat = 30
    var iconSize: CGFloat = 13.5
    var cornerRadius: CGFloat = 8
    var fillOpacity: Double = 0.13

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(foreground ?? tint)
            .frame(width: size, height: size)
            .background(tint.opacity(fillOpacity), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct MeSectionCaption: View {
    let text: String
    var fontSize: CGFloat = 13
    var horizontalPadding: CGFloat = 4

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(AppColors.secondaryText)
            .padding(.horizontal, horizontalPadding)
    }
}

struct MeChevron: View {
    var systemName: String = "chevron.right"
    var size: CGFloat = 13
    var tint: Color? = nil

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tertiary))
    }
}

private struct MeElevatedCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let alignment: Alignment
    let highlight: Color?
    let padding: EdgeInsets?
    let hasShadow: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let stroke = highlight?.opacity(colorScheme == .dark ? 0.42 : 0.28)
            ?? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
        content
            .padding(padding ?? EdgeInsets())
            .frame(maxWidth: .infinity, alignment: alignment)
            .background(AppColors.cardBackground, in: shape)
            .overlay(shape.stroke(stroke, lineWidth: highlight != nil ? 1.15 : 0.75))
            .shadow(color: Color.black.opacity(hasShadow && colorScheme != .dark ? 0.045 : 0), radius: hasShadow ? 12 : 0, y: hasShadow ? 4 : 0)
    }
}

extension View {
    func meElevatedCard(
        cornerRadius: CGFloat = 20,
        alignment: Alignment = .leading,
        highlight: Color? = nil,
        padding: EdgeInsets? = EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16),
        shadow: Bool = true
    ) -> some View {
        modifier(MeElevatedCardModifier(cornerRadius: cornerRadius, alignment: alignment, highlight: highlight, padding: padding, hasShadow: shadow))
    }

    func meSettingsList(maxWidth: CGFloat? = 700) -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: maxWidth ?? .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.background.ignoresSafeArea())
    }
}

struct MeCardScrollPage<Content: View>: View {
    let titleKey: String
    var maxWidth: CGFloat = 680
    var spacing: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: maxWidth)
                .frame(maxWidth: .infinity)
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(meL10n(titleKey))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.locale, AppAppearancePreferences.locale)
    }
}
