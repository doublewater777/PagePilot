//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

struct CloudSyncSettingsView: View {
    let service: CloudSyncService?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isEnabled = CloudSyncAccessPolicy.canSync(
        isEnabled: CloudSyncPreferences.isEnabled,
        hasProAccess: ProPurchaseManager.shared.hasProAccess
    )
    @State private var status: CloudSyncStatus = CloudSyncAccessPolicy.canSync(
        isEnabled: CloudSyncPreferences.isEnabled,
        hasProAccess: ProPurchaseManager.shared.hasProAccess
    ) ? .starting : .disabled
    @State private var lastSuccessfulSync = UserDefaults.standard.object(forKey: CloudSyncPreferences.lastSuccessfulSyncKey) as? Date
    @State private var showPaywall = false
    @ObservedObject private var proPurchase = ProPurchaseManager.shared

    private let previewFeatures: [(icon: String, color: Color, key: String)] = [
        ("books.vertical.fill", .cyan, "books"),
        ("book.pages.fill", .blue, "progress"),
        ("highlighter", .orange, "annotations"),
        ("lock.shield.fill", .green, "private"),
    ]
    private let previewDetailKeys = ["first_sync", "conflicts", "deletions", "privacy"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EditorialSettingsHeader(
                    title: CloudSyncL10n.text("cloud_sync_section"),
                    badgeText: proPurchase.hasProAccess ? status.display.title : "PRO",
                    badgeColor: proPurchase.hasProAccess ? status.display.color : AppColors.accentBlue
                )

                if proPurchase.hasProAccess {
                    syncControlsCard
                    if shouldOfferRetry {
                        syncNowButton
                    }
                } else {
                    previewHeroCard
                    previewFeaturesCard
                    upgradeCard
                    previewDetailsCard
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
        .task { await reloadStatus(hasProAccess: proPurchase.hasProAccess) }
        .onReceive(NotificationCenter.default.publisher(for: .cloudSyncStatusDidChange)) { notification in
            guard proPurchase.hasProAccess, let newStatus = notification.object as? CloudSyncStatus else { return }
            status = newStatus
            if case .synced(let date) = newStatus { lastSuccessfulSync = date }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudSyncPreferenceDidChange)) { _ in
            isEnabled = proPurchase.hasProAccess && CloudSyncPreferences.isEnabled
            if !isEnabled { status = .disabled }
        }
        .onReceive(NotificationCenter.default.publisher(for: .proAccessDidChange)) { notification in
            let hasPro = notification.object as? Bool ?? proPurchase.hasProAccess
            isEnabled = hasPro && CloudSyncPreferences.isEnabled
            Task { await reloadStatus(hasProAccess: hasPro) }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .cloudSync, analyticsSource: "cloud_sync_preview_upgrade")
        }
    }

    private func reloadStatus(hasProAccess: Bool) async {
        guard hasProAccess else {
            isEnabled = false
            status = .disabled
            return
        }
        status = await service?.currentStatus() ?? .unavailable(CloudSyncL10n.text("cloud_sync_service_unavailable"))
        if case .synced(let date) = status {
            lastSuccessfulSync = date
        } else {
            lastSuccessfulSync = UserDefaults.standard.object(forKey: CloudSyncPreferences.lastSuccessfulSyncKey) as? Date
        }
    }

    private var syncControlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    MeIconBadge(
                        icon: "icloud.fill",
                        tint: isEnabled ? AppColors.accentBlue : .secondary,
                        size: 44, iconSize: 20, cornerRadius: 13,
                        fillOpacity: colorScheme == .dark ? 0.22 : 0.12
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(CloudSyncL10n.text("cloud_sync_preview_title"))
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(CloudSyncL10n.text("cloud_sync_preview_subtitle"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)

                Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.35 : 0.6)

                Toggle(isOn: enabledBinding) {
                    Text(CloudSyncL10n.text("cloud_sync_toggle"))
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(AppColors.primaryText)
                }
                .tint(AppColors.actionFill)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.35 : 0.6)

                HStack(spacing: 12) {
                    Text(CloudSyncL10n.text("cloud_sync_status"))
                        .font(.system(size: 15))
                        .foregroundStyle(AppColors.secondaryText)
                    Spacer(minLength: 12)
                    HStack(spacing: 7) {
                        if status.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: status.display.icon).foregroundStyle(status.display.color)
                        }
                        Text(status.display.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(status.display.color)
                            .multilineTextAlignment(.trailing)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.35 : 0.6)

                HStack(spacing: 12) {
                    Text(CloudSyncL10n.text("cloud_sync_last_success"))
                        .font(.system(size: 15))
                        .foregroundStyle(AppColors.secondaryText)
                    Spacer(minLength: 12)
                    Text(lastSuccessText)
                        .font(.system(size: 14.5))
                        .foregroundStyle(AppColors.primaryText)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                if let diagnosis {
                    Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.35 : 0.6)
                    DisclosureGroup(CloudSyncL10n.text("cloud_sync_diagnostics")) {
                        Text(diagnosis)
                            .font(.footnote)
                            .foregroundStyle(AppColors.secondaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .meElevatedCard(cornerRadius: 20, padding: nil)

            Text(statusDetail)
                .font(.caption)
                .foregroundStyle(statusDetailColor)
                .padding(.horizontal, 6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var syncNowButton: some View {
        HStack {
            Spacer()
            Button {
                meImpact()
                Task { await service?.syncNow() }
            } label: {
                Label(CloudSyncL10n.text("cloud_sync_sync_now"), systemImage: "arrow.clockwise")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(
                        Capsule()
                            .fill(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.20 : 0.11))
                    )
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    private var previewHeroCard: some View {
        VStack(spacing: 12) {
            if UIImage(named: "PaywallHeroArt") != nil {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 142)
                    .overlay { Image("PaywallHeroArt").resizable().scaledToFill() }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Image(systemName: "icloud.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 68, height: 68)
                    .background(AppColors.accentBlue.opacity(0.12), in: Circle())
            }
            Text(CloudSyncL10n.text("cloud_sync_preview_title"))
                .font(.system(size: 20, weight: .bold, design: .serif))
                .foregroundStyle(AppColors.primaryText)
                .multilineTextAlignment(.center)
            Text(CloudSyncL10n.text("cloud_sync_preview_subtitle"))
                .font(.subheadline)
                .foregroundStyle(AppColors.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .meElevatedCard(cornerRadius: 20, padding: nil)
    }

    private var previewFeaturesCard: some View {
        EditorialSettingsGroup(caption: CloudSyncL10n.text("cloud_sync_preview_features_title")) {
            ForEach(Array(previewFeatures.enumerated()), id: \.offset) { index, feature in
                HStack(alignment: .top, spacing: 12) {
                    MeIconBadge(icon: feature.icon, tint: feature.color, size: 32, iconSize: 15, cornerRadius: 9, fillOpacity: 0.13)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(CloudSyncL10n.text("cloud_sync_feature_\(feature.key)_title"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(CloudSyncL10n.text("cloud_sync_feature_\(feature.key)_subtitle"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(15)
                if index < previewFeatures.count - 1 {
                    Divider().padding(.leading, 58).opacity(colorScheme == .dark ? 0.35 : 0.6)
                }
            }
        }
    }

    private var upgradeCard: some View {
        Button { showPaywall = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(AppColors.horizontalGradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(CloudSyncL10n.text("cloud_sync_pro_title"))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(CloudSyncL10n.text("cloud_sync_pro_body"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                MeChevron()
            }
            .padding(16)
            .meElevatedCard(cornerRadius: 20, highlight: AppColors.accentBlue, padding: nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var previewDetailsCard: some View {
        EditorialSettingsGroup {
            ForEach(Array(previewDetailKeys.enumerated()), id: \.offset) { index, key in
                VStack(alignment: .leading, spacing: 5) {
                    Text(CloudSyncL10n.text("cloud_sync_\(key)_title"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(CloudSyncL10n.text("cloud_sync_\(key)_body"))
                        .font(.system(size: 13))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(15)
                if index < previewDetailKeys.count - 1 {
                    Divider().padding(.leading, 15).opacity(colorScheme == .dark ? 0.35 : 0.6)
                }
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { isEnabled }, set: { newValue in
            guard proPurchase.hasProAccess else {
                isEnabled = false
                showPaywall = true
                return
            }
            isEnabled = newValue
            status = newValue ? .starting : .disabled
            CloudSyncPreferences.setEnabled(newValue, in: .standard)
        })
    }

    private var lastSuccessText: String {
        guard let lastSuccessfulSync else { return CloudSyncL10n.text("cloud_sync_never_synced") }
        let formatter = DateFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: lastSuccessfulSync)
    }

    private var diagnosis: String? {
        switch status {
        case .failed(let reason, _), .unavailable(let reason): return reason
        default: return nil
        }
    }

    private var shouldOfferRetry: Bool {
        switch status {
        case .queued, .failed, .unavailable: return isEnabled
        default: return false
        }
    }

    private var statusDetail: String {
        switch status {
        case .disabled: return CloudSyncL10n.text("cloud_sync_disabled_detail")
        case .queued: return CloudSyncL10n.text("cloud_sync_queued_detail")
        case .starting, .syncing: return CloudSyncL10n.text("cloud_sync_syncing_detail")
        case .synced: return CloudSyncL10n.text("cloud_sync_synced_detail")
        case .unavailable: return CloudSyncL10n.text("cloud_sync_unavailable_detail")
        case .failed(_, let name):
            if let name, let type = CloudSyncRecordType.allCases.first(where: { name.hasPrefix($0.recordNamePrefix + "-") }) {
                return CloudSyncL10n.text("cloud_sync_pending_" + type.recordNamePrefix)
            }
            return CloudSyncL10n.text("cloud_sync_failed_detail")
        }
    }

    private var statusDetailColor: Color {
        switch status {
        case .unavailable, .failed: return .red
        default: return AppColors.secondaryText
        }
    }
}

enum CloudSyncL10n {
    static func text(_ key: String) -> String {
        NSLocalizedString(key, tableName: "CloudSync", bundle: .main, value: key, comment: "iCloud sync settings")
    }
}

private extension CloudSyncStatus {
    var display: (title: String, icon: String, color: Color) {
        switch self {
        case .disabled: return (CloudSyncL10n.text("cloud_sync_status_off"), "icloud.slash", .secondary)
        case .starting: return (CloudSyncL10n.text("cloud_sync_status_connecting"), "arrow.triangle.2.circlepath", .blue)
        case .syncing: return (CloudSyncL10n.text("cloud_sync_status_syncing"), "arrow.triangle.2.circlepath", .blue)
        case .queued: return (CloudSyncL10n.text("cloud_sync_status_queued"), "clock", .secondary)
        case .synced: return (CloudSyncL10n.text("cloud_sync_status_synced"), "checkmark.circle.fill", .green)
        case .unavailable: return (CloudSyncL10n.text("cloud_sync_status_unavailable"), "exclamationmark.triangle.fill", .red)
        case .failed: return (CloudSyncL10n.text("cloud_sync_status_failed"), "exclamationmark.triangle.fill", .red)
        }
    }
}
