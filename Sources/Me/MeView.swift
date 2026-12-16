//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import ObjectiveC
import SafariServices
import SwiftUI

// MARK: - Root Me View

struct MeView: View {
    @AppStorage(AppAppearancePreferences.Keys.language) private var selectedLanguage = AppAppearancePreferences.language.rawValue
    @AppStorage(AppAppearancePreferences.Keys.theme) private var selectedTheme = AppTheme.system.rawValue
    @AppStorage(ReadingPreferences.Keys.dailyGoalMinutes) private var dailyGoalMinutes = ReadingPreferences.defaultDailyGoalMinutes
    @AppStorage(ReadingPreferences.Keys.reminderEnabled) private var reminderEnabled = ReadingPreferences.defaultReminderEnabled
    @AppStorage(ReadingPreferences.Keys.launchDirectlyToReader) private var launchDirectlyToReader = ReadingPreferences.defaultLaunchDirectlyToReader
    @Environment(\.colorScheme) private var colorScheme
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var showPaywall = false
    @State private var showPageTurnGuide = false
    @State private var showManageSubscription = false
    @State private var proactiveOffer: ProResolvedOffer?
    @State private var presentingProactiveOffer: ProResolvedOffer?
    #if DEBUG
    @State private var debugRescuePreviewOffer: ProResolvedOffer?
    @State private var showDebugRetentionPreview = false
    #endif
    @State private var paywallContext: PaywallContext = .general
    @State private var paywallSource = "settings_upgrade_row"
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var intelligenceEngine = ReadingIntelligenceEngine.shared
    private static var hasAutoShownPaywall = false

    private var goalSummaryText: String {
        let base = String(format: NSLocalizedString("home_minutes", comment: ""), dailyGoalMinutes)
        if reminderEnabled {
            let time = String(format: "%02d:%02d", ReadingPreferences.reminderHour, ReadingPreferences.reminderMinute)
            return "\(base) · \(time)"
        }
        return base
    }

    private var ttsRateSummary: String {
        let ratio = Double(TTSPreferences().rate / AVSpeechUtteranceDefaultSpeechRate)
        return String(format: "%.1f×", max(0.5, min(2.0, ratio)))
    }

