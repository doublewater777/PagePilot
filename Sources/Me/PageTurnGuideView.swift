//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

enum PageTurnGuideTopic: Int, CaseIterable, Identifiable {
    case watch = 0, remoteControl = 1, accessories = 2, readerGestures = 3
    var id: Int { rawValue }

    var shortTitleKey: String {
        switch self {
        case .watch: return "guide_tab_watch"
        case .remoteControl: return "guide_tab_remote"
        case .accessories: return "guide_tab_accessories"
        case .readerGestures: return "guide_tab_gestures"
        }
    }

    var iconName: String {
        switch self {
        case .watch: return "applewatch"
        case .remoteControl: return "ipad.and.iphone"
        case .accessories: return "keyboard"
        case .readerGestures: return "hand.tap"
        }
    }
}

/// Visual-first animated playbook demonstrating Apple Watch, Phone-to-iPad/Mac Remote,
/// Accessories/Auto-Turn, and Reader gestures with minimal text.
struct PageTurnGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var watchService = WatchPageTurnService.shared

    @State private var selectedTopic: PageTurnGuideTopic
    @Namespace private var topicNamespace
    @State private var interactiveDemoPage = 1
    @State private var demoDirection = 1
    @State private var showDemoToolbar = false
    @State private var showWatchStayAwakeGuide = false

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

    private static let darkroomAmber = Color(red: 187 / 255, green: 149 / 255, blue: 107 / 255)
    private static let darkroomWarmInk = Color(red: 184 / 255, green: 174 / 255, blue: 160 / 255)

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topicSelectorBar.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
                TabView(selection: $selectedTopic) {
                    guidePage(
                        tint: AppColors.accentBlue,
                        titleKey: "guide_watch_title",
                        chips: [
                            ("hand.tap.fill", false, "whats_new_chip_next_action", "whats_new_chip_next_result"),
                            ("arrow.down", true, "whats_new_chip_prev_action", "whats_new_chip_prev_result"),
                            ("digitalcrown.arrow.clockwise", false, "whats_new_chip_crown_action", "whats_new_chip_crown_result"),
                        ],
                        cta: onOpenWatchSettings.map { (icon: "applewatch", titleKey: "guide_watch_cta", action: $0) },
                        secondaryCta: (icon: "hand.raised.fingers.spread", titleKey: "watch_off_wrist_entry_title", action: { showWatchStayAwakeGuide = true })
                    ) { watchVisualStage }
                    .tag(PageTurnGuideTopic.watch)

                    guidePage(
                        tint: .indigo,
                        titleKey: "guide_remote_title",
                        chips: [
                            ("hand.tap.fill", false, "whats_new_chip_next_action", "whats_new_chip_next_result"),
                            ("arrow.down", true, "whats_new_chip_prev_action", "whats_new_chip_prev_result"),
                            ("moon.fill", false, "guide_chip_dim_action", "guide_chip_dim_result"),
                        ],
                        cta: onOpenPhoneRemote.map { (icon: "ipad.and.iphone", titleKey: "guide_remote_cta", action: $0) }
                    ) { PhoneRemoteGestureShowcase() }
                    .tag(PageTurnGuideTopic.remoteControl)

                    guidePage(
                        tint: AppColors.accentTeal,
                        titleKey: "guide_accessories_title",
                        chips: [
                            ("speaker.wave.2", false, "tour_control_label_volume", "guide_chip_volume_result"),
                            ("keyboard", false, "tour_control_label_clicker", "guide_chip_clicker_result"),
                            ("play.circle", true, "reader_bar_auto_turn", "guide_chip_auto_result"),
                        ],
                        cta: nil
                    ) { AccessoriesVisualShowcase() }
                    .tag(PageTurnGuideTopic.accessories)

                    guidePage(
                        tint: AppColors.accentBlue,
                        titleKey: "guide_gestures_title",
                        chips: [
                            ("hand.tap", false, "guide_chip_tap_sides_action", "guide_chip_tap_sides_result"),
                            ("menubar.rectangle", false, "guide_chip_tap_center_action", "guide_chip_tap_center_result"),
                            ("lock.shield", true, "guide_chip_touch_lock_action", "guide_chip_touch_lock_result"),
                        ],
                        cta: nil
                    ) { interactiveReaderStage }
                    .tag(PageTurnGuideTopic.readerGestures)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                bottomFooterBar.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 16)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(meL10n("guide_sheet_title"))
            .environment(\.locale, AppAppearancePreferences.locale)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(meL10n("done_button")) { dismiss() } } }
            .sheet(isPresented: $showWatchStayAwakeGuide) {
                WatchStayAwakeGuideSheet(onSwitchToPhoneRemote: onOpenPhoneRemote.map { action in
                    {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { action() }
                    }
                })
                .appSheetStyle(.content)
            }
            .onAppear { watchService.activate() }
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
                            meImpact()
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { selectedTopic = topic }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: topic.iconName).font(.system(size: 11.5, weight: .semibold))
                                Text(meL10n(topic.shortTitleKey)).font(.system(size: 12, weight: isSelected ? .bold : .semibold)).lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.secondaryText)
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 7.5)
                            .background {
                                if isSelected {
                                    Capsule().fill(AppColors.primaryButtonFill)
                                        .matchedGeometryEffect(id: "guideTopicPill", in: topicNamespace)
                                } else {
                                    Capsule().fill(AppColors.cardBackground)
                                        .overlay(Capsule().stroke(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.06), lineWidth: 0.75))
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
                withAnimation(.easeInOut(duration: 0.24)) { scrollProxy.scrollTo(newValue, anchor: .center) }
            }
        }
    }

    // MARK: - Watch Stage

    private var watchVisualStage: some View {
        let isReceiver = PagePilotReaderHost.isSupported
        let isReady = isReceiver
            ? watchService.peerHostState.connectedPeerCount > 0
            : watchService.watchAvailability == .ready
        let statusDotColor: Color = isReady ? .green : (isReceiver ? AppColors.accentBlue : .orange)
        return WatchBlindTapGestureShowcase(
            initialStep: .prevSwipe,
            statusBadge: (dotColor: statusDotColor, text: watchStatusSummary)
        )
    }

    private var watchStatusSummary: String {
        if PagePilotReaderHost.isSupported {
            return meL10n(watchService.peerHostState.connectedPeerCount > 0 ? "ipad_page_turn_phone_linked" : "turn_device_watch_relay")
        }
        switch watchService.watchAvailability {
        case .checking: return meL10n("watch_checking_connection")
        case .connectionFailed: return meL10n("watch_connection_failed_title")
        case .ready: return meL10n("guide_watch_status_ready")
        case .unreachable: return meL10n("guide_watch_status_open_app")
        case .appNotInstalled: return meL10n("guide_watch_status_install")
        case .unpaired, .unsupported: return meL10n("guide_watch_status_unpaired")
        }
    }

    // MARK: - Interactive Reader Stage

    private var interactiveReaderStage: some View {
        let pageShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 12) {
            ZStack {
                pageShape
                    .fill(colorScheme == .dark ? Color(red: 28 / 255, green: 27 / 255, blue: 25 / 255) : Color(red: 251 / 255, green: 248 / 255, blue: 241 / 255))
                    .overlay(pageShape.stroke(Color.primary.opacity(0.12), lineWidth: 1))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(meL10n("guide_gestures_demo_page", interactiveDemoPage))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(AppColors.accentBlue)
                            .contentTransition(.numericText())
                        Spacer()
                        if showDemoToolbar {
                            HStack(spacing: 8) {
                                Image(systemName: "list.bullet")
                                Image(systemName: "textformat.size")
                                Image(systemName: "moon.stars")
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppColors.accentBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(AppColors.accentBlue.opacity(0.14), in: Capsule())
                            .transition(.scale.combined(with: .opacity))
                        }
                    }

                    Text(demoPageExcerpt(interactiveDemoPage))
                        .font(.system(size: 14, design: .serif))
                        .foregroundStyle(AppColors.primaryText)
                        .lineSpacing(4)
                        .id(interactiveDemoPage)
                        .transition(.asymmetric(
                            insertion: .move(edge: demoDirection >= 0 ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: demoDirection >= 0 ? .leading : .trailing).combined(with: .opacity)
                        ))

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                HStack(spacing: 0) {
                    tapZoneButton(icon: "chevron.left", titleKey: "guide_gestures_zone_prev", alignment: .bottomLeading, tintOpacity: 0.06) {
                        triggerDemoTurn(delta: -1)
                    }
                    tapZoneButton(icon: "menubar.rectangle", titleKey: "guide_gestures_zone_menu", alignment: .bottom, tintOpacity: 0) {
                        meImpact()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { showDemoToolbar.toggle() }
                    }
                    tapZoneButton(icon: "chevron.right", titleKey: "guide_gestures_zone_next", alignment: .bottomTrailing, tintOpacity: 0.08) {
                        triggerDemoTurn(delta: 1)
                    }
                }
                .clipShape(pageShape)
            }
            .frame(height: 196)
            .shadow(color: .black.opacity(0.06), radius: 8, y: 3)

            Text(meL10n("guide_gestures_try_hint"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppColors.accentBlue)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.14 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.24 : 0.14), lineWidth: 0.9)
        )
    }

    private func tapZoneButton(
        icon: String, titleKey: String, alignment: Alignment, tintOpacity: Double, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(meL10n(titleKey)).font(.system(size: 10.5, weight: .bold))
            }
            .foregroundStyle(AppColors.secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(10)
            .background(tintOpacity > 0 ? AppColors.accentBlue.opacity(tintOpacity) : .clear)
        }
        .buttonStyle(.plain)
    }

    private func triggerDemoTurn(delta: Int) {
        meImpact()
        demoDirection = delta
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            interactiveDemoPage = ((interactiveDemoPage - 1 + delta + 3) % 3) + 1
            showDemoToolbar = false
        }
    }

    private func demoPageExcerpt(_ page: Int) -> String {
        switch page {
        case 1: return meL10n("guide_gestures_excerpt_1")
        case 2: return meL10n("guide_gestures_excerpt_2")
        default: return meL10n("guide_gestures_excerpt_3")
        }
    }

    // MARK: - Bottom Footer

    private var bottomFooterBar: some View {
        let nextTopic = PageTurnGuideTopic(rawValue: selectedTopic.rawValue + 1)
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(PageTurnGuideTopic.allCases) { topic in
                    Capsule()
                        .fill(selectedTopic == topic ? AppColors.actionFill : Color.primary.opacity(0.16))
                        .frame(width: selectedTopic == topic ? 20 : 6, height: 6)
                        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: selectedTopic)
                }
            }
            Spacer()
            Button {
                meImpact()
                if let nextTopic { withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) { selectedTopic = nextTopic } }
                else { dismiss() }
            } label: {
                HStack(spacing: 5) {
                    Text(meL10n(nextTopic != nil ? "onboarding_tour_next" : "guide_got_it")).font(.system(size: 14.5, weight: .bold))
                    if nextTopic != nil { Image(systemName: "arrow.right").font(.system(size: 12.5, weight: .bold)) }
                }
                .foregroundStyle(AppColors.primaryButtonForeground)
                .padding(.horizontal, nextTopic != nil ? 20 : 22)
                .frame(height: 42)
                .background(AppColors.primaryButtonFill, in: Capsule())
            }
            .buttonStyle(PremiumButtonStyle())
        }
    }

    // MARK: - Shared Compact Visual Page Layout

    private func guidePage<Stage: View>(
        tint: Color,
        titleKey: String,
        chips: [(icon: String, tintAmber: Bool, labelKey: String, sublabelKey: String)],
        cta: (icon: String, titleKey: String, action: () -> Void)?,
        secondaryCta: (icon: String, titleKey: String, action: () -> Void)? = nil,
        @ViewBuilder stage: () -> Stage
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                stage()

                Text(meL10n(titleKey))
                    .font(.system(size: 20, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.primaryText)
                    .padding(.horizontal, 2)

                HStack(spacing: 10) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                        let chipTint = chip.tintAmber ? Self.darkroomAmber : tint
                        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                        VStack(spacing: 6) {
                            Image(systemName: chip.icon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(chipTint)
                                .frame(width: 34, height: 34)
                                .background(chipTint.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Circle())
                            Text(meL10n(chip.labelKey))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppColors.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text(meL10n(chip.sublabelKey))
                                .font(.caption2)
                                .foregroundStyle(chip.tintAmber ? Self.darkroomAmber : AppColors.secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 6)
                        .background(AppColors.cardBackground, in: shape)
                        .overlay(shape.stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75))
                    }
                }

                if let secondaryCta {
                    secondaryActionButton(icon: secondaryCta.icon, title: meL10n(secondaryCta.titleKey), tint: AppColors.accentTeal) {
                        secondaryCta.action()
                    }
                }

                if let cta {
                    secondaryActionButton(icon: cta.icon, title: meL10n(cta.titleKey), tint: tint) { cta.action(); dismiss() }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
    }

    private func secondaryActionButton(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { meImpact(); action() } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14.5, weight: .semibold))
                Text(title).font(.system(size: 14.5, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).opacity(0.65)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(tint.opacity(colorScheme == .dark ? 0.16 : 0.09), in: shape)
            .overlay(shape.stroke(tint.opacity(0.22), lineWidth: 0.8))
        }
        .buttonStyle(PremiumButtonStyle())
    }
}

