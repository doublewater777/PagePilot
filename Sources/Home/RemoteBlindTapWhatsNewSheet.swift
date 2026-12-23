//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - Existing-User Upgrade & What's New Policy

enum RemoteControlWhatsNewPolicy {
    static let releaseID = "watch_blind_tap_v2"

    enum Keys {
        static let bootstrapped = "pagepilot_remote_mode_bootstrapped_v1"
        static let seenReleaseID = "pagepilot_whats_new_seen_release_id"
        static let pendingReleaseID = "pagepilot_whats_new_pending_release_id"
    }

    private static let priorInstallMarkerKeys: [String] = [
        OnboardingSamplePublication.initialSeedDoneKey,
        OnboardingSamplePublication.hasSeenOnboardingKey,
        ProPurchaseManager.migrationKey,
        "entitlements_isPro",
        "com.panyang.pagepilot.posthog.distinct_id",
        "lastReadIds",
        "review_appLaunchCount",
    ]

    static func isPriorInstall(defaults: UserDefaults = .standard) -> Bool {
        priorInstallMarkerKeys.contains { key in
            guard let value = defaults.object(forKey: key) else { return false }
            if let b = value as? Bool { return b }
            if let i = value as? Int { return i > 0 }
            return true
        }
    }

    @discardableResult
    static func bootstrapIfNeeded(defaults: UserDefaults = .standard) -> RemoteTurnControlStyle {
        let styleKey = RemoteTurnControlStyle.userDefaultsKey
        if defaults.bool(forKey: Keys.bootstrapped) {
            if defaults.string(forKey: Keys.seenReleaseID) != releaseID {
                defaults.set(releaseID, forKey: Keys.pendingReleaseID)
            }
            return defaults.string(forKey: styleKey).flatMap(RemoteTurnControlStyle.init(rawValue:)) ?? .blindTap
        }

        let isPrior = isPriorInstall(defaults: defaults)
        let style: RemoteTurnControlStyle = isPrior ? .classicButtons : .blindTap
        if !isPrior || defaults.string(forKey: styleKey) == nil {
            defaults.set(style.rawValue, forKey: styleKey)
        }
        if isPrior {
            defaults.set(releaseID, forKey: Keys.pendingReleaseID)
        } else {
            markWhatsNewSeen(defaults: defaults)
        }
        defaults.set(true, forKey: Keys.bootstrapped)
        return style
    }

    static func shouldShowWhatsNew(defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: Keys.pendingReleaseID) == releaseID
            && defaults.string(forKey: Keys.seenReleaseID) != releaseID
    }

    static func markWhatsNewSeen(defaults: UserDefaults = .standard) {
        defaults.set(releaseID, forKey: Keys.seenReleaseID)
        defaults.removeObject(forKey: Keys.pendingReleaseID)
    }

    static func applyChoice(_ style: RemoteTurnControlStyle, defaults: UserDefaults = .standard, syncToWatch: Bool = true) {
        defaults.set(style.rawValue, forKey: RemoteTurnControlStyle.userDefaultsKey)
        markWhatsNewSeen(defaults: defaults)
        if syncToWatch { WatchPageTurnSettings().syncToWatch() }
    }
}

// MARK: - Reusable Setting Card (WatchSettingsView + RemoteHubView)

struct RemoteControlStyleCard: View {
    @AppStorage(RemoteTurnControlStyle.userDefaultsKey)
    private var styleRaw: String = RemoteTurnControlStyle.blindTap.rawValue
    @Environment(\.colorScheme) private var colorScheme
    let analyticsSource: String

