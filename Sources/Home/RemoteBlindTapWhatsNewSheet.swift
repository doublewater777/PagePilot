//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - Existing-User Upgrade & What's New Policy

enum RemoteControlWhatsNewPolicy {
    static let releaseID = "blind_tap_v1"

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
            return defaults.string(forKey: styleKey).flatMap(RemoteTurnControlStyle.init(rawValue:)) ?? .blindTap
        }

        let isPrior = isPriorInstall(defaults: defaults)
        let style: RemoteTurnControlStyle = isPrior ? .classicButtons : .blindTap
        if !isPrior || defaults.string(forKey: styleKey) == nil {
            defaults.set(style.rawValue, forKey: styleKey)
        }
        if isPrior {
            if defaults.string(forKey: Keys.seenReleaseID) != releaseID {
                defaults.set(releaseID, forKey: Keys.pendingReleaseID)
            }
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

// MARK: - What's New Sheet (Upgrading Existing Users)

struct RemoteBlindTapWhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var didChoose = false
    @State private var didLogShown = false
    let isDebugPreview: Bool

    init(isDebugPreview: Bool = false) { self.isDebugPreview = isDebugPreview }

    private static let features: [(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey)] = [
        ("moon.fill", "whats_new_point_blind_title", "whats_new_point_blind_detail"),
        ("book.pages", "whats_new_point_curl_title", "whats_new_point_curl_detail"),
        ("envelope", "whats_new_point_email_title", "whats_new_point_email_detail"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        HomeIconBadge(systemName: "hand.tap.fill", size: 64, fontSize: 30, cornerRadius: 18, fillOpacity: colorScheme == .dark ? 0.18 : 0.10)
                        Text("whats_new_blind_tap_title")
                            .font(.system(.title2, design: .serif, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                        Text("whats_new_blind_tap_subtitle")
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.top, 12)

                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(Self.features.enumerated()), id: \.offset) { index, item in
                            if index > 0 { Divider().padding(.leading, 44) }
                            HStack(alignment: .top, spacing: 12) {
                                HomeIconBadge(systemName: item.icon, size: 32, fontSize: 16, cornerRadius: 9, fillOpacity: colorScheme == .dark ? 0.18 : 0.10)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(AppColors.primaryText)
                                    Text(item.detail).font(.caption).foregroundStyle(AppColors.secondaryText).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(16)
                    .homeRimCard(cornerRadius: 18, colorScheme: colorScheme)

                    VStack(spacing: 8) {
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

                        Text("whats_new_switch_anytime_note")
                            .font(.caption)
                            .foregroundStyle(AppColors.tertiaryText)
                            .multilineTextAlignment(.center)
                            .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .background(AppColors.paper.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppColors.secondaryText)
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