// MARK: - Animated Phone Remote -> iPad/Mac Showcase

private struct PhoneRemoteGestureShowcase: View {
    enum Step: Int, CaseIterable, Identifiable {
        case nextTap = 0
        case prevSwipe = 1
        case dimScreen = 2
        var id: Int { rawValue }

        var pillKey: String {
            switch self {
            case .nextTap: return "whats_new_demo_pill_next"
            case .prevSwipe: return "whats_new_demo_pill_prev"
            case .dimScreen: return "guide_remote_demo_pill_dim"
            }
        }

        var captionKey: String {
            switch self {
            case .nextTap: return "guide_remote_demo_caption_next"
            case .prevSwipe: return "guide_remote_demo_caption_prev"
            case .dimScreen: return "guide_remote_demo_caption_dim"
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace

    @State private var activeStep: Step = .prevSwipe
    @State private var cycleToken = UUID()
    @State private var gestureProgress: CGFloat = 0
    @State private var isGestureActive = false
    @State private var displayedPage = 42
    @State private var pageTurnDelta = 0
    @State private var isScreenDimmed = false

    private static let amber = Color(red: 187 / 255, green: 149 / 255, blue: 107 / 255)
    private static let warmInk = Color(red: 184 / 255, green: 174 / 255, blue: 160 / 255)

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                phoneMockup
                syncArrow
                tabletBookMockup
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .padding(.bottom, 4)

            Text(meL10n(activeStep.captionKey))
                .font(.caption.weight(.semibold))
                .foregroundStyle(activeStep == .prevSwipe ? Self.amber : AppColors.primaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            HStack(spacing: 6) {
                ForEach(Step.allCases) { step in
                    let isSelected = activeStep == step
                    Button {
                        meImpact()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { activeStep = step }
                        cycleToken = UUID()
                    } label: {
                        Text(meL10n(step.pillKey))
                            .font(.caption2.weight(isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.black : AppColors.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background {
                                if isSelected {
                                    Capsule().fill(Self.amber)
                                        .matchedGeometryEffect(id: "phoneDemoPill", in: pillNamespace)
                                } else {
                                    Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 22 / 255, green: 21 / 255, blue: 24 / 255) : Color(red: 243 / 255, green: 241 / 255, blue: 246 / 255))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Self.amber.opacity(colorScheme == .dark ? 0.28 : 0.24), lineWidth: 1)
        )
        .task(id: cycleToken) { await runLoop() }
    }

    private var phoneMockup: some View {
        let frameShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let padShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            frameShape
                .fill(Color.black)
                .frame(width: 78, height: 132)
                .overlay(frameShape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1.4))
                .overlay {
                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Capsule().fill(Self.warmInk.opacity(isScreenDimmed ? 0.25 : 0.55)).frame(width: 14, height: 3)
                            Spacer()
                            Image(systemName: "moon.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(activeStep == .dimScreen ? Self.amber : Self.warmInk.opacity(0.65))
                                .scaleEffect(activeStep == .dimScreen && isGestureActive ? 1.35 : 1.0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 9)

                        ZStack {
                            padShape
                                .fill(Color.black)
                                .overlay(padShape.strokeBorder(Self.amber.opacity(isScreenDimmed ? 0.14 : 0.36), lineWidth: 0.8))

                            phoneGestureOverlay
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 7)
                    }
                }
                .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var phoneGestureOverlay: some View {
        switch activeStep {
        case .nextTap:
            ZStack {
                Image(systemName: "chevron.right")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(isGestureActive ? Self.amber : Self.warmInk.opacity(0.45))
                    .scaleEffect(isGestureActive ? 1.12 : 1.0)
                Circle()
                    .stroke(Self.amber.opacity(isGestureActive ? 0.0 : 0.72), lineWidth: 1.6)
                    .frame(width: isGestureActive ? 46 : 16, height: isGestureActive ? 46 : 16)
                    .opacity(reduceMotion ? 0.5 : (gestureProgress > 0.05 ? 1 : 0))
                Circle()
                    .fill(Self.amber.opacity(isGestureActive ? 0.52 : 0.22))
                    .frame(width: 16, height: 16)
                    .offset(y: 12)
            }

        case .prevSwipe:
            ZStack {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Self.amber.opacity(isGestureActive || reduceMotion ? 0.95 : 0.35))
                let topY: CGFloat = -24
                let bottomY: CGFloat = 24
                let currentY = reduceMotion ? 14 : (topY + (bottomY - topY) * gestureProgress)
                let trailHeight = max(8, currentY - topY)
                VStack(spacing: 0) {
                    Capsule()
                        .fill(LinearGradient(colors: [Self.amber.opacity(0.05), Self.amber.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 3.5, height: trailHeight)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Self.amber)
                        .offset(y: -2)
                }
                .offset(y: topY + trailHeight / 2)
                .opacity(reduceMotion ? 0.9 : (gestureProgress > 0.02 ? 1 : 0))

                Circle()
                    .fill(Self.amber.opacity(0.9))
                    .frame(width: 13, height: 13)
                    .offset(y: currentY)
                    .opacity(reduceMotion ? 0.9 : (gestureProgress > 0.01 ? 1 : 0))
            }

        case .dimScreen:
            VStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Self.warmInk.opacity(isScreenDimmed ? 0.22 : 0.65))
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Self.amber.opacity(isScreenDimmed ? 0.85 : 0.35))
            }
        }
    }

    private var syncArrow: some View {
        VStack(spacing: 4) {
            Image(systemName: activeStep == .dimScreen ? "moon.fill" : (pageTurnDelta < 0 ? "arrow.uturn.backward" : "arrow.right"))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Self.amber)
            if activeStep != .dimScreen {
                Text(pageTurnDelta < 0 ? "-1" : "+1")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Self.amber.opacity(0.9))
            }
        }
        .accessibilityHidden(true)
    }