    private var selectedStyle: RemoteTurnControlStyle { RemoteTurnControlStyle(rawValue: styleRaw) ?? .blindTap }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HomeIconBadge(systemName: "hand.tap.fill", size: 34, fontSize: 18, cornerRadius: 10, fillOpacity: colorScheme == .dark ? 0.18 : 0.10)
                VStack(alignment: .leading, spacing: 2) {
                    Text("remote_style_setting_title").font(.system(size: 15, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    Text("remote_style_setting_subtitle").font(.system(size: 12)).foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                styleOption(.blindTap, title: "remote_style_blind_tap_title", detail: "remote_style_blind_tap_detail")
                styleOption(.classicButtons, title: "remote_style_classic_title", detail: "remote_style_classic_detail")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .homeRimCard(cornerRadius: 18, colorScheme: colorScheme)
    }

    private func styleOption(_ style: RemoteTurnControlStyle, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        let isSelected = selectedStyle == style
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            guard selectedStyle != style else { return }
            homeImpact()
            withAnimation(.easeOut(duration: 0.18)) { styleRaw = style.rawValue }
            var settings = WatchPageTurnSettings()
            settings.remoteControlStyle = style
            settings.syncToWatch()
            Analytics.shared.log(.remoteControlStyleChanged(style: style.rawValue, source: analyticsSource))
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(AppColors.primaryText).lineLimit(1).minimumScaleFactor(0.85)
                Text(detail).font(.caption2).foregroundStyle(AppColors.secondaryText).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                isSelected ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.09)
                    : Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03),
                in: shape
            )
            .overlay(shape.strokeBorder(
                isSelected ? AppColors.accentBlue : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
                lineWidth: isSelected ? 1.5 : 0.75
            ))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Animated Watch Blind-Tap What's New Sheet

struct RemoteBlindTapWhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(RemoteTurnControlStyle.userDefaultsKey)
    private var styleRaw: String = RemoteTurnControlStyle.classicButtons.rawValue

    @State private var didChoose = false
    @State private var didLogShown = false
    let isDebugPreview: Bool

    init(isDebugPreview: Bool = false) { self.isDebugPreview = isDebugPreview }

    private var isAlreadyBlindTap: Bool {
        RemoteTurnControlStyle(rawValue: styleRaw) == .blindTap
    }

    private static let darkroomAmber = Color(red: 187 / 255, green: 149 / 255, blue: 107 / 255)

