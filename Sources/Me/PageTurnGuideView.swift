//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

enum PageTurnGuideTopic: Int, CaseIterable, Identifiable {
    case watch = 0
    case remoteControl = 1
    case readerGestures = 2

    var id: Int { rawValue }

    var shortTitleKey: String {
        switch self {
        case .watch: return "guide_tab_watch"
        case .remoteControl: return "guide_tab_remote"
        case .readerGestures: return "guide_tab_gestures"
        }
    }

    var iconName: String {
        switch self {
        case .watch: return "applewatch"
        case .remoteControl: return "ipad.and.iphone"
        case .readerGestures: return "hand.tap"
        }
    }
}

/// Interactive visual playbook teaching users how to turn pages with
/// Apple Watch, Phone-to-iPad/Mac Remote, and on-screen Reader gestures.
struct PageTurnGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject private var watchService = WatchPageTurnService.shared

    @State private var selectedTopic: PageTurnGuideTopic
    @Namespace private var topicNamespace

    // Animated stage states
    @State private var stagePhase = false
    @State private var interactiveDemoPage = 1
    @State private var demoDirection: Int = 1
    @State private var showDemoToolbar = false

    let onOpenWatchSettings: (() -> Void)?
    let onOpenPhoneRemote: (() -> Void)?

    init(
        initialTopic: PageTurnGuideTopic = .watch,
        onOpenWatchSettings: (() -> Void)? = nil,
        onOpenPhoneRemote: (() -> Void)? = nil
    ) {
        _selectedTopic = State(initialValue: initialTopic)
        self.onOpenWatchSettings = onOpenWatchSettings
        self.onOpenPhoneRemote = onOpenPhoneRemote
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topicSelectorBar
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 10)

                TabView(selection: $selectedTopic) {
                    watchGuidePage.tag(PageTurnGuideTopic.watch)
                    remoteControlGuidePage.tag(PageTurnGuideTopic.remoteControl)
                    readerGesturesGuidePage.tag(PageTurnGuideTopic.readerGestures)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                bottomFooterBar
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(NSLocalizedString("guide_sheet_title", comment: ""))
            .environment(\.locale, AppAppearancePreferences.locale)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(NSLocalizedString("done_button", comment: "")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                watchService.activate()
                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                        stagePhase = true
                    }
                }
            }
        }
    }

    // MARK: - Top Topic Selector

    private var topicSelectorBar: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(PageTurnGuideTopic.allCases) { topic in
                        let isSelected = selectedTopic == topic
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                selectedTopic = topic
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: topic.iconName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(NSLocalizedString(topic.shortTitleKey, comment: ""))
                                    .font(.system(size: 12, weight: isSelected ? .bold : .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.secondaryText)
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 7.5)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(AppColors.primaryButtonFill)
                                        .matchedGeometryEffect(id: "guideTopicPill", in: topicNamespace)
                                } else {
                                    Capsule()
                                        .fill(AppColors.cardBackground)
                                        .overlay(
                                            Capsule()
                                                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.06), lineWidth: 0.75)
                                        )
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .id(topic)
                    }
                }
                .padding(.vertical, 2)
            }
            .onChange(of: selectedTopic) { _, newValue in
                withAnimation(.easeInOut(duration: 0.24)) {
                    scrollProxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    // MARK: - Page 1: Apple Watch

    private var watchGuidePage: some View {
        guideScrollContainer {
            watchVisualStage

            guideHeading(
                title: NSLocalizedString("guide_watch_title", comment: ""),
                subtitle: NSLocalizedString("guide_watch_subtitle", comment: "")
            )

            stepsCard(tint: AppColors.accentBlue, steps: [
                GuideStepItem(
                    icon: "square.and.arrow.down.on.square",
                    title: NSLocalizedString("guide_watch_step1_title", comment: ""),
                    detail: NSLocalizedString("guide_watch_step1_detail", comment: "")
                ),
                GuideStepItem(
                    icon: "digitalcrown.arrow.clockwise",
                    title: NSLocalizedString("guide_watch_step2_title", comment: ""),
                    detail: NSLocalizedString("guide_watch_step2_detail", comment: "")
                ),
                GuideStepItem(
                    icon: "ipad.and.iphone",
                    title: NSLocalizedString("guide_watch_step3_title", comment: ""),
                    detail: NSLocalizedString("guide_watch_step3_detail", comment: "")
                ),
            ])

            if let onOpenWatchSettings {
                secondaryActionButton(
                    icon: "applewatch",
                    title: NSLocalizedString("guide_watch_cta", comment: ""),
                    tint: AppColors.accentBlue
                ) {
                    onOpenWatchSettings()
                    dismiss()
                }
            }
        }
    }

    private var watchVisualStage: some View {
        let isReady = watchService.watchAvailability == .ready
        return stageCard(tint: AppColors.accentBlue) {
            VStack(spacing: 14) {
                HStack(spacing: 24) {
                    // Stylized Apple Watch with animated Digital Crown & tap pulse
                    ZStack(alignment: .trailing) {
                        // Watch body
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color(uiColor: .systemGray6).opacity(colorScheme == .dark ? 0.45 : 0.95))
                            .frame(width: 92, height: 112)
                            .overlay(
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .stroke(Color.primary.opacity(0.16), lineWidth: 2)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .fill(Color(red: 16 / 255, green: 21 / 255, blue: 33 / 255))
                                    .padding(6)
                                    .overlay {
                                        VStack(spacing: 6) {
                                            ZStack {
                                                Circle()
                                                    .fill(AppColors.accentBlue.opacity(stagePhase ? 0.34 : 0.14))
                                                    .frame(width: stagePhase ? 46 : 36, height: stagePhase ? 46 : 36)
                                                Circle()
                                                    .fill(AppColors.accentGradient)
                                                    .frame(width: 34, height: 34)
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 14, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .offset(x: stagePhase ? 2 : 0)
                                            }
                                            Text(NSLocalizedString("guide_watch_next_label", comment: ""))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.84))
                                        }
                                    }
                            }

                        // Digital Crown + subtle rotation glow
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(AppColors.actionFill)
                            .frame(width: 6, height: 22)
                            .offset(x: 4, y: -18)
                            .scaleEffect(y: stagePhase ? 1.08 : 0.96)
                    }

                    // Signal waves to Phone / iPad / Chrome
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { index in
                                Circle()
                                    .fill(AppColors.accentBlue.opacity(stagePhase ? (0.35 + Double(index) * 0.25) : (0.75 - Double(index) * 0.2)))
                                    .frame(width: 6, height: 6)
                            }
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(AppColors.accentBlue)
                        }

                        HStack(spacing: 8) {
                            miniTargetChip(icon: "iphone", label: "iPhone")
                            miniTargetChip(icon: "ipad", label: "iPad")
                            miniTargetChip(icon: "laptopcomputer", label: "Mac")
                        }
                    }
                }

                // Live Watch status pill
                HStack(spacing: 6) {
                    Circle()
                        .fill(isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(watchStatusSummary)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(AppColors.cardBackground.opacity(0.9), in: Capsule())
            }
        }
    }

    private var watchStatusSummary: String {
        switch watchService.watchAvailability {
        case .checking:
            return NSLocalizedString("watch_checking_connection", comment: "")
        case .connectionFailed:
            return NSLocalizedString("watch_connection_failed_title", comment: "")
        case .ready:
            return NSLocalizedString("guide_watch_status_ready", comment: "")
        case .unreachable:
            return NSLocalizedString("guide_watch_status_open_app", comment: "")
        case .appNotInstalled:
            return NSLocalizedString("guide_watch_status_install", comment: "")
        case .unpaired, .unsupported:
            return NSLocalizedString("guide_watch_status_unpaired", comment: "")
        }
    }

    // MARK: - Page 2: Phone Remote to iPad / Mac

    private var remoteControlGuidePage: some View {
        guideScrollContainer {
            remoteVisualStage

            guideHeading(
                title: NSLocalizedString("guide_remote_title", comment: ""),
                subtitle: NSLocalizedString("guide_remote_subtitle", comment: "")
            )

            stepsCard(tint: .indigo, steps: [
                GuideStepItem(
                    icon: "ipad.landscape",
                    title: NSLocalizedString("guide_remote_step1_title", comment: ""),
                    detail: NSLocalizedString("guide_remote_step1_detail", comment: "")
                ),
                GuideStepItem(
                    icon: "iphone.radiowaves.left.and.right",
                    title: NSLocalizedString("guide_remote_step2_title", comment: ""),
                    detail: NSLocalizedString("guide_remote_step2_detail", comment: "")
                ),
                GuideStepItem(
                    icon: "hand.draw",
                    title: NSLocalizedString("guide_remote_step3_title", comment: ""),
                    detail: NSLocalizedString("guide_remote_step3_detail", comment: "")
                ),
            ])

            if let onOpenPhoneRemote {
                secondaryActionButton(
                    icon: "ipad.and.iphone",
                    title: NSLocalizedString("guide_remote_cta", comment: ""),
                    tint: .indigo
                ) {
                    onOpenPhoneRemote()
                    dismiss()
                }
            }
        }
    }

    private var remoteVisualStage: some View {
        stageCard(tint: .indigo) {
            HStack(spacing: 18) {
                // Phone remote
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppColors.cardBackground)
                    .frame(width: 68, height: 108)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.indigo.opacity(0.35), lineWidth: 1.5)
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Capsule()
                                .fill(Color.primary.opacity(0.15))
                                .frame(width: 20, height: 3)
                            Spacer()
                            ZStack {
                                Circle()
                                    .fill(Color.indigo.opacity(stagePhase ? 0.28 : 0.10))
                                    .frame(width: stagePhase ? 34 : 22, height: stagePhase ? 34 : 22)
                                Image(systemName: "hand.point.up.left.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.indigo)
                                    .offset(y: stagePhase ? -3 : 3)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }

                Image(systemName: "wave.3.right")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.indigo.opacity(stagePhase ? 0.9 : 0.35))

                // Nearby reader
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AppColors.cardBackground)
                    .frame(width: 132, height: 96)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 1.2)
                    )
                    .overlay {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                Circle().fill(Color.red.opacity(0.55)).frame(width: 5, height: 5)
                                Circle().fill(Color.orange.opacity(0.55)).frame(width: 5, height: 5)
                                Circle().fill(Color.green.opacity(0.55)).frame(width: 5, height: 5)
                                Spacer()
                                Text("iPad · Mac")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(AppColors.tertiaryText)
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(Color.indigo.opacity(0.28)).frame(width: 78, height: 6)
                                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.12)).frame(width: 102, height: 4)
                                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.12)).frame(width: 94, height: 4)
                                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.09)).frame(width: 84, height: 4)
                            }
                            .offset(y: stagePhase ? -4 : 2)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                    }
                    .clipped()
            }
        }
    }

    // MARK: - Page 4: Interactive On-Screen Reader Gestures

    private var readerGesturesGuidePage: some View {
        guideScrollContainer {
            interactiveReaderStage

            guideHeading(
                title: NSLocalizedString("guide_gestures_title", comment: ""),
                subtitle: NSLocalizedString("guide_gestures_subtitle", comment: "")
            )

            stepsCard(tint: AppColors.accentBlue, steps: [
                GuideStepItem(
                    icon: "hand.tap",
                    title: NSLocalizedString("guide_gestures_step1_title", comment: ""),
                    detail: NSLocalizedString("guide_gestures_step1_detail", comment: "")
                ),
                GuideStepItem(
                    icon: "slider.horizontal.below.rectangle",
                    title: NSLocalizedString("guide_gestures_step2_title", comment: ""),
                    detail: NSLocalizedString("guide_gestures_step2_detail", comment: "")
                ),
                GuideStepItem(
                    icon: "moon.stars",
                    title: NSLocalizedString("guide_gestures_step3_title", comment: ""),
                    detail: NSLocalizedString("guide_gestures_step3_detail", comment: "")
                ),
            ])
        }
    }

    private var interactiveReaderStage: some View {
        stageCard(tint: AppColors.accentBlue) {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AppColors.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                        )

                    // Simulated Book Page content
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(String(format: NSLocalizedString("guide_gestures_demo_page", comment: ""), interactiveDemoPage))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(AppColors.accentBlue)
                                .contentTransition(.numericText())
                            Spacer()
                            if showDemoToolbar {
                                HStack(spacing: 6) {
                                    Image(systemName: "list.bullet")
                                    Image(systemName: "textformat.size")
                                    Image(systemName: "moon.stars")
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(AppColors.accentBlue)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppColors.accentBlue.opacity(0.12), in: Capsule())
                                .transition(.scale.combined(with: .opacity))
                            }
                        }

                        Text(demoPageExcerpt(interactiveDemoPage))
                            .font(.system(size: 12.5, design: .serif))
                            .foregroundStyle(AppColors.primaryText)
                            .lineSpacing(3)
                            .id(interactiveDemoPage)
                            .transition(
                                .asymmetric(
                                    insertion: .move(edge: demoDirection >= 0 ? .trailing : .leading).combined(with: .opacity),
                                    removal: .move(edge: demoDirection >= 0 ? .leading : .trailing).combined(with: .opacity)
                                )
                            )
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    // 3 Interactive Tap Zones overlay (Left / Center / Right)
                    HStack(spacing: 0) {
                        Button {
                            triggerDemoTurn(delta: -1)
                        } label: {
                            zoneHintBadge(icon: "chevron.left", title: NSLocalizedString("guide_gestures_zone_prev", comment: ""))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                .padding(8)
                                .background(AppColors.accentBlue.opacity(0.05))
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                showDemoToolbar.toggle()
                            }
                        } label: {
                            zoneHintBadge(icon: "menubar.rectangle", title: NSLocalizedString("guide_gestures_zone_menu", comment: ""))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .padding(8)
                        }
                        .buttonStyle(.plain)

                        Button {
                            triggerDemoTurn(delta: 1)
                        } label: {
                            zoneHintBadge(icon: "chevron.right", title: NSLocalizedString("guide_gestures_zone_next", comment: ""))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                .padding(8)
                                .background(AppColors.accentBlue.opacity(0.06))
                        }
                        .buttonStyle(.plain)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .frame(height: 128)

                Text(NSLocalizedString("guide_gestures_try_hint", comment: ""))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
            }
        }
    }

    private func triggerDemoTurn(delta: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        demoDirection = delta
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            let next = interactiveDemoPage + delta
            if next < 1 {
                interactiveDemoPage = 3
            } else if next > 3 {
                interactiveDemoPage = 1
            } else {
                interactiveDemoPage = next
            }
            showDemoToolbar = false
        }
    }

    private func demoPageExcerpt(_ page: Int) -> String {
        switch page {
        case 1: return NSLocalizedString("guide_gestures_excerpt_1", comment: "")
        case 2: return NSLocalizedString("guide_gestures_excerpt_2", comment: "")
        default: return NSLocalizedString("guide_gestures_excerpt_3", comment: "")
        }
    }

    private func zoneHintBadge(icon: String, title: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .bold))
            Text(title)
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(AppColors.secondaryText)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: - Bottom Footer

    private var bottomFooterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(PageTurnGuideTopic.allCases) { topic in
                    Capsule()
                        .fill(selectedTopic == topic ? AppColors.actionFill : Color.primary.opacity(0.16))
                        .frame(width: selectedTopic == topic ? 20 : 6, height: 6)
                        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: selectedTopic)
                }
            }

            Spacer()

            if let nextTopic = PageTurnGuideTopic(rawValue: selectedTopic.rawValue + 1) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                        selectedTopic = nextTopic
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(NSLocalizedString("onboarding_tour_next", comment: ""))
                            .font(.system(size: 14.5, weight: .bold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .padding(.horizontal, 20)
                    .frame(height: 42)
                    .background(AppColors.primaryButtonFill, in: Capsule())
                }
                .buttonStyle(PremiumButtonStyle())
            } else {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dismiss()
                } label: {
                    Text(NSLocalizedString("guide_got_it", comment: ""))
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryButtonForeground)
                        .padding(.horizontal, 22)
                        .frame(height: 42)
                        .background(AppColors.primaryButtonFill, in: Capsule())
                }
                .buttonStyle(PremiumButtonStyle())
            }
        }
    }

    // MARK: - Shared Building Blocks

    private func guideScrollContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
    }

    private func stageCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(colorScheme == .dark ? 0.22 : 0.10),
                            AppColors.cardBackground,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            content()
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 168)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(tint.opacity(colorScheme == .dark ? 0.25 : 0.14), lineWidth: 0.9)
        )
    }

    private func guideHeading(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 21, weight: .bold, design: .serif))
                .foregroundStyle(AppColors.primaryText)
            Text(subtitle)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(AppColors.secondaryText)
                .lineSpacing(2)
        }
    }

    private struct GuideStepItem: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
    }

    private func stepsCard(tint: Color, steps: [GuideStepItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(tint.opacity(colorScheme == .dark ? 0.20 : 0.11))
                            .frame(width: 34, height: 34)
                        Image(systemName: step.icon)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(tint)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(step.title)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(step.detail)
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if index < steps.count - 1 {
                    Divider().padding(.leading, 60)
                }
            }
        }
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.75)
        )
    }

    private func miniTargetChip(icon: String, label: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppColors.accentBlue)
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)
        }
        .frame(width: 48, height: 48)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private func secondaryActionButton(
        icon: String,
        title: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .opacity(0.65)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(tint.opacity(colorScheme == .dark ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.22), lineWidth: 0.8)
            )
        }
        .buttonStyle(PremiumButtonStyle())
    }
}
