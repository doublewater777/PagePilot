//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - Watch Settings View

struct WatchSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var doubleTapPageTurn: Bool
    @State private var showPaywall = false
    @State private var showStayAwakeGuide = false
    @ObservedObject private var watchService = WatchPageTurnService.shared

    init() {
        _doubleTapPageTurn = State(initialValue: WatchPageTurnSettings().doubleTapPageTurn)
    }

    var body: some View {
        MeCardScrollPage(titleKey: "watch_settings_title") {
            deviceChainSection
            RemoteControlStyleCard(analyticsSource: "watch_settings")
            doubleTapGestureCard
            stayAwakeTipCard
            WatchPageTurnRecentSection(
                entries: watchService.activityLog.entries,
                emptyText: "page_turn_recent_empty_phone",
                onProRequested: { showPaywall = true }
            )
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "watch_recent_turns_pro_entry")
        }
        .sheet(isPresented: $showStayAwakeGuide) {
            WatchStayAwakeGuideSheet()
                .appSheetStyle(.content)
        }
        .onAppear { watchService.activate() }
    }

    // MARK: - Watch Connection

    private var deviceChainSection: some View {
        let watchReady = watchService.watchAvailability == .ready
        let info = availabilityInfo
        return VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 0) {
                PageTurnChainNode(
                    systemImage: "applewatch",
                    pillText: info.chain,
                    pillTint: watchReady ? AppColors.accentTeal : AppColors.secondaryText,
                    iconActive: watchReady
                )
                PageTurnChainConnector(isReady: watchReady)
                PageTurnChainNode(
                    systemImage: "iphone",
                    pillText: "page_turn_chain_this_device",
                    pillTint: AppColors.accentBlue,
                    iconActive: true
                )
                if watchService.isIPadLinkConnected, let reader = PagePilotNearbySelectionStore.selectedTarget() {
                    PageTurnChainConnector(isReady: true)
                    PageTurnChainNode(
                        systemImage: reader.systemImage,
                        pillText: LocalizedStringKey(reader.name),
                        pillTint: AppColors.accentTeal,
                        iconActive: true
                    )
                }
            }
            .padding(.top, 4)

            if !watchReady {
                HStack(alignment: .top, spacing: 10) {
                    Group {
                        if watchService.watchAvailability == .checking { ProgressView() }
                        else { Image(systemName: info.icon) }
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                        if watchService.watchAvailability != .checking {
                            Text(info.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(AppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            if watchService.watchAvailability != .unsupported {
                                Button { watchService.refreshWatchConnection() } label: {
                                    Label("onboarding_watch_retry_connection", systemImage: "arrow.clockwise")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(AppColors.accentBlue)
                                .accessibilityIdentifier("watch.retryConnection")
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    AppColors.accentBlue.opacity(colorScheme == .dark ? 0.14 : 0.07),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
        .meElevatedCard(cornerRadius: 22, alignment: .center, padding: EdgeInsets(top: 18, leading: 16, bottom: 18, trailing: 16))
    }

    private var availabilityInfo: (
        chain: LocalizedStringKey, icon: String, title: LocalizedStringKey, detail: LocalizedStringKey
    ) {
        switch watchService.watchAvailability {
        case .checking:
            return ("watch_checking_badge", "applewatch", "watch_checking_connection", "watch_connection_failed_detail")
        case .connectionFailed:
            return ("watch_status_disconnected", "applewatch", "watch_connection_failed_title", "watch_connection_failed_detail")
        case .unsupported, .unpaired:
            return ("page_turn_chain_watch_unpaired", "applewatch.slash", "onboarding_watch_unpaired_title", "onboarding_watch_unpaired_detail")
        case .appNotInstalled:
            return ("page_turn_chain_watch_not_installed", "square.and.arrow.down", "onboarding_watch_install_title", "onboarding_watch_install_detail")
        case .unreachable:
            return ("page_turn_chain_watch_closed", "applewatch", "onboarding_watch_open_title", "onboarding_watch_open_detail")
        case .ready:
            return ("settings_watch_connected", "checkmark.circle", "onboarding_watch_ready_title", "onboarding_watch_ready_detail")
        }
    }

    // MARK: - Double Tap Gesture

    private var doubleTapGestureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeSectionCaption(text: meL10n("watch_double_tap_section"), fontSize: 12.5, horizontalPadding: 0)
            HStack(spacing: 12) {
                Image(systemName: "hand.point.up.braille")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppColors.accentTeal)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meL10n("watch_double_tap_toggle")).font(.system(size: 15, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n("watch_double_tap_footer"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: Binding(get: { doubleTapPageTurn }, set: { newValue in
                    meImpact()
                    doubleTapPageTurn = newValue
                    var settings = WatchPageTurnSettings()
                    settings.doubleTapPageTurn = newValue
                    settings.syncToWatch()
                }))
                .labelsHidden()
                .tint(AppColors.actionFill)
                .accessibilityLabel(meL10n("watch_double_tap_toggle"))
            }
        }
        .meElevatedCard()
    }

    // MARK: - Interactive Watch Stay-Awake & Off-Wrist Guide Entry

    private var stayAwakeTipCard: some View {
        Button {
            meImpact()
            showStayAwakeGuide = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fingers.spread")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 36, height: 36)
                    .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.20 : 0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(meL10n("watch_off_wrist_entry_title"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(meL10n("watch_off_wrist_entry_subtitle"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .contentShape(Rectangle())
            .meElevatedCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("watch.stayAwakeGuide")
    }
}

// MARK: - Interactive Off-Wrist & Stay-Awake Playbook Sheet

struct WatchStayAwakeGuideSheet: View {
    enum UsageScenario: String, CaseIterable, Identifiable {
        case offWrist = "off_wrist"
        case onWrist = "on_wrist"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var scenario: UsageScenario
    @AppStorage("watch_guide_done_wake70") private var doneWake70 = false
    @AppStorage("watch_guide_done_return1h") private var doneReturn1h = false
    @AppStorage("watch_guide_done_wrist_detect") private var doneWristDetect = false
    @State private var showWatchAppUnavailableAlert = false

    var onSwitchToPhoneRemote: (() -> Void)? = nil

    init(initialScenario: UsageScenario = .offWrist, onSwitchToPhoneRemote: (() -> Void)? = nil) {
        _scenario = State(initialValue: initialScenario)
        self.onSwitchToPhoneRemote = onSwitchToPhoneRemote
    }

    private var completedCoreSteps: Int {
        (doneWake70 ? 1 : 0) + (doneReturn1h ? 1 : 0)
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    scenarioPicker

                    if scenario == .offWrist {
                        offWristVisualPostures
                    } else {
                        onWristVisualTip
                    }

                    visualChecklistSection

                    if let onSwitchToPhoneRemote, !PagePilotReaderHost.isSupported {
                        phoneRemoteAlternativeCard(action: onSwitchToPhoneRemote)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .background(AppColors.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider().opacity(0.35)
                    openWatchAppButton
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 10)
                }
                .background(.ultraThinMaterial)
            }
            .navigationTitle(meL10n("watch_off_wrist_sheet_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(meL10n("done_button")) { dismiss() }
                }
            }
            .alert(meL10n("watch_open_app_unavailable_title"), isPresented: $showWatchAppUnavailableAlert) {
                Button(meL10n("ok_button"), role: .cancel) {}
            } message: {
                Text(meL10n("watch_open_app_unavailable_message"))
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private var scenarioPicker: some View {
        Picker("", selection: $scenario) {
            Text(meL10n("watch_guide_mode_off_wrist")).tag(UsageScenario.offWrist)
            Text(meL10n("watch_guide_mode_on_wrist")).tag(UsageScenario.onWrist)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("watch.stayAwake.scenarioPicker")
    }

    // MARK: - Visual Posture Diagrams (Zero-Setting Tricks)

    private var offWristVisualPostures: some View {
        HStack(spacing: 10) {
            postureVisualCard(
                titleKey: "watch_off_wrist_palm_title",
                tagKey: "watch_guide_badge_no_setting",
                tint: AppColors.accentTeal
            ) {
                palmSensorDiagram
            }
            postureVisualCard(
                titleKey: "watch_off_wrist_inner_title",
                tagKey: "watch_guide_badge_keep_pay",
                tint: AppColors.accentBlue
            ) {
                innerWristDiagram
            }
        }
    }

    private func postureVisualCard<Diagram: View>(
        titleKey: String,
        tagKey: String,
        tint: Color,
        @ViewBuilder diagram: () -> Diagram
    ) -> some View {
        VStack(spacing: 8) {
            diagram()
                .frame(maxWidth: .infinity)
                .frame(height: 68)
                .background(tint.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(meL10n(titleKey))
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(meL10n(tagKey))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(tint.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .meElevatedCard(cornerRadius: 16, padding: EdgeInsets(top: 11, leading: 11, bottom: 11, trailing: 11))
    }

    /// Miniature illustration: Watch back sensor resting against palm with green skin-contact glow.
    private var palmSensorDiagram: some View {
        ZStack {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.36 : 0.24))
                .offset(x: -10, y: 4)

            Circle()
                .fill(Color.green.opacity(0.32))
                .frame(width: 24, height: 24)
                .blur(radius: 4)
                .offset(x: 6, y: 6)

            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(AppColors.accentTeal, lineWidth: 1.8)
                )
                .frame(width: 26, height: 32)
                .overlay {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppColors.accentTeal)
                }
                .offset(x: 12, y: -2)
        }
    }

    /// Miniature illustration: Watch worn on inner wrist facing up toward thumb.
    private var innerWristDiagram: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.28 : 0.18))
                .frame(width: 18, height: 10)
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(AppColors.accentBlue, lineWidth: 1.8)
                )
                .frame(width: 28, height: 34)
                .overlay {
                    VStack(spacing: 2) {
                        Image(systemName: "hand.tap.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.accentBlue)
                        Capsule()
                            .fill(AppColors.accentBlue.opacity(0.5))
                            .frame(width: 10, height: 2)
                    }
                }
            Capsule()
                .fill(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.28 : 0.18))
                .frame(width: 18, height: 10)
        }
    }

    private var onWristVisualTip: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.18 : 0.10))
                    .frame(width: 52, height: 48)
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(AppColors.accentTeal)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(meL10n("watch_on_wrist_tip_title"))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                Text(meL10n("watch_guide_steps_progress", completedCoreSteps, 2))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .meElevatedCard(cornerRadius: 16, padding: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
    }

    // MARK: - Visual Watch App Checklist (Mini Settings UI Mockups)

    private var visualChecklistSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(meL10n("watch_guide_steps_header"))
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                Spacer()
                Text(meL10n("watch_guide_steps_progress", completedCoreSteps, 2))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(completedCoreSteps == 2 ? AppColors.accentTeal : AppColors.secondaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(
                        (completedCoreSteps == 2 ? AppColors.accentTeal : Color.primary).opacity(colorScheme == .dark ? 0.18 : 0.08),
                        in: Capsule()
                    )
            }

            visualStepRow(
                step: 1,
                isDone: $doneWake70,
                titleKey: "watch_guide_step1_title",
                pathKey: "watch_guide_step1_path"
            ) {
                miniCheckSettingPill(
                    icon: "sun.max.fill",
                    iconTint: .orange,
                    label: meL10n("watch_guide_visual_wake70_label")
                )
            }

            Divider().opacity(0.4)

            visualStepRow(
                step: 2,
                isDone: $doneReturn1h,
                titleKey: "watch_guide_step2_title",
                pathKey: "watch_guide_step2_path"
            ) {
                miniCheckSettingPill(
                    icon: "clock.arrow.circlepath",
                    iconTint: AppColors.accentBlue,
                    label: meL10n("watch_guide_visual_return1h_label")
                )
            }

            if scenario == .offWrist {
                Divider().opacity(0.4)

                visualStepRow(
                    step: 3,
                    isDone: $doneWristDetect,
                    titleKey: "watch_guide_step3_title",
                    pathKey: "watch_guide_step3_path"
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        miniToggleOffPill(
                            icon: "lock.open.fill",
                            label: meL10n("watch_guide_visual_wrist_label")
                        )
                        Label(meL10n("watch_guide_visual_apple_pay_pause"), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .meElevatedCard(cornerRadius: 18, padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14))
    }

    private func visualStepRow<Visual: View>(
        step: Int,
        isDone: Binding<Bool>,
        titleKey: String,
        pathKey: String,
        @ViewBuilder visual: () -> Visual
    ) -> some View {
        Button {
            meImpact()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                isDone.wrappedValue.toggle()
            }
        } label: {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    Circle()
                        .fill(isDone.wrappedValue ? AppColors.accentTeal : AppColors.accentBlue.opacity(colorScheme == .dark ? 0.20 : 0.11))
                        .frame(width: 24, height: 24)
                    if isDone.wrappedValue {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(step)")
                            .font(.system(size: 12, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(AppColors.accentBlue)
                    }
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 7) {
                    Text(meL10n(titleKey))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(isDone.wrappedValue ? AppColors.secondaryText : AppColors.primaryText)
                        .strikethrough(isDone.wrappedValue, color: AppColors.secondaryText)

                    Text(meL10n(pathKey))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    visual()
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Miniature iOS Watch App settings row showing a checked radio option.
    private func miniCheckSettingPill(icon: String, iconTint: Color, label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(iconTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
            Spacer(minLength: 4)
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppColors.accentBlue)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Miniature iOS Watch App settings row showing a toggle switched OFF.
    private func miniToggleOffPill(icon: String, label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.gray, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
            Spacer(minLength: 4)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16))
                    .frame(width: 34, height: 20)
                Circle()
                    .fill(.white)
                    .frame(width: 16, height: 16)
                    .padding(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var openWatchAppButton: some View {
        Button {
            meImpact()
            openAppleWatchApp()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "applewatch")
                    .font(.system(size: 15, weight: .semibold))
                Text(meL10n("watch_open_watch_app_button"))
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 14, weight: .semibold))
                    .opacity(0.85)
            }
            .foregroundStyle(AppColors.primaryButtonForeground)
            .padding(.horizontal, 18)
            .frame(height: 50)
            .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(PremiumButtonStyle())
        .accessibilityIdentifier("watch.stayAwake.openWatchApp")
    }

    private func phoneRemoteAlternativeCard(action: @escaping () -> Void) -> some View {
        Button {
            meImpact()
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { action() }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: "ipad.and.iphone")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.indigo)
                    .frame(width: 34, height: 34)
                    .background(Color.indigo.opacity(colorScheme == .dark ? 0.22 : 0.10), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(meL10n("watch_off_wrist_phone_alt_title"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(meL10n("watch_off_wrist_phone_alt_body"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .meElevatedCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    private func openAppleWatchApp() {
        guard let url = URL(string: "itms-watchs://") else {
            showWatchAppUnavailableAlert = true
            return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
            if !opened {
                DispatchQueue.main.async { showWatchAppUnavailableAlert = true }
            }
        }
    }
}

// MARK: - Device Chain Parts

struct PageTurnChainNode: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String
    let pillText: LocalizedStringKey
    let pillTint: Color
    let iconActive: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(iconActive
                    ? (colorScheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.18, green: 0.21, blue: 0.26))
                    : Color.secondary.opacity(0.55))
                .frame(height: 38)
            Text(pillText)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(pillTint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(pillTint.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct PageTurnChainConnector: View {
    let isReady: Bool

    var body: some View {
        let color = isReady ? AppColors.accentTeal : Color.secondary.opacity(0.32)
        HStack(spacing: 3.5) {
            dots(color)
            Image(systemName: "play.fill").font(.system(size: 7.5)).foregroundStyle(color)
            dots(color)
        }
        .padding(.top, 15)
        .accessibilityHidden(true)
    }

    private func dots(_ color: Color) -> some View {
        ForEach(0..<3, id: \.self) { _ in Circle().fill(color.opacity(0.65)).frame(width: 3, height: 3) }
    }
}

// MARK: - Recent Turns Card (Shared by iPhone & iPad)

struct WatchPageTurnRecentSection: View {
    @Environment(\.colorScheme) private var colorScheme
    let entries: [WatchPageTurnActivity]
    let emptyText: LocalizedStringKey
    var onProRequested: (() -> Void)? = nil
    @State private var highlightedID: UUID?
    @State private var relativeClock = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeSectionCaption(text: meL10n("page_turn_recent_header"), fontSize: 12.5, horizontalPadding: 0)
            if entries.isEmpty {
                Text(emptyText)
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry, now: relativeClock)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                            .background(
                                highlightedID == entry.id ? AppColors.accentTeal.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        if index < entries.count - 1 {
                            Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)
                        }
                    }
                }
            }
        }
        .meElevatedCard()
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { relativeClock = $0 }
        .onChange(of: entries.first?.id) { _, newID in
            relativeClock = Date()
            guard let newID else { return }
            withAnimation(.easeOut(duration: 0.15)) { highlightedID = newID }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard highlightedID == newID else { return }
                withAnimation(.easeOut(duration: 0.6)) { highlightedID = nil }
            }
        }
    }

    private func row(_ entry: WatchPageTurnActivity, now: Date) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: entry.direction == .next ? "chevron.right.circle.fill" : "chevron.left.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(entry.isSuccess ? AppColors.accentTeal : Color.orange)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(entry.direction == .next ? "nearby_ipad_next" : "nearby_ipad_prev"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                Text(LocalizedStringKey(entry.source == .watch ? "page_turn_route_from_watch" : "page_turn_route_from_iphone"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppColors.secondaryText)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(entry.results, id: \.destination) { resultText($0) }
                Text(Self.relativeTime(entry.date, now: now))
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func resultText(_ result: WatchPageTurnActivity.DeviceResult) -> some View {
        let isProReq = result.outcome == .proRequired
        let outcome = Text(LocalizedStringKey(Self.outcomeKey(result.outcome)))
            .foregroundColor(result.outcome == .turned ? .primary : (isProReq ? AppColors.accentTeal : .orange))
            .underline(isProReq, color: AppColors.accentTeal)
        let prefix: String? = switch result.destination {
        case .iPhone: "iPhone "
        case .iPad: (PagePilotNearbySelectionStore.selectedTarget()?.name ?? "iPad / Mac") + " "
        case .thisDevice: nil
        }
        let line = prefix.map { Text($0).foregroundColor(.secondary) + outcome } ?? outcome
        return Group {
            if isProReq, let onProRequested {
                Button(action: onProRequested) {
                    HStack(spacing: 3) {
                        line.font(.subheadline)
                        Image(systemName: "crown.fill").font(.system(size: 10)).foregroundColor(.yellow)
                    }
                }
                .buttonStyle(.plain)
            } else {
                line.font(.subheadline)
            }
        }
    }

    static func outcomeKey(_ outcome: WatchPageTurnOutcome) -> String {
        switch outcome {
        case .turned: return "page_turn_outcome_turned"
        case .notTurned: return "page_turn_outcome_not_turned"
        case .readerNotReady: return "page_turn_outcome_reader_not_ready"
        case .iPadNotFound: return "page_turn_outcome_ipad_not_found"
        case .unreachable: return "page_turn_outcome_unreachable"
        case .proRequired: return "page_turn_outcome_pro_required"
        }
    }

    private static func relativeTime(_ date: Date, now: Date) -> String {
        if max(0, now.timeIntervalSince(date)) < 10 { return meL10n("page_turn_just_now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = AppAppearancePreferences.locale
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// The iPads around. One tap connects one, and from then on the watch and the iPhone turn its pages.
struct NearbyIPadList: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @ObservedObject private var watchService = WatchPageTurnService.shared
    let layout: PaintedLayout
    let onConnected: () -> Void
    @State private var targets: [PagePilotNearbyTarget] = []
    @State private var searches = 0
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var isBlocked = false
    @State private var connectingID: String?
    @State private var couldNotConnect = false
    @State private var showPaywall = false
    @State private var rememberedTarget = PagePilotNearbySelectionStore.selectedTarget()

    private var title: String {
        !targets.isEmpty ? "remote_found_title" : (hasSearched ? "remote_none_title" : "remote_find_title")
    }

    private var line: String {
        !targets.isEmpty ? (couldNotConnect ? "nearby_ipad_connect_failed" : "remote_found_line")
            : (isBlocked ? "nearby_ipad_search_failed" : (hasSearched ? "remote_none_line" : "remote_find_line"))
    }

    var body: some View {
        RemoteNotice {
            PaintedWords(title: meL10n(title), layout: layout) { PaintedText(line, font: layout.textFont) }
            if targets.isEmpty {
                Group {
                    if isBlocked {
                        Button(meL10n("settings_reminder_open_settings")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .buttonStyle(PaintedButtonStyle())
                    } else {
                        ProgressView().controlSize(.large)
                    }
                }
                .frame(minHeight: 56)
                .padding(.top, 26)
                if hasSearched && !isBlocked {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Text(meL10n("settings_reminder_open_settings"))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(AppColors.accentBlue)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            } else {
                list.padding(.top, 20)
                Button(meL10n("nearby_ipad_refresh")) { searches += 1 }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(minHeight: 48)
                    .disabled(isSearching || connectingID != nil)
            }
            if let rememberedTarget {
                Button {
                    meImpact()
                    watchService.forgetSelectedNearbyIPad()
                    self.rememberedTarget = nil
                } label: {
                    Text(meL10n("remote_forget_device_format", rememberedTarget.name))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            ProNote(key: "phone_control_pro_banner") { showPaywall = true }
        }
        .task(id: searches) { await search() }
        .onDisappear {
            connectingID = nil
            PagePilotPeerClient.shared.cancelDiscovery()
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "nearby_ipad_pro_note")
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(targets) { target in
                let linked = isConnected(target)
                if target != targets.first { Divider().padding(.leading, 56) }
                TurnRow(
                    icon: target.systemImage,
                    title: target.name,
                    detail: target.bookTitle.isEmpty ? meL10n("remote_no_book") : meL10n("remote_reading_format", target.bookTitle),
                    label: linked ? "settings_watch_connected" : "turn_connect_button",
                    isBusy: connectingID == target.id
                ) {
                    if linked { onConnected() } else { connect(target) }
                }
                .disabled(connectingID != nil)
            }
        }
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
        .padding(1)
    }

    private func search() async {
        isSearching = true
        defer { isSearching = false }
        repeat {
            let result = await withCheckedContinuation { continuation in
                PagePilotPeerClient.shared.discoverTargets(onUpdate: { found in
                    if connectingID == nil, !found.isEmpty { targets = found }
                }) { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            hasSearched = true
            switch result {
            case .success(let found):
                isBlocked = false
                if connectingID == nil { targets = found }
            case .failure:
                isBlocked = true
                try? await Task.sleep(for: .seconds(1))
            }
        } while targets.isEmpty && !Task.isCancelled
    }

    private func isConnected(_ target: PagePilotNearbyTarget) -> Bool {
        watchService.isIPadLinkConnected && PagePilotNearbySelectionStore.selectedTarget()?.id == target.id
    }

    private func connect(_ target: PagePilotNearbyTarget) {
        connectingID = target.id
        couldNotConnect = false
        watchService.connectNearbyIPad(target) { connected in
            guard connectingID == target.id else { return }
            connectingID = nil
            if connected {
                rememberedTarget = target
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onConnected()
            } else {
                couldNotConnect = true
                searches += 1
            }
        }
    }
}

struct NearbyIPadSelectionView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RemoteSheet { layout in NearbyIPadList(layout: layout) { dismiss() } }
            .environment(\.locale, AppAppearancePreferences.locale)
    }
}