    private var tabletBookMockup: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return shape
            .fill(Color(red: 251 / 255, green: 248 / 255, blue: 241 / 255))
            .frame(width: 124, height: 96)
            .overlay(shape.strokeBorder(Color.black.opacity(0.16), lineWidth: 1.4))
            .overlay {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("iPad · Mac").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Color.black.opacity(0.45))
                        Spacer()
                        Text("p.\(displayedPage)")
                            .font(.system(size: 9.5, weight: .bold, design: .serif))
                            .monospacedDigit()
                            .foregroundStyle(Self.amber)
                    }
                    Divider().opacity(0.4)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(Color.black.opacity(0.25)).frame(width: 72, height: 4)
                        Capsule().fill(Color.black.opacity(0.14)).frame(width: 96, height: 3)
                        Capsule().fill(Color.black.opacity(0.14)).frame(width: 88, height: 3)
                        Capsule().fill(Color.black.opacity(0.12)).frame(width: 64, height: 3)
                    }
                    .id(displayedPage)
                    .transition(.asymmetric(
                        insertion: .move(edge: pageTurnDelta < 0 ? .leading : .trailing).combined(with: .opacity),
                        removal: .move(edge: pageTurnDelta < 0 ? .trailing : .leading).combined(with: .opacity)
                    ))
                    Spacer(minLength: 0)
                }
                .padding(10)
            }
            .clipped()
            .shadow(color: .black.opacity(0.10), radius: 5, y: 3)
            .accessibilityHidden(true)
    }

    @MainActor
    private func runLoop() async {
        if reduceMotion {
            gestureProgress = 1
            isGestureActive = true
            isScreenDimmed = activeStep == .dimScreen
            pageTurnDelta = activeStep == .prevSwipe ? -1 : 1
            displayedPage = activeStep == .prevSwipe ? 42 : 43
            return
        }

        while !Task.isCancelled {
            isGestureActive = false
            gestureProgress = 0
            isScreenDimmed = false

            switch activeStep {
            case .nextTap:
                pageTurnDelta = 1
                displayedPage = 42
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.42)) { isGestureActive = true; gestureProgress = 1 }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { displayedPage = 43 }
                try? await Task.sleep(for: .milliseconds(1050))

            case .prevSwipe:
                pageTurnDelta = -1
                displayedPage = 43
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.72)) { gestureProgress = 1; isGestureActive = true }
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { displayedPage = 42 }
                try? await Task.sleep(for: .milliseconds(950))

            case .dimScreen:
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.55)) { isGestureActive = true; isScreenDimmed = true }
                try? await Task.sleep(for: .milliseconds(1300))
            }

            guard !Task.isCancelled else { return }
            let nextRaw = (activeStep.rawValue + 1) % Step.allCases.count
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                activeStep = Step(rawValue: nextRaw) ?? .nextTap
            }
        }
    }
}

