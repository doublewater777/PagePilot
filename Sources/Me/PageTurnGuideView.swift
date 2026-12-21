//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

enum PageTurnGuideTopic: Int, CaseIterable, Identifiable {
    case watch = 0, remoteControl = 1, readerGestures = 2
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

/// Interactive visual playbook teaching Apple Watch, Phone-to-iPad/Mac Remote, and Reader gestures.
struct PageTurnGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var watchService = WatchPageTurnService.shared

    @State private var selectedTopic: PageTurnGuideTopic
    @Namespace private var topicNamespace
    @State private var stagePhase = false
    @State private var interactiveDemoPage = 1
    @State private var demoDirection = 1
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
                topicSelectorBar.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
                TabView(selection: $selectedTopic) {
                    guidePage(
                        tint: AppColors.accentBlue, titleKey: "guide_watch_title", subtitleKey: "guide_watch_subtitle",
                        steps: [
                            ("square.and.arrow.down.on.square", "guide_watch_step1_title", "guide_watch_step1_detail"),
                            ("digitalcrown.arrow.clockwise", "guide_watch_step2_title", "guide_watch_step2_detail"),
                            ("ipad.and.iphone", "guide_watch_step3_title", "guide_watch_step3_detail"),
                        ],
                        cta: onOpenWatchSettings.map { (icon: "applewatch", titleKey: "guide_watch_cta", action: $0) }
                    ) { watchVisualStage }
                    .tag(PageTurnGuideTopic.watch)

                    guidePage(
                        tint: .indigo, titleKey: "guide_remote_title", subtitleKey: "guide_remote_subtitle",
                        steps: [
                            ("ipad.landscape", "guide_remote_step1_title", "guide_remote_step1_detail"),
                            ("iphone.radiowaves.left.and.right", "guide_remote_step2_title", "guide_remote_step2_detail"),
                            ("hand.draw", "guide_remote_step3_title", "guide_remote_step3_detail"),
                        ],
                        cta: onOpenPhoneRemote.map { (icon: "ipad.and.iphone", titleKey: "guide_remote_cta", action: $0) }
                    ) { remoteVisualStage }
                    .tag(PageTurnGuideTopic.remoteControl)

                    guidePage(
                        tint: AppColors.accentBlue, titleKey: "guide_gestures_title", subtitleKey: "guide_gestures_subtitle",
                        steps: [
                            ("hand.tap", "guide_gestures_step1_title", "guide_gestures_step1_detail"),
                            ("slider.horizontal.below.rectangle", "guide_gestures_step2_title", "guide_gestures_step2_detail"),
                            ("moon.stars", "guide_gestures_step3_title", "guide_gestures_step3_detail"),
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
            .onAppear {
                watchService.activate()
                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { stagePhase = true }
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

    // MARK: - Visual Stages

    private var watchVisualStage: some View {
        let isReceiver = PagePilotReaderHost.isSupported
        let isReady = isReceiver
            ? watchService.peerHostState.connectedPeerCount > 0
            : watchService.watchAvailability == .ready
        let statusDotColor: Color = isReady ? .green : (isReceiver ? AppColors.accentBlue : .orange)
        let bodyShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return stageCard(tint: AppColors.accentBlue) {
            VStack(spacing: 14) {
                HStack(spacing: 24) {
                    ZStack(alignment: .trailing) {
                        bodyShape.fill(Color(uiColor: .systemGray6).opacity(colorScheme == .dark ? 0.45 : 0.95))
                            .frame(width: 92, height: 112)
                            .overlay(bodyShape.stroke(Color.primary.opacity(0.16), lineWidth: 2))
                            .overlay {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .fill(Color(red: 16 / 255, green: 21 / 255, blue: 33 / 255))
                                    .padding(6)
                                    .overlay {
                                        VStack(spacing: 6) {
                                            ZStack {
                                                Circle().fill(AppColors.accentBlue.opacity(stagePhase ? 0.34 : 0.14))
                                                    .frame(width: stagePhase ? 46 : 36, height: stagePhase ? 46 : 36)
                                                Circle().fill(AppColors.accentGradient).frame(width: 34, height: 34)
                                                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold))
                                                    .foregroundStyle(.white).offset(x: stagePhase ? 2 : 0)
                                            }
                                            Text(meL10n("guide_watch_next_label"))
                                                .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white.opacity(0.84))
                                        }
                                    }
                            }
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(AppColors.actionFill)
                            .frame(width: 6, height: 22)
                            .offset(x: 4, y: -18)
                            .scaleEffect(y: stagePhase ? 1.08 : 0.96)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { index in
                                Circle()
                                    .fill(AppColors.accentBlue.opacity(stagePhase ? (0.35 + Double(index) * 0.25) : (0.75 - Double(index) * 0.2)))
                                    .frame(width: 6, height: 6)
                            }
                            Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(AppColors.accentBlue)
                        }
                        HStack(spacing: 8) {
                            ForEach(Array([("iphone", "iPhone"), ("ipad", "iPad"), ("laptopcomputer", "Mac")].enumerated()), id: \.offset) { _, item in
                                miniTargetChip(icon: item.0, label: item.1)
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    Circle().fill(statusDotColor).frame(width: 7, height: 7)
                    Text(watchStatusSummary).font(.system(size: 12, weight: .semibold)).foregroundStyle(AppColors.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(AppColors.cardBackground.opacity(0.9), in: Capsule())
            }
        }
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

    private var remoteVisualStage: some View {
        let phoneShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let readerShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return stageCard(tint: .indigo) {
            HStack(spacing: 18) {
                phoneShape.fill(AppColors.cardBackground)
                    .frame(width: 68, height: 108)
                    .overlay(phoneShape.stroke(Color.indigo.opacity(0.35), lineWidth: 1.5))
                    .overlay {
                        VStack(spacing: 8) {
                            Capsule().fill(Color.primary.opacity(0.15)).frame(width: 20, height: 3)
                            Spacer()
                            ZStack {
                                Circle().fill(Color.indigo.opacity(stagePhase ? 0.28 : 0.10))
                                    .frame(width: stagePhase ? 34 : 22, height: stagePhase ? 34 : 22)
                                Image(systemName: "hand.point.up.left.fill").font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.indigo).offset(y: stagePhase ? -3 : 3)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }

                Image(systemName: "wave.3.right").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.indigo.opacity(stagePhase ? 0.9 : 0.35))

                readerShape.fill(AppColors.cardBackground)
                    .frame(width: 132, height: 96)
                    .overlay(readerShape.stroke(Color.primary.opacity(0.12), lineWidth: 1.2))
                    .overlay {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                ForEach([Color.red, .orange, .green], id: \.self) { Circle().fill($0.opacity(0.55)).frame(width: 5, height: 5) }
                                Spacer()
                                Text("iPad · Mac").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(AppColors.tertiaryText)
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(Color.indigo.opacity(0.28)).frame(width: 78, height: 6)
                                ForEach(Array(([102, 94, 84] as [CGFloat]).enumerated()), id: \.offset) { _, width in
                                    RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(width == 84 ? 0.09 : 0.12)).frame(width: width, height: 4)
                                }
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

    private var interactiveReaderStage: some View {
        let pageShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return stageCard(tint: AppColors.accentBlue) {
            VStack(spacing: 10) {
                ZStack {
                    pageShape.fill(AppColors.cardBackground).overlay(pageShape.stroke(Color.primary.opacity(0.10), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(meL10n("guide_gestures_demo_page", interactiveDemoPage))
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
                            .transition(.asymmetric(
                                insertion: .move(edge: demoDirection >= 0 ? .trailing : .leading).combined(with: .opacity),
                                removal: .move(edge: demoDirection >= 0 ? .leading : .trailing).combined(with: .opacity)
                            ))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    HStack(spacing: 0) {
                        tapZoneButton(icon: "chevron.left", titleKey: "guide_gestures_zone_prev", alignment: .bottomLeading, tintOpacity: 0.05) {
                            triggerDemoTurn(delta: -1)
                        }
                        tapZoneButton(icon: "menubar.rectangle", titleKey: "guide_gestures_zone_menu", alignment: .bottom, tintOpacity: 0) {
                            meImpact()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { showDemoToolbar.toggle() }
                        }
                        tapZoneButton(icon: "chevron.right", titleKey: "guide_gestures_zone_next", alignment: .bottomTrailing, tintOpacity: 0.06) {
                            triggerDemoTurn(delta: 1)
                        }
                    }
                    .clipShape(pageShape)
                }
                .frame(height: 128)

                Text(meL10n("guide_gestures_try_hint")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AppColors.accentBlue)
            }
        }
    }

    private func tapZoneButton(
        icon: String, titleKey: String, alignment: Alignment, tintOpacity: Double, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9.5, weight: .bold))
                Text(meL10n(titleKey)).font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(AppColors.secondaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.ultraThinMaterial, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(8)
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

    // MARK: - Shared Building Blocks

    private func guidePage<Stage: View>(
        tint: Color, titleKey: String, subtitleKey: String,
        steps: [(icon: String, titleKey: String, detailKey: String)],
        cta: (icon: String, titleKey: String, action: () -> Void)?,
        @ViewBuilder stage: () -> Stage
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                stage()
                VStack(alignment: .leading, spacing: 4) {
                    Text(meL10n(titleKey)).font(.system(size: 21, weight: .bold, design: .serif)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n(subtitleKey)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(AppColors.secondaryText).lineSpacing(2)
                }
                stepsCard(tint: tint, steps: steps)
                if let cta {
                    secondaryActionButton(icon: cta.icon, title: meL10n(cta.titleKey), tint: tint) { cta.action(); dismiss() }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
    }

    private func stageCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(
                colors: [tint.opacity(colorScheme == .dark ? 0.22 : 0.10), AppColors.cardBackground],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            content().padding(.horizontal, 16).padding(.vertical, 18)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 168)
        .overlay(shape.stroke(tint.opacity(colorScheme == .dark ? 0.25 : 0.14), lineWidth: 0.9))
    }

    private func stepsCard(tint: Color, steps: [(icon: String, titleKey: String, detailKey: String)]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    MeIconBadge(icon: step.icon, tint: tint, size: 34, iconSize: 14.5, cornerRadius: 10,
                                fillOpacity: colorScheme == .dark ? 0.20 : 0.11)
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(meL10n(step.titleKey)).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                        Text(meL10n(step.detailKey))
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                if index < steps.count - 1 { Divider().padding(.leading, 60) }
            }
        }
        .background(AppColors.cardBackground, in: shape)
        .overlay(shape.stroke(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), lineWidth: 0.75))
    }

    private func miniTargetChip(icon: String, label: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(AppColors.accentBlue)
            Text(label).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(AppColors.secondaryText)
        }
        .frame(width: 48, height: 48)
        .background(AppColors.cardBackground, in: shape)
        .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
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
