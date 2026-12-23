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
    private static var hasAutoShownPaywall = false

    private var goalSummaryText: String {
        let base = meL10n("home_minutes", dailyGoalMinutes)
        guard reminderEnabled else { return base }
        return "\(base) · \(String(format: "%02d:%02d", ReadingPreferences.reminderHour, ReadingPreferences.reminderMinute))"
    }

    private var ttsRateSummary: String {
        let ratio = Double(TTSPreferences().rate / AVSpeechUtteranceDefaultSpeechRate)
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
        List {
            proSection
            readingExperienceSection
            syncAndAppearanceSection
            supportAndAboutSection
            debugSection
            versionFooterSection
        }
        .meSettingsList()
        .listSectionSpacing(14)
        .contentMargins(.top, 6, for: .scrollContent)
        .contentMargins(.bottom, 28, for: .scrollContent)
        .navigationTitle(meL10n("settings_title"))
        .navigationBarTitleDisplayMode(.inline)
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
            }
        }
        #endif
        if activeSheet != nil { Self.hasAutoShownPaywall = true }
    }

    // MARK: - Sections

    private func sectionHeader(_ key: String) -> some View {
        Text(meL10n(key))
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(AppColors.secondaryText)
            .textCase(nil)
    }

    private func navRow<Destination: View>(
        icon: String, color: Color, titleKey: String, trailing: String? = nil,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            LazyView(destination()).navigationBarTitleDisplayMode(.inline)
        } label: {
            MeRow(icon: icon, iconColor: color, title: meL10n(titleKey), trailingText: trailing)
        }
    }

    private var readingExperienceSection: some View {
        Section {
            Toggle(isOn: $launchDirectlyToReader) {
                MeRow(icon: "bolt.fill", iconColor: AppColors.accentBlue,
                      title: meL10n("settings_launch_to_reader"), subtitle: meL10n("settings_launch_to_reader_subtitle"))
            }
            .tint(AppColors.actionFill)

            navRow(icon: "target", color: AppColors.accentBlue, titleKey: "settings_goal_reminder", trailing: goalSummaryText) {
                ReadingGoalSettingsView()
            }
            Toggle(isOn: notificationPermissionBinding) {
                MeRow(
                    icon: "bell.badge.fill", iconColor: .red,
                    title: meL10n("settings_notifications_title"),
                    subtitle: notificationPermissionSubtitle
                )
            }
            .tint(AppColors.actionFill)
            navRow(icon: "waveform", color: .indigo, titleKey: "settings_tts_voice", trailing: ttsRateSummary) {
                TTSSettingsView()
            }
            navRow(icon: "square.stack.3d.up.fill", color: AppColors.accentBlue, titleKey: "settings_shortcuts_title") {
                ShortcutsGuideView()
            }
            if #available(iOS 26.0, macCatalyst 26.0, *) {
                MeActionRow(
                    icon: "sparkles", iconColor: .purple,
                    title: meL10n("ai_badge_apple_intelligence"),
                    trailingText: intelligenceRowTrailing
                ) {
                    meImpact()
                    intelligenceEngine.refreshAvailability(prewarm: true)
                    showIntelligenceStatusAlert = true
                }
            }
        } header: { sectionHeader("settings_reading_section") }
    }

    private var syncAndAppearanceSection: some View {
        Section {
            if proPurchase.hasProAccess {
                NavigationLink {
                    CloudSyncSettingsView(service: AppModule.shared?.cloudSync).navigationBarTitleDisplayMode(.inline)
                } label: {
                    CloudSyncRow(locked: false, isEnabled: CloudSyncPreferences.isEnabled)
                }
            } else {
                Button { activeSheet = .paywall(.cloudSync, "settings_cloud_sync") } label: {
                    CloudSyncRow(locked: true, isEnabled: false)
                }
                .buttonStyle(.plain)
            }

            MeActionRow(
                icon: "globe", iconColor: AppColors.accentBlue, title: meL10n("settings_language"),
                trailingText: AppAppearancePreferences.language.localizedName,
                disclosure: MeChevron(systemName: "arrow.up.forward", size: 12), spacing: 6
            ) {
                meImpact()
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }

            Picker(selection: themeBinding) {
                ForEach(AppTheme.allCases) { Text($0.localizedName).tag($0.rawValue) }
            } label: {
                MeRow(icon: "circle.lefthalf.filled", iconColor: .indigo, title: meL10n("settings_theme"))
            }
            .tint(AppColors.secondaryText)
        } header: { sectionHeader("settings_sync_appearance_section") }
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
        }
    }

    private func proStudyBanner(title: String, line: String, showsChevron: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ProStudyWords(title: title, line: line)
                if showsChevron { MeChevron(tint: .white.opacity(0.8)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(ProStudyBackground())
    }

    @ViewBuilder
    private var proSection: some View {
        if proPurchase.hasPaidProAccess {
            Section {
                proStudyBanner(title: "paywall_success_title", line: proLine, showsChevron: false) {
                    activeSheet = .proStatus("settings_pro_card")
                }
                ProEntitlementCard(subscriptionStatus: proPurchase.subscriptionStatus) {
                    activeSheet = .proStatus("settings_pro_card")
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                offerRow
            }
        } else if proPurchase.isWelcomeOfferActive, let remaining = proPurchase.welcomeOfferState.remainingTimeText() {
            Section {
                proStudyBanner(title: "welcome_offer_settings_title", line: meL10n("welcome_offer_settings_body", remaining), showsChevron: true) {
                    Task { @MainActor in
                        if let offer = await proPurchase.resolveWelcomeSpecialOffer(activateIfEligible: false) {
                            activeSheet = .rescueOffer(offer, "settings_welcome_offer_card", clearOnSuccess: true)
                        } else {
                            activeSheet = .paywall(.general, "settings_welcome_offer_card")
                        }
                    }
                }
            }
        } else {
            Section {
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
            Section {
                Picker(selection: Binding(get: { proPurchase.overrideMode }, set: { proPurchase.setOverrideMode($0) })) {
                    ForEach(ProAccessOverride.allCases) { Text($0.localizedTitle).tag($0) }
                } label: {
                    MeRow(icon: "wrench.and.screwdriver.fill", iconColor: .purple, title: meL10n("settings_pro_status_switch"))
                }

                Picker(selection: Binding(get: { proPurchase.paywallExperimentOverride }, set: { proPurchase.setPaywallExperimentOverride($0) })) {
                    ForEach(PaywallExperimentOverride.allCases) { Text($0.localizedTitle).tag($0) }
                } label: {
                    MeRow(icon: "flask.fill", iconColor: AppColors.accentTeal,
                          title: meL10n("paywall_ab_settings_title"), subtitle: paywallABDebugSummary)
                }

                if proPurchase.isWelcomeOfferActive {
                    Button { proPurchase.expireWelcomeOfferNowForTesting() } label: {
                        MeRow(icon: "hourglass.bottomhalf.filled", iconColor: .orange, title: meL10n("settings_debug_expire_welcome_offer"))
                    }
                    .buttonStyle(.plain)
                }
                if proPurchase.paywallExperimentVariant == .welcomeSpecialOffer {
                    Button { proPurchase.resetWelcomeOfferForTesting() } label: {
                        MeRow(icon: "clock.arrow.circlepath", iconColor: AppColors.accentBlue, title: meL10n("settings_debug_reset_welcome_offer"))
                    }
                    .buttonStyle(.plain)
                }

                MeActionRow(icon: "cart.fill", iconColor: AppColors.accentBlue, title: meL10n("settings_open_paywall")) {
                    activeSheet = .paywall(.general, "settings_upgrade_row")
                }
                #if DEBUG
                MeActionRow(icon: "sparkles", iconColor: .orange, title: meL10n("settings_debug_preview_welcome_offer")) {
                    activeSheet = .rescueOffer(ProOfferBuilder.debugPreviewOffer(kind: .welcomeSpecialOffer), "debug_welcome_preview", clearOnSuccess: false)
                }
                MeActionRow(icon: "tag.fill", iconColor: AppColors.accentTeal, title: meL10n("settings_debug_preview_rescue")) {
                    activeSheet = .rescueOffer(ProOfferBuilder.debugPreviewOffer(kind: .abandonedCheckoutRescue), "debug_preview", clearOnSuccess: false)
                }
                MeActionRow(icon: "arrow.triangle.2.circlepath", iconColor: .orange, title: meL10n("settings_debug_preview_retention")) {
                    activeSheet = .proStatus("debug_preview")
                }
                MeActionRow(icon: "applewatch.radiowaves.left.and.right", iconColor: AppColors.accentBlue, title: meL10n("settings_debug_preview_whats_new")) {
                    activeSheet = .whatsNewPreview
                }
                #endif

                Toggle(isOn: Binding(get: { intelligenceEngine.simulationEnabled }, set: { intelligenceEngine.setSimulationEnabled($0) })) {
                    MeRow(icon: "sparkles", iconColor: AppColors.accentBlue,
                          title: meL10n("settings_debug_simulate_ai"), subtitle: nativeIntelligenceStatusText)
                }
                .tint(AppColors.actionFill)

                Button(role: .destructive) { proPurchase.resetLocalPurchaseState() } label: {
                    MeRow(icon: "arrow.counterclockwise", iconColor: .red, title: meL10n("settings_reset_purchase_cache"))
                }
            } header: {
                sectionHeader("settings_developer_testing_section")
            } footer: {
                Text(meL10n("settings_developer_testing_footer"))
            }
        }
    }

    private var supportAndAboutSection: some View {
        Section {
            MeActionRow(
                icon: "sparkles", iconColor: AppColors.accentBlue,
                title: meL10n("guide_sheet_title"), subtitle: meL10n("guide_settings_row_subtitle"),
                disclosure: MeChevron(size: 12, tint: AppColors.tertiaryText), spacing: 12
            ) {
                meImpact()
                activeSheet = .pageTurnGuide
            }

            navRow(icon: "envelope.fill", color: AppColors.accentBlue, titleKey: "settings_feedback_section") { FeedbackView() }
            MeActionRow(icon: "star.bubble.fill", iconColor: .orange, title: meL10n("settings_rate_app"), action: AppStoreReviewLink.open)
            MeActionRow(icon: "square.and.arrow.up", iconColor: AppColors.accentBlue, title: meL10n("settings_share_app")) {
                activeSheet = .share
            }
            navRow(icon: "info.circle.fill", color: .secondary, titleKey: "settings_about") {
                AboutDetailView().navigationTitle(meL10n("settings_about"))
            }
        } header: { sectionHeader("settings_support_about_section") }
    }

    private var versionFooterSection: some View {
        Section {
            VStack(spacing: 4) {
                Text("PagePilot \(Bundle.main.appVersion)")
                    .font(.system(size: 12.5, weight: .semibold, design: .serif))
                    .foregroundStyle(AppColors.secondaryText)
                Text(meL10n("about_tagline"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppColors.tertiaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .padding(.bottom, 12)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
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

    var body: some View {
        List {
            Section {
                VStack(spacing: 16) {
                    VStack(spacing: 4) {
                        Text(meL10n("home_minutes", dailyGoalMinutes))
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppColors.primaryText)
                        Text(meL10n("settings_daily_goal"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    .padding(.top, 6)

                    HStack(spacing: 8) {
                        ForEach([15, 30, 45, 60], id: \.self) { preset in
                            let isSelected = dailyGoalMinutes == preset
                            Button {
                                meImpact()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { dailyGoalMinutes = preset }
                            } label: {
                                Text(meL10n("home_minutes", preset))
                                    .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.primaryText)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(
                                        isSelected ? AnyShapeStyle(AppColors.primaryButtonFill)
                                            : AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Stepper(value: $dailyGoalMinutes, in: ReadingPreferences.dailyGoalRange, step: 5) {
                        Text(meL10n("settings_goal_presets")).font(.system(size: 14, weight: .medium)).foregroundStyle(AppColors.secondaryText)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Toggle(isOn: $reminderEnabled) {
                    MeRow(icon: "bell.fill", iconColor: .orange, title: meL10n("settings_reminder"))
                }
                .tint(AppColors.actionFill)
                if reminderEnabled {
                    DatePicker(meL10n("settings_reminder_time"), selection: reminderTimeBinding, displayedComponents: .hourAndMinute)
                }
            } footer: {
                if reminderEnabled { Text(meL10n("settings_reminder_footer")) }
            }
        }
        .meSettingsList()
        .navigationTitle(meL10n("settings_goal_reminder"))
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
            MeIconBadge(icon: icon, tint: iconColor)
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
    @State private var safariURL: IdentifiableURL?
    @State private var versionTapCount = 0
    @State private var showDeveloperModeAlert = false
    @ObservedObject private var proPurchase = ProPurchaseManager.shared

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "book.pages.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 68, height: 68)
                        .background(AppColors.accentGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: AppColors.accentBlue.opacity(0.26), radius: 14, y: 6)
                    Text("PagePilot").font(.system(size: 22, weight: .bold, design: .serif)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n("about_tagline"))
                        .font(.system(size: 13))
                        .foregroundStyle(AppColors.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .listRowBackground(Color.clear)

            Section {
                infoRow(icon: "number", titleKey: "settings_version", value: "\(Bundle.main.appVersion) (\(Bundle.main.buildVersion))")
                    .contentShape(Rectangle())
                    .onTapGesture {
                        versionTapCount += 1
                        if versionTapCount >= 5 {
                            versionTapCount = 0
                            proPurchase.toggleDeveloperMode()
                            showDeveloperModeAlert = true
                        }
                    }
                infoRow(icon: "doc.text", titleKey: "settings_icp_filing", value: "浙ICP备2026041359号-1A")
            }

            Section {
                MeActionRow(icon: "lock.shield", iconColor: AppColors.accentBlue, title: meL10n("paywall_privacy_policy")) {
                    safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/privacy.html")!)
                }
                MeActionRow(icon: "doc.text", iconColor: AppColors.accentBlue, title: meL10n("paywall_terms_of_use")) {
                    safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/terms.html")!)
                }
            }
        }
        .meSettingsList()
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