// MARK: - Visual Accessories & Auto-Turn Showcase (Real Paintings + Live Sweep)

private struct AccessoriesVisualShowcase: View {
    enum Mode: Int, CaseIterable, Identifiable {
        case volume = 0
        case clicker = 1
        case autoTurn = 2
        var id: Int { rawValue }

        var pillKey: String {
            switch self {
            case .volume: return "tour_control_label_volume"
            case .clicker: return "tour_control_label_clicker"
            case .autoTurn: return "reader_bar_auto_turn"
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace

    @State private var mode: Mode = .volume
    @State private var autoProgress: CGFloat = 0
    @State private var autoPage = 42

    private static let amber = Color(red: 187 / 255, green: 149 / 255, blue: 107 / 255)
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom != .phone }

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                switch mode {
                case .volume:
                    paintingPreview(name: isPad ? "TourTurnVolumePad" : "TourTurnVolume", badgeIcon: "speaker.wave.2", badgeKey: "guide_chip_volume_result")
                case .clicker:
                    paintingPreview(name: isPad ? "TourTurnClickerPad" : "TourTurnClicker", badgeIcon: "keyboard", badgeKey: "guide_chip_clicker_result")
                case .autoTurn:
                    autoTurnPreview
                }
            }
            .frame(height: 186)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 12)