    private var nativeIntelligenceStatusText: String {
        switch intelligenceEngine.nativeAvailability {
        case .available:
            return NSLocalizedString("ai_status_native_available", comment: "")
        case .simulated:
            return NSLocalizedString("ai_badge_simulated_preview", comment: "")
        case .unavailable(let reason):
            return reason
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
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 6, for: .scrollContent)
        .contentMargins(.bottom, 28, for: .scrollContent)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(NSLocalizedString("settings_title", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: paywallContext, analyticsSource: paywallSource)
        }
        .sheet(isPresented: $showPageTurnGuide) {
            PageTurnGuideView(initialTopic: .watch)
                .appSheetStyle(.content)
        }
        .sheet(isPresented: $showManageSubscription) {
            ProStatusView(source: "settings_pro_card")
        }
        .sheet(item: $presentingProactiveOffer) { offer in
            AbandonedCheckoutRescueSheet(
                offer: offer,
                analyticsSource: "settings_winback",
                onPurchaseSuccess: {
                    proactiveOffer = nil
                }
            )
        }
        #if DEBUG
        .sheet(item: $debugRescuePreviewOffer) { offer in
            AbandonedCheckoutRescueSheet(
                offer: offer,
                analyticsSource: "debug_preview",
                onPurchaseSuccess: {}
            )
        }
        .sheet(isPresented: $showDebugRetentionPreview) {
            ProStatusView(source: "debug_preview")
        }
        #endif
        .task {
            let status = await ProPurchaseManager.shared.refreshSubscriptionStatus(forceRefresh: false)
            if status.isCancelledPendingExpiry {
                proactiveOffer = await ProPurchaseManager.shared.resolveCancelRetentionOffer(forceRefresh: false)
            } else if status.isLapsedSubscriber {
                proactiveOffer = await ProPurchaseManager.shared.resolveWinBackOffer()
            } else {
                proactiveOffer = nil
            }
        }
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-ShowPaywall") && !Self.hasAutoShownPaywall {
                Self.hasAutoShownPaywall = true
                showPaywall = true
            }
            #if DEBUG
            if args.contains("-ShowRescueOfferPreview") && !Self.hasAutoShownPaywall {
                Self.hasAutoShownPaywall = true
                debugRescuePreviewOffer = ProOfferBuilder.debugPreviewOffer(kind: .abandonedCheckoutRescue)
            } else if args.contains("-ShowManageSubscriptionPreview") && !Self.hasAutoShownPaywall {
                Self.hasAutoShownPaywall = true
                showDebugRetentionPreview = true
            }
            #endif
        }
    }

    // MARK: - Sections

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(AppColors.secondaryText)
            .textCase(nil)
    }

    private var readingExperienceSection: some View {
        Section {
            Toggle(isOn: $launchDirectlyToReader) {
                MeRow(
                    icon: "bolt.fill",
                    iconColor: AppColors.accentBlue,
                    title: NSLocalizedString("settings_launch_to_reader", comment: ""),
                    subtitle: NSLocalizedString("settings_launch_to_reader_subtitle", comment: "")
                )
            }
            .tint(AppColors.actionFill)

            NavigationLink {
                LazyView(ReadingGoalSettingsView())
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                MeRow(
                    icon: "target",
                    iconColor: AppColors.accentBlue,
                    title: NSLocalizedString("settings_goal_reminder", comment: ""),
                    trailingText: goalSummaryText
                )
            }

            NavigationLink {
                LazyView(TTSSettingsView())
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                MeRow(
                    icon: "waveform",
                    iconColor: .indigo,
                    title: NSLocalizedString("settings_tts_voice", comment: ""),
                    trailingText: ttsRateSummary
                )
            }

            NavigationLink {
                LazyView(ShortcutsGuideView())
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                MeRow(
                    icon: "square.stack.3d.up.fill",
                    iconColor: AppColors.accentBlue,
                    title: NSLocalizedString("settings_shortcuts_title", comment: "")
                )
            }
        } header: {
            sectionHeader(NSLocalizedString("settings_reading_section", comment: ""))
        }
    }

    private var syncAndAppearanceSection: some View {
        Section {
            if proPurchase.hasProAccess {
                NavigationLink {
                    CloudSyncSettingsView(service: AppModule.shared?.cloudSync)
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    CloudSyncRow(
                        showsChevron: false,
                        showsProBadge: false,
                        isEnabled: CloudSyncPreferences.isEnabled
                    )
                }
            } else {
                Button {
                    paywallContext = .cloudSync
                    paywallSource = "settings_cloud_sync"
                    showPaywall = true
                } label: {
                    CloudSyncRow(
                        showsChevron: true,
                        showsProBadge: true,
                        isEnabled: false
                    )
                }
                .buttonStyle(.plain)
            }

            Picker(selection: languageBinding) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.localizedName).tag(language.rawValue)
                }
            } label: {
                MeRow(
                    icon: "globe",
                    iconColor: AppColors.accentBlue,
                    title: NSLocalizedString("settings_language", comment: "")
                )
            }
            .tint(AppColors.secondaryText)

            Picker(selection: themeBinding) {
                ForEach(AppTheme.allCases) { theme in
                    Text(theme.localizedName).tag(theme.rawValue)
                }
            } label: {
                MeRow(
                    icon: "circle.lefthalf.filled",
                    iconColor: .indigo,
                    title: NSLocalizedString("settings_theme", comment: "")
                )
            }
            .tint(AppColors.secondaryText)
        } header: {
            sectionHeader(NSLocalizedString("settings_sync_appearance_section", comment: ""))
        }
    }

    /// Until when, while that is not settled
    private var proLine: String {
        let status = proPurchase.subscriptionStatus
        guard status.isAutoRenewingSubscription, status.isInTrial || !status.willRenew, let end = status.expirationDate else {
            return CloudSyncL10n.text("pro_settings_active_body")
        }
        return String(format: NSLocalizedString(status.willRenew ? "pro_trial_until" : "pro_until", comment: ""), end.dayText)
    }

    /// The lower price for people whose Pro ends or has ended, while the store has one
    @ViewBuilder
    private var offerRow: some View {
        let status = proPurchase.subscriptionStatus
        if status.isCancelledPendingExpiry || status.isLapsedSubscriber, let offer = proactiveOffer {
            Button { presentingProactiveOffer = offer } label: {
                HStack {
                    MeRow(
                        icon: "tag.fill",
                        iconColor: AppColors.accentBlue,
                        title: NSLocalizedString("rescue_offer_title", comment: ""),
                        trailingText: String(format: NSLocalizedString("rescue_offer_badge_format", comment: ""), offer.savingsPercent)
                    )
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var proSection: some View {
        if proPurchase.hasProAccess {
            Section {
                Button { showManageSubscription = true } label: {
                    ProStudyWords(title: "paywall_success_title", line: proLine)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(ProStudyBackground())

                ProEntitlementCard(
                    subscriptionStatus: proPurchase.subscriptionStatus,
                    onManageSubscription: {
                        showManageSubscription = true
                    }
                )
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

                offerRow
            }
        } else {
            Section {
                Button(action: {
                    paywallContext = .general
                    paywallSource = "settings_upgrade_row"
                    showPaywall = true
                }) {
                    HStack(spacing: 14) {
                        ProStudyWords(title: "paywall_title", line: CloudSyncL10n.text("pro_settings_upgrade_body"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(ProStudyBackground())

                offerRow
            }
        }
    }

    @ViewBuilder
    private var debugSection: some View {
        if proPurchase.isDeveloperModeEnabled {
            Section {
                Picker(
                    selection: Binding(
                        get: { proPurchase.overrideMode },
                        set: { proPurchase.setOverrideMode($0) }
                    )
                ) {
                    ForEach(ProAccessOverride.allCases) { mode in
                        Text(mode.localizedTitle).tag(mode)
                    }
                } label: {
                    MeRow(
                        icon: "wrench.and.screwdriver.fill",
                        iconColor: .purple,
                        title: NSLocalizedString("settings_pro_status_switch", comment: "")
                    )
                }

                Button(action: {
                    paywallContext = .general
                    showPaywall = true
                }) {
                    HStack {
                        MeRow(
                            icon: "cart.fill",
                            iconColor: AppColors.accentBlue,
                            title: NSLocalizedString("settings_open_paywall", comment: "")
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                #if DEBUG
                Button(action: {
                    debugRescuePreviewOffer = ProOfferBuilder.debugPreviewOffer(kind: .abandonedCheckoutRescue)
                }) {
                    HStack {
                        MeRow(
                            icon: "tag.fill",
                            iconColor: AppColors.accentTeal,
                            title: NSLocalizedString("settings_debug_preview_rescue", comment: "")
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: {
                    showDebugRetentionPreview = true
                }) {
                    HStack {
                        MeRow(
                            icon: "arrow.triangle.2.circlepath",
                            iconColor: .orange,
                            title: NSLocalizedString("settings_debug_preview_retention", comment: "")
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                #endif

                Toggle(
                    isOn: Binding(
                        get: { intelligenceEngine.simulationEnabled },
                        set: { intelligenceEngine.setSimulationEnabled($0) }
                    )
                ) {
                    MeRow(
                        icon: "sparkles",
                        iconColor: AppColors.accentBlue,
                        title: NSLocalizedString("settings_debug_simulate_ai", comment: ""),
                        subtitle: nativeIntelligenceStatusText
                    )
                }
                .tint(AppColors.actionFill)

                Button(role: .destructive, action: {
                    proPurchase.resetLocalPurchaseState()
                }) {
                    MeRow(
                        icon: "arrow.counterclockwise",
                        iconColor: .red,
                        title: NSLocalizedString("settings_reset_purchase_cache", comment: "")
                    )
                }
            } header: {
                sectionHeader(NSLocalizedString("settings_developer_testing_section", comment: ""))
            } footer: {
                Text(NSLocalizedString("settings_developer_testing_footer", comment: ""))
            }
        }
    }

    private var supportAndAboutSection: some View {
        Section {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showPageTurnGuide = true
            } label: {
                HStack(spacing: 12) {
                    MeRow(
                        icon: "sparkles",
                        iconColor: AppColors.accentBlue,
                        title: NSLocalizedString("guide_sheet_title", comment: ""),
                        subtitle: NSLocalizedString("guide_settings_row_subtitle", comment: "")
                    )
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.tertiaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            NavigationLink {
                FeedbackView()
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                MeRow(
                    icon: "envelope.fill",
                    iconColor: AppColors.accentBlue,
                    title: NSLocalizedString("settings_feedback_section", comment: "")
                )
            }

            RateAppRow()
            ShareAppRow()

            NavigationLink {
                AboutDetailView()
                    .navigationTitle(NSLocalizedString("settings_about", comment: ""))
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                MeRow(
                    icon: "info.circle.fill",
                    iconColor: .secondary,
                    title: NSLocalizedString("settings_about", comment: "")
                )
            }
        } header: {
            sectionHeader(NSLocalizedString("settings_support_about_section", comment: ""))
        }
    }

    private var versionFooterSection: some View {
        Section {
            VStack(spacing: 4) {
                Text("PagePilot \(Bundle.main.appVersion)")
                    .font(.system(size: 12.5, weight: .semibold, design: .serif))
                    .foregroundStyle(AppColors.secondaryText)
                Text(NSLocalizedString("about_tagline", comment: ""))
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

    private var languageBinding: Binding<String> {
        Binding(
            get: { selectedLanguage },
            set: { newValue in
                selectedLanguage = newValue
                AppAppearancePreferences.language = AppLanguage(rawValue: newValue) ?? .english
            }
        )
    }

    private var themeBinding: Binding<String> {
        Binding(
            get: { selectedTheme },
            set: { newValue in
                selectedTheme = newValue
                AppAppearancePreferences.theme = AppTheme(rawValue: newValue) ?? .system
            }
        )
    }

}

// MARK: - Reading Goal & Reminder

private struct ReadingGoalSettingsView: View {
    @AppStorage(ReadingPreferences.Keys.dailyGoalMinutes) private var dailyGoalMinutes = ReadingPreferences.defaultDailyGoalMinutes
    @AppStorage(ReadingPreferences.Keys.reminderEnabled) private var reminderEnabled = ReadingPreferences.defaultReminderEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var showNotificationDeniedAlert = false

    private let quickPresets = [15, 30, 45, 60]

    var body: some View {
        List {
            Section {
                VStack(spacing: 16) {
                    VStack(spacing: 4) {
                        Text(String(format: NSLocalizedString("home_minutes", comment: ""), dailyGoalMinutes))
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(AppColors.primaryText)

                        Text(NSLocalizedString("settings_daily_goal", comment: ""))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    .padding(.top, 6)

                    HStack(spacing: 8) {
                        ForEach(quickPresets, id: \.self) { preset in
                            let isSelected = dailyGoalMinutes == preset
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                    dailyGoalMinutes = preset
                                }
                            } label: {
                                Text(String(format: NSLocalizedString("home_minutes", comment: ""), preset))
                                    .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.primaryText)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(
                                        isSelected
                                            ? AnyShapeStyle(AppColors.primaryButtonFill)
                                            : AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Stepper(
                        value: $dailyGoalMinutes,
                        in: ReadingPreferences.dailyGoalRange,
                        step: 5
                    ) {
                        Text(NSLocalizedString("settings_goal_presets", comment: ""))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Toggle(isOn: $reminderEnabled) {
                    MeRow(
                        icon: "bell.fill",
                        iconColor: .orange,
                        title: NSLocalizedString("settings_reminder", comment: "")
                    )
                }
                .tint(AppColors.actionFill)

                if reminderEnabled {
                    DatePicker(
                        NSLocalizedString("settings_reminder_time", comment: ""),
                        selection: reminderTimeBinding,
                        displayedComponents: .hourAndMinute
                    )
                }
            } footer: {
                if reminderEnabled {
                    Text(NSLocalizedString("settings_reminder_footer", comment: ""))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(NSLocalizedString("settings_goal_reminder", comment: ""))
        .alert(
            NSLocalizedString("settings_reminder_denied_title", comment: ""),
            isPresented: $showNotificationDeniedAlert
        ) {
            Button(NSLocalizedString("cancel_button", comment: ""), role: .cancel) {}
            Button(NSLocalizedString("settings_reminder_open_settings", comment: "")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } message: {
            Text(NSLocalizedString("settings_reminder_denied_body", comment: ""))
        }
        .onChange(of: dailyGoalMinutes) { _, newValue in
            NotificationCenter.default.post(name: ReadingPreferences.dailyGoalDidChange, object: newValue)
        }
        .onChange(of: reminderEnabled) { _, newValue in
            Task {
                if newValue {
                    ensureReminderTimeDefaults()
                    let granted = await ReadingReminderScheduler.shared.requestAuthorization(source: "settings")
                    if granted {
                        await ReadingReminderScheduler.shared.reschedule()
                    } else {
                        await MainActor.run {
                            reminderEnabled = false
                            showNotificationDeniedAlert = true
                        }
                    }
                } else {
                    await ReadingReminderScheduler.shared.reschedule()
                }
            }
        }
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                var components = DateComponents()
                components.hour = ReadingPreferences.reminderHour
                components.minute = ReadingPreferences.reminderMinute
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { newValue in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                ReadingPreferences.reminderHour = components.hour ?? ReadingPreferences.defaultReminderHour
                ReadingPreferences.reminderMinute = components.minute ?? ReadingPreferences.defaultReminderMinute
                Task { await ReadingReminderScheduler.shared.reschedule() }
            }
        )
    }

    private func ensureReminderTimeDefaults() {
        if UserDefaults.standard.object(forKey: ReadingPreferences.Keys.reminderHour) == nil {
            ReadingPreferences.reminderHour = ReadingPreferences.defaultReminderHour
        }
        if UserDefaults.standard.object(forKey: ReadingPreferences.Keys.reminderMinute) == nil {
            ReadingPreferences.reminderMinute = ReadingPreferences.defaultReminderMinute
        }
    }
}

private struct CloudSyncRow: View {
    let showsChevron: Bool
    let showsProBadge: Bool
    let isEnabled: Bool

    var body: some View {
        HStack(spacing: 12) {
            MeRow(
                icon: "icloud.fill",
                iconColor: AppColors.accentBlue,
                title: CloudSyncL10n.text("cloud_sync_section"),
                trailingText: showsProBadge
                    ? nil
                    : NSLocalizedString(isEnabled ? "settings_status_on" : "settings_status_off", comment: ""),
                trailingTint: (!showsProBadge && isEnabled) ? AppColors.accentTeal : nil
            )
            if showsProBadge {
                Spacer(minLength: 8)
                ProBadge()
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(AppColors.horizontalGradient)
            .clipShape(Capsule())
    }
}

// MARK: - App Appearance Preferences

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case spanish = "es"
    case french = "fr"
    case german = "de"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .english:
            return NSLocalizedString("settings_language_english", comment: "")
        case .simplifiedChinese:
            return NSLocalizedString("settings_language_chinese", comment: "")
        case .spanish:
            return NSLocalizedString("settings_language_spanish", comment: "")
        case .french:
            return NSLocalizedString("settings_language_french", comment: "")
        case .german:
            return NSLocalizedString("settings_language_german", comment: "")
        }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .system:
            return NSLocalizedString("settings_theme_system", comment: "")
        case .light:
            return NSLocalizedString("settings_theme_light", comment: "")
        case .dark:
            return NSLocalizedString("settings_theme_dark", comment: "")
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system:
            return .unspecified
        case .light:
            return .light
        case .dark:
            return .dark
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

    static var language: AppLanguage {
        get {
            if let raw = UserDefaults.standard.string(forKey: Keys.language),
               let language = AppLanguage(rawValue: raw) {
                return language
            }
            let preferredLanguage = Locale.preferredLanguages.first ?? ""
            if preferredLanguage.hasPrefix("zh") {
                return .simplifiedChinese
            }
            if preferredLanguage.hasPrefix("es") {
                return .spanish
            }
            if preferredLanguage.hasPrefix("fr") {
                return .french
            }
            if preferredLanguage.hasPrefix("de") {
                return .german
            }
            return .english
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Keys.language)
            NotificationCenter.default.post(name: languageDidChange, object: newValue)
        }
    }

    static var theme: AppTheme {
        get {
            if let raw = UserDefaults.standard.string(forKey: Keys.theme),
               let theme = AppTheme(rawValue: raw) {
                return theme
            }
            return .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Keys.theme)
            NotificationCenter.default.post(name: themeDidChange, object: newValue)
        }
    }

    static func configureLocalization() {
        Bundle.installAppLanguageOverride()
    }

    static func applyTheme(to window: UIWindow?) {
        window?.overrideUserInterfaceStyle = theme.interfaceStyle
    }

    static var locale: Locale {
        Locale(identifier: language.rawValue)
    }
}

private extension Bundle {
    static func installAppLanguageOverride() {
        _ = appLanguageOverrideInstalled
    }

    static let appLanguageOverrideInstalled: Void = {
        guard
            let original = class_getInstanceMethod(Bundle.self, #selector(Bundle.localizedString(forKey:value:table:))),
            let replacement = class_getInstanceMethod(Bundle.self, #selector(Bundle.appLocalizedString(forKey:value:table:)))
        else { return }

        method_exchangeImplementations(original, replacement)
    }()

    @objc func appLocalizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        guard self == Bundle.main,
              let path = Bundle.main.path(forResource: AppAppearancePreferences.language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path)
        else {
            return appLocalizedString(forKey: key, value: value, table: tableName)
        }

        let sentinel = "\u{FFFF}__PAGEPILOT_MISSING__"
        let localized = bundle.appLocalizedString(forKey: key, value: sentinel, table: tableName)
        if localized != sentinel {
            return localized
        }
        if AppAppearancePreferences.language != .english,
           let enPath = Bundle.main.path(forResource: AppLanguage.english.rawValue, ofType: "lproj"),
           let enBundle = Bundle(path: enPath) {
            let fallback = enBundle.appLocalizedString(forKey: key, value: sentinel, table: tableName)
            if fallback != sentinel {
                return fallback
            }
        }
        if let value, !value.isEmpty {
            return value
        }
        return key
    }
}

// MARK: - Pro Entitlement Card

private struct ProStudyWords: View {
    let title: String
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("settings_pro_unlocked")
                .font(.system(.footnote, design: .serif, weight: .semibold))
                .opacity(0.8)
            Text(NSLocalizedString(title, comment: "").replacingOccurrences(of: "，", with: "，\n"))
                .font(.serifTitle(size: 20))
            Text(line.replacingOccurrences(of: "，", with: "，\n"))
                .font(.footnote)
                .opacity(0.8)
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

/// The study of the paywall. It is dark where the words are.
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

/// Presents owned Pro benefits as a reading perk block inside a normal Me-tab section
/// (same width as other list rows — no nested card inset).
private struct ProEntitlementCard: View {
    @Environment(\.colorScheme) private var colorScheme

    let subscriptionStatus: ProSubscriptionStatus
    let onManageSubscription: () -> Void

    private var benefits: [(icon: String, title: String)] {
        [
            ("icloud.fill", CloudSyncL10n.text("cloud_sync_section")),
            ("books.vertical.fill", NSLocalizedString("settings_pro_benefit_library", comment: "")),
            ("highlighter", NSLocalizedString("settings_pro_benefit_notes", comment: "")),
            ("ipad.and.iphone", NSLocalizedString("settings_pro_benefit_watch", comment: "")),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(benefits.enumerated()), id: \.offset) { _, benefit in
                    VStack(spacing: 4) {
                        Image(systemName: benefit.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppColors.accentBlue)
                            .frame(width: 28, height: 28)
                            .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.2 : 0.12))
                            .clipShape(Circle())

                        Text(benefit.title)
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

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onManageSubscription()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "creditcard")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AppColors.secondaryText)
                        Text(NSLocalizedString("manage_subscription_button", comment: ""))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppColors.tertiaryText)
                    }
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Reusable Row

private struct MeRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    var trailingText: String? = nil
    var trailingTint: Color? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(iconColor.opacity(0.13))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                }
            }

            if let trailingText {
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    if let trailingTint {
                        Circle()
                            .fill(trailingTint)
                            .frame(width: 6, height: 6)
                    }
                    Text(trailingText)
                        .font(.system(size: 14, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(trailingTint ?? .secondary)
                        .lineLimit(1)
                }
                // The name may take a second line, the value is never cut.
                .layoutPriority(1)
            }
        }
        .padding(.vertical, subtitle == nil ? 0 : 2)
    }
}

// MARK: - Rate App

private struct RateAppRow: View {
    var body: some View {
        Button(action: AppStoreReviewLink.open) {
            HStack {
                MeRow(
                    icon: "star.bubble.fill",
                    iconColor: .orange,
                    title: NSLocalizedString("settings_rate_app", comment: "")
                )
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private enum AppStoreReviewLink {
    private static let nativeURL = URL(string: "itms-apps://apps.apple.com/app/id6760964443?action=write-review")
    private static let webURL = URL(string: "https://apps.apple.com/app/id6760964443?action=write-review")

    static func open() {
        guard let nativeURL else { return }

        UIApplication.shared.open(nativeURL) { success in
            guard !success, let webURL else { return }
            UIApplication.shared.open(webURL)
        }
    }
}

// MARK: - Share App

private struct ShareAppRow: View {
    @State private var showShareSheet = false

    var body: some View {
        Button(action: { showShareSheet = true }) {
            HStack {
                MeRow(
                    icon: "square.and.arrow.up",
                    iconColor: AppColors.accentBlue,
                    title: NSLocalizedString("settings_share_app", comment: "")
                )
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showShareSheet) {
            ActivityViewController(
                activityItems: [
                    NSLocalizedString("settings_share_app_message", comment: "")
                ]
            )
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

// MARK: - Helpers

private extension Bundle {
    var appVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var buildVersion: String {
        infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }
}

#Preview {
    NavigationView {
        MeView()
    }
    .navigationViewStyle(.stack)
}

// MARK: - LazyView Helper
struct LazyView<Content: View>: View {
    private let build: () -> Content
    
    init(_ build: @autoclosure @escaping () -> Content) {
        self.build = build
    }
    
    var body: Content {
        build()
    }
}

// MARK: - About Us Detail Page (二级页)
private struct AboutDetailView: View {
    @State private var safariURL: IdentifiableURL?
    @State private var versionTapCount = 0
    @State private var showDeveloperModeAlert = false
    @ObservedObject private var proPurchase = ProPurchaseManager.shared

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(AppColors.accentGradient)
                            .frame(width: 68, height: 68)
                            .shadow(color: AppColors.accentBlue.opacity(0.26), radius: 14, y: 6)
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    Text("PagePilot")
                        .font(.system(size: 22, weight: .bold, design: .serif))
                        .foregroundStyle(AppColors.primaryText)

                    Text(NSLocalizedString("about_tagline", comment: ""))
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
                HStack {
                    MeRow(
                        icon: "number",
                        iconColor: .secondary,
                        title: NSLocalizedString("settings_version", comment: "")
                    )
                    Spacer()
                    Text("\(Bundle.main.appVersion) (\(Bundle.main.buildVersion))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    versionTapCount += 1
                    if versionTapCount >= 5 {
                        versionTapCount = 0
                        proPurchase.toggleDeveloperMode()
                        showDeveloperModeAlert = true
                    }
                }

                HStack {
                    MeRow(
                        icon: "doc.text",
                        iconColor: .secondary,
                        title: NSLocalizedString("settings_icp_filing", comment: "")
                    )
                    Spacer()
                    Text("浙ICP备2026041359号-1A")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                // 隐私政策
                Button(action: {
                    safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/privacy.html")!)
                }) {
                    HStack {
                        MeRow(
                            icon: "lock.shield",
                            iconColor: AppColors.accentBlue,
                            title: NSLocalizedString("paywall_privacy_policy", comment: "")
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // 使用条款
                Button(action: {
                    safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/terms.html")!)
                }) {
                    HStack {
                        MeRow(
                            icon: "doc.text",
                            iconColor: AppColors.accentBlue,
                            title: NSLocalizedString("paywall_terms_of_use", comment: "")
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background.ignoresSafeArea())
        .sheet(item: $safariURL) { identifiableURL in
            SafariView(url: identifiableURL.url)
        }
        .alert(
            proPurchase.isDeveloperModeEnabled
                ? NSLocalizedString("settings_developer_mode_enabled_title", comment: "")
                : NSLocalizedString("settings_developer_mode_disabled_title", comment: ""),
            isPresented: $showDeveloperModeAlert
        ) {
            Button(NSLocalizedString("ok_button", comment: ""), role: .cancel) {}
        }
    }
}

// MARK: - Identifiable URL Wrapper
struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - SFSafariViewController Wrapper

struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
