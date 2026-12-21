//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

struct CloudSyncSettingsView: View {
    let service: CloudSyncService?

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
        List {
            if proPurchase.hasProAccess {
                syncControlsSection
            } else {
                previewHeroSection
                previewFeaturesSection
                upgradeSection
                ForEach(previewDetailKeys, id: \.self) { key in
                    Section(CloudSyncL10n.text("cloud_sync_\(key)_title")) {
                        Text(CloudSyncL10n.text("cloud_sync_\(key)_body"))
                    }
                }
            }
        }
        .meSettingsList()
        .navigationTitle(CloudSyncL10n.text("cloud_sync_section"))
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

    private var syncControlsSection: some View {
        Section {
            Toggle(isOn: enabledBinding) {
                Label {
                    Text(CloudSyncL10n.text("cloud_sync_toggle"))
                } icon: {
                    Image(systemName: "icloud").foregroundStyle(AppColors.accentBlue)
                }
            }

            HStack(spacing: 12) {
                Text(CloudSyncL10n.text("cloud_sync_status"))
                Spacer(minLength: 12)
                HStack(spacing: 7) {
                    if status.isBusy { ProgressView().controlSize(.small) }
                    else { Image(systemName: status.display.icon).foregroundStyle(status.display.color) }
                    Text(status.display.title).foregroundStyle(status.display.color).multilineTextAlignment(.trailing)
                }
            }

            HStack(spacing: 12) {
                Text(CloudSyncL10n.text("cloud_sync_last_success"))
                Spacer(minLength: 12)
                Text(lastSuccessText).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }

            if shouldOfferRetry {
                Button { Task { await service?.syncNow() } } label: {
                    Label(CloudSyncL10n.text("cloud_sync_sync_now"), systemImage: "arrow.clockwise")
                }
            }

            if let diagnosis {
                DisclosureGroup(CloudSyncL10n.text("cloud_sync_diagnostics")) {
                    Text(diagnosis).font(.footnote).textSelection(.enabled)
                }
            }
        } footer: {
            Text(statusDetail).foregroundStyle(statusDetailColor)
        }
    }

    private var previewHeroSection: some View {
        Section {
            VStack(spacing: 12) {
                if UIImage(named: "PaywallHeroArt") != nil {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 132)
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
                Text(CloudSyncL10n.text("cloud_sync_preview_title")).font(.title3.bold()).multilineTextAlignment(.center)
                Text(CloudSyncL10n.text("cloud_sync_preview_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("PRO")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(AppColors.horizontalGradient, in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    private var previewFeaturesSection: some View {
        Section(CloudSyncL10n.text("cloud_sync_preview_features_title")) {
            ForEach(Array(previewFeatures.enumerated()), id: \.offset) { _, feature in
                HStack(alignment: .top, spacing: 12) {
                    MeIconBadge(icon: feature.icon, tint: feature.color, size: 32, iconSize: 15, cornerRadius: 8, fillOpacity: 0.12)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(CloudSyncL10n.text("cloud_sync_feature_\(feature.key)_title"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(CloudSyncL10n.text("cloud_sync_feature_\(feature.key)_subtitle"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var upgradeSection: some View {
        Section {
            Button { showPaywall = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(AppColors.horizontalGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(CloudSyncL10n.text("cloud_sync_pro_title"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(CloudSyncL10n.text("cloud_sync_pro_body"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    MeChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
        default: return .secondary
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