            HStack(spacing: 6) {
                ForEach(Mode.allCases) { item in
                    let isSelected = mode == item
                    Button {
                        meImpact()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { mode = item }
                    } label: {
                        Text(meL10n(item.pillKey))
                            .font(.caption2.weight(isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.white : AppColors.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background {
                                if isSelected {
                                    Capsule().fill(AppColors.accentTeal)
                                        .matchedGeometryEffect(id: "accDemoPill", in: pillNamespace)
                                } else {
                                    Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppColors.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.26 : 0.18), lineWidth: 1)
        )
        .task(id: mode) {
            guard mode == .autoTurn else { return }
            if reduceMotion {
                autoProgress = 0.65
                return
            }
            while !Task.isCancelled {
                autoProgress = 0
                withAnimation(.linear(duration: 2.0)) { autoProgress = 1 }
                try? await Task.sleep(for: .milliseconds(2050))
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    autoPage = autoPage >= 44 ? 42 : autoPage + 1
                }
            }
        }
    }

    private func paintingPreview(name: String, badgeIcon: String, badgeKey: String) -> some View {
        ZStack(alignment: .bottomLeading) {
            Image(name)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            LinearGradient(colors: [.clear, Color.black.opacity(0.45)], startPoint: .center, endPoint: .bottom)

            HStack(spacing: 6) {
                Image(systemName: badgeIcon).font(.caption.weight(.bold))
                Text(meL10n(badgeKey)).font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(10)
        }
    }

    private var autoTurnPreview: some View {
        let pageShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack {
            LinearGradient(
                colors: [Self.amber.opacity(colorScheme == .dark ? 0.18 : 0.14), AppColors.paper],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(spacing: 12) {
                pageShape
                    .fill(Color(red: 251 / 255, green: 248 / 255, blue: 241 / 255))
                    .frame(width: 146, height: 112)
                    .overlay(pageShape.strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
                    .overlay {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(Self.amber)
                                Spacer()
                                Text("p.\(autoPage)")
                                    .font(.system(size: 10, weight: .bold, design: .serif))
                                    .monospacedDigit()
                                    .foregroundStyle(Self.amber)
                            }
                            ForEach(0..<4, id: \.self) { row in
                                Capsule()
                                    .fill(Color.black.opacity(row == 0 ? 0.24 : 0.13))
                                    .frame(width: row == 3 ? 72 : 112, height: row == 0 ? 4.5 : 3.5)
                            }
                            Spacer(minLength: 0)
                            GeometryReader { bar in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.black.opacity(0.08))
                                    Capsule().fill(Self.amber).frame(width: bar.size.width * autoProgress)
                                }
                            }
                            .frame(height: 3)
                        }
                        .padding(12)
                        .id(autoPage)
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                    }
                    .clipped()
                    .shadow(color: .black.opacity(0.10), radius: 6, y: 3)

                HStack(spacing: 5) {
                    Image(systemName: "moon.zzz.fill").font(.caption2).foregroundStyle(Self.amber)
                    Text(meL10n("guide_chip_auto_result")).font(.caption.weight(.semibold)).foregroundStyle(AppColors.secondaryText)
                }
            }
        }
    }
}