    private static let gestureChips: [(icon: String, tintAmber: Bool, label: LocalizedStringKey, sublabel: LocalizedStringKey)] = [
        ("hand.tap.fill", false, "whats_new_chip_next_action", "whats_new_chip_next_result"),
        ("arrow.down", true, "whats_new_chip_prev_action", "whats_new_chip_prev_result"),
        ("digitalcrown.arrow.clockwise", false, "whats_new_chip_crown_action", "whats_new_chip_crown_result"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "applewatch")
                                .font(.caption.weight(.semibold))
                            Text("whats_new_watch_badge")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Self.darkroomAmber)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Self.darkroomAmber.opacity(colorScheme == .dark ? 0.18 : 0.13), in: Capsule())

                        Text("whats_new_blind_tap_title")
                            .font(.system(.title2, design: .serif, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)

                        Text("whats_new_blind_tap_subtitle")
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)

                    WatchBlindTapGestureShowcase(initialStep: .prevSwipe)

                    HStack(spacing: 10) {
                        ForEach(Array(Self.gestureChips.enumerated()), id: \.offset) { _, chip in
                            let tint = chip.tintAmber ? Self.darkroomAmber : AppColors.accentBlue
                            VStack(spacing: 6) {
                                Image(systemName: chip.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(tint)
                                    .frame(width: 34, height: 34)
                                    .background(tint.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Circle())
                                Text(chip.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(AppColors.primaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Text(chip.sublabel)
                                    .font(.caption2)
                                    .foregroundStyle(chip.tintAmber ? Self.darkroomAmber : AppColors.secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 6)
                            .homeRimCard(cornerRadius: 16, colorScheme: colorScheme)
                        }
                    }

                    VStack(spacing: 8) {
                        if isAlreadyBlindTap {
                            Button { choose(.blindTap) } label: { Text("whats_new_got_it_cta") }
                                .buttonStyle(PaintedButtonStyle())

                            Button { choose(.classicButtons) } label: {
                                Text("whats_new_switch_classic_cta")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppColors.secondaryText)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button { choose(.blindTap) } label: { Text("whats_new_switch_blind_cta") }
                                .buttonStyle(PaintedButtonStyle())

                            Button { choose(.classicButtons) } label: {
                                Text("whats_new_keep_classic_cta")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppColors.secondaryText)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        Text("whats_new_switch_anytime_note")
                            .font(.caption)
                            .foregroundStyle(AppColors.tertiaryText)
                            .multilineTextAlignment(.center)
                            .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .background(AppColors.paper.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    .accessibilityLabel(Text("close_button"))
                }
            }
        }
        .appSheetStyle(.content)
        .onAppear {
            guard !isDebugPreview, !didLogShown else { return }
            didLogShown = true
            Analytics.shared.log(.whatsNewShown(releaseID: RemoteControlWhatsNewPolicy.releaseID))
        }
        .onDisappear {
            guard !didChoose, !isDebugPreview else { return }
            RemoteControlWhatsNewPolicy.markWhatsNewSeen()
            Analytics.shared.log(.whatsNewRemoteModeChosen(choice: "dismissed", releaseID: RemoteControlWhatsNewPolicy.releaseID))
        }
    }

    private func choose(_ style: RemoteTurnControlStyle) {
        didChoose = true
        homeImpact(.medium)
        if !isDebugPreview {
            RemoteControlWhatsNewPolicy.applyChoice(style)
            Analytics.shared.log(.whatsNewRemoteModeChosen(choice: style.rawValue, releaseID: RemoteControlWhatsNewPolicy.releaseID))
        }
        dismiss()
    }
}

// MARK: - Interactive Animated Watch Gesture Stage

struct WatchBlindTapGestureShowcase: View {
    enum Step: Int, CaseIterable, Identifiable {
        case nextTap = 0
        case prevSwipe = 1
        case crownTurn = 2

        var id: Int { rawValue }

        var pillKey: LocalizedStringKey {
            switch self {
            case .nextTap: return "whats_new_demo_pill_next"
            case .prevSwipe: return "whats_new_demo_pill_prev"
            case .crownTurn: return "whats_new_demo_pill_crown"
            }
        }

        var captionKey: LocalizedStringKey {
            switch self {
            case .nextTap: return "whats_new_demo_caption_next"
            case .prevSwipe: return "whats_new_demo_caption_prev"
            case .crownTurn: return "whats_new_demo_caption_crown"
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace

    @State private var activeStep: Step
    @State private var cycleToken = UUID()
    @State private var gestureProgress: CGFloat = 0
    @State private var isGestureActive = false
    @State private var displayedPage = 42
    @State private var pageTurnDelta = 0
    @State private var crownSpinOffset: CGFloat = 0

    let statusBadge: (dotColor: Color, text: String)?

    init(initialStep: Step = .prevSwipe, statusBadge: (dotColor: Color, text: String)? = nil) {
        _activeStep = State(initialValue: initialStep)
        self.statusBadge = statusBadge
    }

    private static let amber = Color(red: 187 / 255, green: 149 / 255, blue: 107 / 255)
    private static let warmInk = Color(red: 184 / 255, green: 174 / 255, blue: 160 / 255)

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 26) {
                watchMockup
                syncArrow
                miniBookMockup
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .padding(.bottom, 4)

            Text(activeStep.captionKey)
                .font(.caption.weight(.semibold))
                .foregroundStyle(activeStep == .prevSwipe ? Self.amber : AppColors.primaryText)
                .multilineTextAlignment(.center)
                .animation(.easeInOut(duration: 0.2), value: activeStep)
                .padding(.horizontal, 12)

            HStack(spacing: 6) {
                ForEach(Step.allCases) { step in
                    let isSelected = activeStep == step
                    Button {
                        homeImpact()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            activeStep = step
                        }
                        cycleToken = UUID()
                    } label: {
                        Text(step.pillKey)
                            .font(.caption2.weight(isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.black : AppColors.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Self.amber)
                                        .matchedGeometryEffect(id: "watchDemoPill", in: pillNamespace)
                                } else {
                                    Capsule()
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, statusBadge == nil ? 12 : 6)

            if let statusBadge {
                HStack(spacing: 6) {
                    Circle().fill(statusBadge.dotColor).frame(width: 7, height: 7)
                    Text(statusBadge.text)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(AppColors.cardBackground.opacity(0.9), in: Capsule())
                .padding(.bottom, 12)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 22 / 255, green: 21 / 255, blue: 20 / 255) : Color(red: 245 / 255, green: 241 / 255, blue: 234 / 255))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Self.amber.opacity(colorScheme == .dark ? 0.28 : 0.24), lineWidth: 1)
        )
        .task(id: cycleToken) {
            await runGestureLoop()
        }
    }

    // MARK: - Watch Mockup

    private var watchMockup: some View {
        let bezelShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        let screenShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        return ZStack(alignment: .trailing) {
            // Top & bottom strap stubs
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(red: 46 / 255, green: 109 / 255, blue: 120 / 255).opacity(0.85))
                    .frame(width: 56, height: 14)
                    .offset(y: 4)
                Spacer(minLength: 112)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(red: 46 / 255, green: 109 / 255, blue: 120 / 255).opacity(0.85))
                    .frame(width: 56, height: 14)
                    .offset(y: -4)
            }
            .frame(height: 140)
            .frame(maxWidth: .infinity)

            // Watch case & pure-black darkroom OLED face
            bezelShape
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.26), Color(white: 0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 102, height: 122)
                .overlay(bezelShape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1.2))
                .overlay {
                    ZStack {
                        screenShape
                            .fill(Color.black)
                            .padding(6)

                        screenShape
                            .strokeBorder(Self.amber.opacity(0.32), lineWidth: 0.8)
                            .padding(10)

                        watchScreenOverlay
                    }
                    .clipShape(screenShape)
                }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)

            // Digital Crown
            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(activeStep == .crownTurn ? Self.amber : Color(white: 0.42))
                    .frame(width: 7, height: 24)
                    .overlay {
                        VStack(spacing: 2.5) {
                            ForEach(0..<4, id: \.self) { _ in
                                Capsule()
                                    .fill(Color.black.opacity(0.35))
                                    .frame(width: 5, height: 1.2)
                            }
                        }
                        .offset(y: crownSpinOffset)
                        .clipped()
                    }
                    .scaleEffect(y: activeStep == .crownTurn && isGestureActive ? 1.08 : 1.0)

                if activeStep == .crownTurn {
                    VStack(spacing: 26) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 7))
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 7))
                    }
                    .foregroundStyle(Self.amber.opacity(isGestureActive ? 1.0 : 0.55))
                    .offset(x: 11)
                }
            }
            .offset(x: 4, y: -18)
        }
        .frame(width: 118, height: 140)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var watchScreenOverlay: some View {
        switch activeStep {
        case .nextTap:
            ZStack {
                Image(systemName: "chevron.right")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(isGestureActive ? Self.amber : Self.warmInk.opacity(0.5))
                    .scaleEffect(isGestureActive ? 1.14 : 1.0)
                    .offset(x: isGestureActive ? 3 : 0)

                // Expanding tap ripple + fingertip
                Circle()
                    .stroke(Self.amber.opacity(isGestureActive ? 0.0 : 0.72), lineWidth: 1.8)
                    .frame(width: isGestureActive ? 54 : 18, height: isGestureActive ? 54 : 18)
                    .opacity(reduceMotion ? 0.55 : (gestureProgress > 0.05 ? 1 : 0))

                Circle()
                    .fill(Self.amber.opacity(reduceMotion ? 0.35 : (isGestureActive ? 0.55 : 0.22)))
                    .frame(width: 18, height: 18)
                    .scaleEffect(isGestureActive ? 0.82 : 1.05)
                    .offset(y: 12)
            }

        case .prevSwipe:
            ZStack {
                // Center chevron flips to glowing warm-amber "<" on swipe down
                Image(systemName: "chevron.left")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Self.amber.opacity(isGestureActive || reduceMotion ? 0.96 : 0.38))
                    .scaleEffect(isGestureActive ? 1.12 : 0.96)
                    .offset(x: isGestureActive ? -3 : 0)

                // Luminous vertical downward swipe trail & moving fingertip
                let topY: CGFloat = -28
                let bottomY: CGFloat = 28
                let currentY = reduceMotion ? 16 : (topY + (bottomY - topY) * gestureProgress)
                let trailHeight = max(8, currentY - topY)

                VStack(spacing: 0) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Self.amber.opacity(0.05), Self.amber.opacity(0.85)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 4, height: trailHeight)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Self.amber)
                        .offset(y: -2)
                }
                .offset(y: topY + trailHeight / 2)
                .opacity(reduceMotion ? 0.9 : (gestureProgress > 0.02 ? 1 : 0))

                Circle()
                    .fill(Self.amber.opacity(0.9))
                    .frame(width: 15, height: 15)
                    .shadow(color: Self.amber.opacity(0.65), radius: 5)
                    .offset(y: currentY)
                    .opacity(reduceMotion ? 0.9 : (gestureProgress > 0.01 ? 1 : 0))
            }

        case .crownTurn:
            ZStack {
                Image(systemName: pageTurnDelta < 0 ? "chevron.left" : "chevron.right")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Self.amber.opacity(isGestureActive || reduceMotion ? 0.94 : 0.48))
                    .offset(x: isGestureActive ? (pageTurnDelta < 0 ? -3 : 3) : 0)

                Image(systemName: "digitalcrown.arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Self.warmInk.opacity(0.75))
                    .offset(y: 30)
            }
        }
    }

    // MARK: - Sync Arrow & Mini Turning Book Page

    private var syncArrow: some View {
        VStack(spacing: 4) {
            Image(systemName: pageTurnDelta < 0 ? "arrow.uturn.backward" : "arrow.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Self.amber)
                .scaleEffect(isGestureActive ? 1.15 : 0.95)
            Text(pageTurnDelta < 0 ? "-1" : "+1")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Self.amber.opacity(0.9))
        }
        .animation(.easeOut(duration: 0.2), value: pageTurnDelta)
        .accessibilityHidden(true)
    }

    private var miniBookMockup: some View {
        let pageShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            // Back page layer for depth
            pageShape
                .fill(Color(red: 235 / 255, green: 229 / 255, blue: 217 / 255))
                .frame(width: 82, height: 108)
                .offset(x: 3, y: 3)

            // Active page
            pageShape
                .fill(Color(red: 251 / 255, green: 248 / 255, blue: 241 / 255))
                .frame(width: 82, height: 108)
                .overlay(pageShape.strokeBorder(Color.black.opacity(0.12), lineWidth: 0.8))
                .overlay {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Spacer()
                            Text("p.\(displayedPage)")
                                .font(.system(size: 9.5, weight: .bold, design: .serif))
                                .monospacedDigit()
                                .foregroundStyle(Self.amber)
                        }
                        ForEach(0..<6, id: \.self) { row in
                            Capsule()
                                .fill(Color.black.opacity(row == 0 ? 0.28 : 0.14))
                                .frame(width: row == 5 ? 40 : (row == 0 ? 48 : 60), height: row == 0 ? 4 : 3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .id(displayedPage)
                    .transition(.asymmetric(
                        insertion: .move(edge: pageTurnDelta < 0 ? .leading : .trailing).combined(with: .opacity),
                        removal: .move(edge: pageTurnDelta < 0 ? .trailing : .leading).combined(with: .opacity)
                    ))
                }
                .clipped()
                .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
        }
        .accessibilityHidden(true)
    }

    // MARK: - Choreography Loop

    @MainActor
    private func runGestureLoop() async {
        if reduceMotion {
            applyStaticState(for: activeStep)
            return
        }

        while !Task.isCancelled {
            await playAnimation(for: activeStep)
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let nextRaw = (activeStep.rawValue + 1) % Step.allCases.count
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                activeStep = Step(rawValue: nextRaw) ?? .nextTap
            }
        }
    }

    @MainActor
    private func applyStaticState(for step: Step) {
        gestureProgress = 1
        isGestureActive = true
        switch step {
        case .nextTap:
            pageTurnDelta = 1
            displayedPage = 43
        case .prevSwipe:
            pageTurnDelta = -1
            displayedPage = 42
        case .crownTurn:
            pageTurnDelta = 1
            displayedPage = 43
        }
    }

    @MainActor
    private func playAnimation(for step: Step) async {
        isGestureActive = false
        gestureProgress = 0
        crownSpinOffset = 0

        switch step {
        case .nextTap:
            pageTurnDelta = 1
            displayedPage = 42
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.42)) {
                isGestureActive = true
                gestureProgress = 1
            }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                displayedPage = 43
            }
            try? await Task.sleep(for: .milliseconds(950))
            withAnimation(.easeOut(duration: 0.25)) {
                isGestureActive = false
            }

        case .prevSwipe:
            pageTurnDelta = -1
            displayedPage = 43
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.72)) {
                gestureProgress = 1
                isGestureActive = true
            }
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
                displayedPage = 42
            }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.easeOut(duration: 0.25)) {
                isGestureActive = false
            }

        case .crownTurn:
            pageTurnDelta = 1
            displayedPage = 42
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                isGestureActive = true
                crownSpinOffset = 3.5
            }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                displayedPage = 43
            }
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            pageTurnDelta = -1
            withAnimation(.easeInOut(duration: 0.45)) {
                crownSpinOffset = -3.5
            }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                displayedPage = 42
            }
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation(.easeOut(duration: 0.25)) {
                isGestureActive = false
                crownSpinOffset = 0
            }
        }
    }
}
