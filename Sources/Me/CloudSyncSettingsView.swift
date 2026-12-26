//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Security
import SwiftUI
import UIKit
import UniformTypeIdentifiers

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EditorialSettingsHeader(
                    title: CloudSyncL10n.text("cloud_sync_section"),
                    badgeText: proPurchase.hasProAccess ? status.display.title : "PRO",
                    badgeColor: proPurchase.hasProAccess ? status.display.color : AppColors.accentBlue
                )

                if proPurchase.hasProAccess {
                    iCloudDeviceChainCard(isActive: isEnabled, tint: status.display.color)
                    syncControlsCard
                    if shouldOfferRetry {
                        syncNowButton
                    }
                } else {
                    iCloudDeviceChainCard(isActive: true, tint: AppColors.accentBlue)
                    upgradeCard
                    previewDetailsGrid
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

    private func iCloudDeviceChainCard(isActive: Bool, tint: Color) -> some View {
        let activeTint = isActive ? tint : AppColors.secondaryText
        return VStack(spacing: 14) {
            HStack(spacing: 0) {
                chainDeviceNode(icon: "iphone", label: "iPhone", tint: activeTint, active: isActive)
                chainFlowArrow(tint: activeTint, active: isActive)
                VStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(activeTint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                            .frame(width: 48, height: 48)
                        Image(systemName: isActive ? "icloud.fill" : "icloud.slash")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(activeTint)
                    }
                    Text("iCloud")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(activeTint)
                }
                .frame(maxWidth: .infinity)
                chainFlowArrow(tint: activeTint, active: isActive)
                chainDeviceNode(icon: "ipad.landscape", label: "iPad / Mac", tint: activeTint, active: isActive)
            }
            .padding(.top, 2)

            HStack(spacing: 6) {
                ForEach(Array(previewFeatures.enumerated()), id: \.offset) { _, feature in
                    HStack(spacing: 4) {
                        Image(systemName: feature.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(feature.color)
                        Text(CloudSyncL10n.text("cloud_sync_feature_\(feature.key)_title"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .background(
                        feature.color.opacity(colorScheme == .dark ? 0.15 : 0.08),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
            }
        }
        .meElevatedCard(cornerRadius: 20, highlight: isActive ? activeTint.opacity(0.6) : nil)
    }

    private func chainDeviceNode(icon: String, label: String, tint: Color, active: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(active ? AppColors.primaryText : AppColors.tertiaryText)
                .frame(height: 36)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    private func chainFlowArrow(tint: Color, active: Bool) -> some View {
        HStack(spacing: 3) {
            Circle().fill(tint.opacity(active ? 0.55 : 0.25)).frame(width: 3, height: 3)
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint.opacity(active ? 0.85 : 0.35))
            Circle().fill(tint.opacity(active ? 0.55 : 0.25)).frame(width: 3, height: 3)
        }
        .padding(.bottom, 16)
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

    private var previewDetailsGrid: some View {
        let items: [(icon: String, tint: Color, key: String, shortKey: String)] = [
            ("bolt.horizontal.circle.fill", .cyan, "first_sync", "cloud_sync_card_first_sync"),
            ("arrow.triangle.merge", AppColors.accentBlue, "conflicts", "cloud_sync_card_conflicts"),
            ("internaldrive.fill", .orange, "deletions", "cloud_sync_card_deletions"),
            ("lock.shield.fill", .green, "privacy", "cloud_sync_card_privacy"),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(items, id: \.key) { item in
                VStack(alignment: .leading, spacing: 8) {
                    MeIconBadge(
                        icon: item.icon,
                        tint: item.tint,
                        size: 32, iconSize: 15, cornerRadius: 9,
                        fillOpacity: colorScheme == .dark ? 0.20 : 0.11
                    )
                    Text(CloudSyncL10n.text("cloud_sync_\(item.key)_title"))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(meL10n(item.shortKey))
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(13)
                .meElevatedCard(cornerRadius: 16, padding: nil)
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

// MARK: - Power-User Knowledge & Library Sync (Obsidian Vault · Notion API · Calibre)

struct KnowledgeSyncSummary: Equatable {
    let bookCount: Int
    let highlightCount: Int
    let syncedAt: Date
}

enum KnowledgeSyncError: LocalizedError {
    case noFolderSelected
    case folderAccessDenied
    case noHighlightsToSync
    case invalidNotionConfig
    case invalidCalibreURL
    case notionAPIError(Int, String?)

    var errorDescription: String? {
        switch self {
        case .noFolderSelected: return meL10n("knowledge_sync_err_no_folder")
        case .folderAccessDenied: return meL10n("knowledge_sync_err_folder_access")
        case .noHighlightsToSync: return meL10n("knowledge_sync_err_no_highlights")
        case .invalidNotionConfig: return meL10n("knowledge_sync_err_notion_config")
        case .invalidCalibreURL: return meL10n("knowledge_sync_err_calibre_url")
        case let .notionAPIError(code, msg):
            if let msg, !msg.isEmpty { return "Notion HTTP \(code): \(msg)" }
            return "Notion HTTP \(code)"
        }
    }
}

enum ObsidianVaultSyncService {
    private static let bookmarkKey = "knowledge_obsidian_vault_bookmark"
    private static let folderNameKey = "knowledge_obsidian_vault_name"
    private static let lastSyncKey = "knowledge_obsidian_last_sync"

    static var savedFolderName: String? {
        UserDefaults.standard.string(forKey: folderNameKey)
    }

    static var lastSyncDate: Date? {
        UserDefaults.standard.object(forKey: lastSyncKey) as? Date
    }

    static func saveFolderBookmark(for url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        #if targetEnvironment(macCatalyst)
        let options: URL.BookmarkCreationOptions = .withSecurityScope
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: folderNameKey)
    }

    static func clearFolderBookmark() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: folderNameKey)
    }

    static func syncAllHighlights(
        books: [Book],
        highlights: [Highlight]
    ) throws -> KnowledgeSyncSummary {
        guard let bookmarkData = UserDefaults.standard.data(forKey: bookmarkKey) else {
            throw KnowledgeSyncError.noFolderSelected
        }
        var isStale = false
        #if targetEnvironment(macCatalyst)
        let resolveOptions: URL.BookmarkResolutionOptions = .withSecurityScope
        #else
        let resolveOptions: URL.BookmarkResolutionOptions = []
        #endif
        let folderURL = try URL(
            resolvingBookmarkData: bookmarkData,
            options: resolveOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        guard folderURL.startAccessingSecurityScopedResource() else {
            throw KnowledgeSyncError.folderAccessDenied
        }
        defer { folderURL.stopAccessingSecurityScopedResource() }

        if isStale {
            #if targetEnvironment(macCatalyst)
            let refreshOptions: URL.BookmarkCreationOptions = .withSecurityScope
            #else
            let refreshOptions: URL.BookmarkCreationOptions = []
            #endif
            if let refreshed = try? folderURL.bookmarkData(options: refreshOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
            }
        }

        let grouped = Dictionary(grouping: highlights, by: \.bookId)
        var syncedBooks = 0
        var syncedHighlights = 0
        var usedFilenames: Set<String> = []
        let coordinator = NSFileCoordinator(filePresenter: nil)

        for book in books {
            guard let bookId = book.id, let rawHighlights = grouped[bookId], !rawHighlights.isEmpty else { continue }
            let bookHighlights = rawHighlights.sorted { lhs, rhs in
                let lp = lhs.locator.locations.totalProgression ?? 0
                let rp = rhs.locator.locations.totalProgression ?? 0
                if lp != rp { return lp < rp }
                return lhs.created < rhs.created
            }
            let markdown = BookHighlightsMarkdownFormatter.format(
                title: book.title,
                authors: book.authors,
                highlights: bookHighlights,
                includeFrontmatter: true
            )
            guard !markdown.isEmpty else { continue }
            let baseStem = BookHighlightsMarkdownFormatter.sanitizedFilename(book.title)
            var candidate = "\(baseStem).md"
            if usedFilenames.contains(candidate.lowercased()) {
                candidate = "\(baseStem)-\(bookId.rawValue).md"
            }
            usedFilenames.insert(candidate.lowercased())
            let fileURL = folderURL.appendingPathComponent(candidate)
            var coordinationError: NSError?
            var writeError: Error?
            coordinator.coordinate(writingItemAt: fileURL, options: .forReplacing, error: &coordinationError) { targetURL in
                do {
                    try markdown.write(to: targetURL, atomically: true, encoding: .utf8)
                } catch {
                    writeError = error
                }
            }
            if let err = writeError ?? coordinationError {
                throw err
            }
            syncedBooks += 1
            syncedHighlights += bookHighlights.count
        }

        guard syncedHighlights > 0 else { throw KnowledgeSyncError.noHighlightsToSync }
        let now = Date()
        UserDefaults.standard.set(now, forKey: lastSyncKey)
        return KnowledgeSyncSummary(bookCount: syncedBooks, highlightCount: syncedHighlights, syncedAt: now)
    }
}

enum NotionNotesSyncService {
    private static let keychainService = "com.panyang.PagePilot.notionSync"
    private static let keychainAccount = "integrationToken"
    private static let databaseIDKey = "knowledge_notion_database_id"
    private static let lastSyncKey = "knowledge_notion_last_sync"
    private static let apiVersion = "2022-06-28"

    static var databaseID: String {
        get { UserDefaults.standard.string(forKey: databaseIDKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: databaseIDKey) }
    }

    static var lastSyncDate: Date? {
        UserDefaults.standard.object(forKey: lastSyncKey) as? Date
    }

    static func loadToken() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    /// Extracts a normalized 32-hex Notion Database ID from either a raw ID (with/without dashes) or a full Notion URL.
    static func extractDatabaseID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let stripped = trimmed.replacingOccurrences(of: "-", with: "")
        let pattern = #"[0-9a-fA-F]{32}"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: stripped, range: NSRange(stripped.startIndex..., in: stripped)),
              let range = Range(match.range, in: stripped) else { return nil }
        return String(stripped[range]).lowercased()
    }

    static func syncAllHighlights(
        books: [Book],
        highlights: [Highlight],
        token: String,
        rawDatabaseID: String,
        session: URLSession = .shared
    ) async throws -> KnowledgeSyncSummary {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty, let dbID = extractDatabaseID(from: rawDatabaseID) else {
            throw KnowledgeSyncError.invalidNotionConfig
        }

        let grouped = Dictionary(grouping: highlights, by: \.bookId)
        let booksWithHighlights = books.filter { book in
            guard let id = book.id else { return false }
            return !(grouped[id] ?? []).isEmpty
        }
        guard !booksWithHighlights.isEmpty else { throw KnowledgeSyncError.noHighlightsToSync }

        // 1. Discover title property name on the target Notion database
        let titleProperty = try await fetchDatabaseTitleProperty(databaseID: dbID, token: cleanToken, session: session)

        var syncedBooks = 0
        var syncedHighlights = 0

        for book in booksWithHighlights {
            guard let id = book.id, let list = grouped[id] else { continue }
            let valid = list
                .filter { !($0.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { lhs, rhs in
                    let lp = lhs.locator.locations.totalProgression ?? 0
                    let rp = rhs.locator.locations.totalProgression ?? 0
                    if lp != rp { return lp < rp }
                    return lhs.created < rhs.created
                }
            guard !valid.isEmpty else { continue }

            let pageTitle = String(book.title.prefix(200))
            if let existingPageID = try await findExistingPage(databaseID: dbID, titleProperty: titleProperty, title: pageTitle, token: cleanToken, session: session) {
                let existingQuotes = try await fetchExistingQuoteTexts(pageID: existingPageID, token: cleanToken, session: session)
                let newHighlights = valid.filter { hl in
                    let q = String((hl.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1900))
                    return !existingQuotes.contains(q)
                }
                if !newHighlights.isEmpty {
                    let blocks = buildNotionBlocks(for: book, highlights: newHighlights, includeAuthorHeader: false)
                    try await appendBlocks(pageID: existingPageID, blocks: blocks, token: cleanToken, session: session)
                }
                syncedBooks += 1
                syncedHighlights += newHighlights.count
            } else {
                let blocks = buildNotionBlocks(for: book, highlights: valid, includeAuthorHeader: true)
                try await createPage(databaseID: dbID, titleProperty: titleProperty, title: pageTitle, blocks: blocks, token: cleanToken, session: session)
                syncedBooks += 1
                syncedHighlights += valid.count
            }
        }

        guard syncedBooks > 0 else { throw KnowledgeSyncError.noHighlightsToSync }
        let now = Date()
        UserDefaults.standard.set(now, forKey: lastSyncKey)
        return KnowledgeSyncSummary(bookCount: syncedBooks, highlightCount: syncedHighlights, syncedAt: now)
    }

    private static func notionRequest(path: String, method: String, token: String, body: [String: Any]? = nil) throws -> URLRequest {
        var req = URLRequest(url: URL(string: "https://api.notion.com/v1/\(path)")!)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(apiVersion, forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private static func perform(_ req: URLRequest, session: URLSession) async throws -> [String: Any] {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw KnowledgeSyncError.notionAPIError(0, nil) }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200...299).contains(http.statusCode) else {
            throw KnowledgeSyncError.notionAPIError(http.statusCode, json["message"] as? String)
        }
        return json
    }

    private static func fetchDatabaseTitleProperty(databaseID: String, token: String, session: URLSession) async throws -> String {
        let req = try notionRequest(path: "databases/\(databaseID)", method: "GET", token: token)
        let json = try await perform(req, session: session)
        if let props = json["properties"] as? [String: Any] {
            for (name, val) in props {
                if let dict = val as? [String: Any], (dict["type"] as? String) == "title" {
                    return name
                }
            }
        }
        return "Name"
    }

    private static func findExistingPage(databaseID: String, titleProperty: String, title: String, token: String, session: URLSession) async throws -> String? {
        let body: [String: Any] = [
            "filter": ["property": titleProperty, "title": ["equals": title]],
            "page_size": 1,
        ]
        let req = try notionRequest(path: "databases/\(databaseID)/query", method: "POST", token: token, body: body)
        let json = try await perform(req, session: session)
        let results = json["results"] as? [[String: Any]]
        return results?.first?["id"] as? String
    }

    private static func fetchExistingQuoteTexts(pageID: String, token: String, session: URLSession) async throws -> Set<String> {
        var quotes: Set<String> = []
        var cursor: String? = nil
        for _ in 0..<10 {
            let query = cursor.map { "page_size=100&start_cursor=\($0)" } ?? "page_size=100"
            let req = try notionRequest(path: "blocks/\(pageID)/children?\(query)", method: "GET", token: token)
            let json = try await perform(req, session: session)
            let results = json["results"] as? [[String: Any]] ?? []
            for block in results {
                if (block["type"] as? String) == "quote",
                   let quoteDict = block["quote"] as? [String: Any],
                   let richText = quoteDict["rich_text"] as? [[String: Any]] {
                    let combined = richText.compactMap { $0["plain_text"] as? String }.joined()
                    if !combined.isEmpty { quotes.insert(combined) }
                }
            }
            if (json["has_more"] as? Bool) == true, let next = json["next_cursor"] as? String {
                cursor = next
            } else {
                break
            }
        }
        return quotes
    }

    private static func createPage(databaseID: String, titleProperty: String, title: String, blocks: [[String: Any]], token: String, session: URLSession) async throws {
        let firstBatch = Array(blocks.prefix(90))
        let body: [String: Any] = [
            "parent": ["database_id": databaseID],
            "properties": [
                titleProperty: ["title": [["text": ["content": String(title.prefix(200))]]]],
            ],
            "children": firstBatch,
        ]
        let req = try notionRequest(path: "pages", method: "POST", token: token, body: body)
        let created = try await perform(req, session: session)
        if blocks.count > 90, let pageID = created["id"] as? String {
            let remaining = Array(blocks.dropFirst(90))
            try await appendBlocks(pageID: pageID, blocks: remaining, token: token, session: session)
        }
    }

    private static func appendBlocks(pageID: String, blocks: [[String: Any]], token: String, session: URLSession) async throws {
        guard !blocks.isEmpty else { return }
        var start = 0
        while start < blocks.count {
            let end = min(start + 90, blocks.count)
            let chunk = Array(blocks[start..<end])
            let body: [String: Any] = ["children": chunk]
            let req = try notionRequest(path: "blocks/\(pageID)/children", method: "PATCH", token: token, body: body)
            _ = try await perform(req, session: session)
            start = end
        }
    }

    private static func buildNotionBlocks(for book: Book, highlights: [Highlight], includeAuthorHeader: Bool) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        if includeAuthorHeader, let authors = book.authors?.trimmingCharacters(in: .whitespacesAndNewlines), !authors.isEmpty {
            blocks.append([
                "object": "block",
                "type": "paragraph",
                "paragraph": ["rich_text": [["type": "text", "text": ["content": String(authors.prefix(1900))]]]],
            ])
        }
        for hl in highlights {
            let quote = (hl.locator.text.highlight ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !quote.isEmpty else { continue }
            blocks.append([
                "object": "block",
                "type": "quote",
                "quote": ["rich_text": [["type": "text", "text": ["content": String(quote.prefix(1900))]]]],
            ])
            if let note = hl.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                blocks.append([
                    "object": "block",
                    "type": "callout",
                    "callout": [
                        "icon": ["emoji": "📝"],
                        "rich_text": [["type": "text", "text": ["content": String(note.prefix(1900))]]],
                    ],
                ])
            }
        }
        return blocks
    }
}

enum CalibreServerHelper {
    /// Normalizes a user-entered Calibre Content Server address (e.g. `192.168.1.10:8080` -> `http://192.168.1.10:8080/opds`).
    static func normalizedOPDSURL(from raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let scheme = url.scheme, (scheme == "http" || scheme == "https"), url.host != nil else {
            return nil
        }
        if url.path.isEmpty {
            return "\(trimmed)/opds"
        }
        return trimmed
    }
}

struct KnowledgeSyncSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var vaultName: String? = ObsidianVaultSyncService.savedFolderName
    @State private var showFolderPicker = false
    @State private var obsidianBusy = false
    @State private var obsidianStatus: String?

    @State private var notionToken: String = NotionNotesSyncService.loadToken()
    @State private var notionDatabaseID: String = NotionNotesSyncService.databaseID
    @State private var revealNotionToken = false
    @State private var notionBusy = false
    @State private var notionStatus: String?

    @State private var calibreURL: String = ""
    @State private var calibreName: String = "Calibre"
    @State private var calibreSavedNotice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EditorialSettingsHeader(title: meL10n("knowledge_sync_title"))

                obsidianCard
                notionCard
                calibreCard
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
        .sheet(isPresented: $showFolderPicker) {
            FolderPickerRepresentable { url in
                do {
                    try ObsidianVaultSyncService.saveFolderBookmark(for: url)
                    vaultName = ObsidianVaultSyncService.savedFolderName
                    obsidianStatus = nil
                    syncObsidian()
                } catch {
                    obsidianStatus = error.localizedDescription
                }
            }
        }
    }

    private func knowledgeFlowStrip(tint: Color, steps: [(icon: String, label: String)]) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 5) {
                    Image(systemName: step.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(step.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 7)
                .padding(.vertical, 6.5)
                .background(
                    tint.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                if index < steps.count - 1 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AppColors.tertiaryText)
                }
            }
        }
    }

    private var obsidianCard: some View {
        EditorialSettingsGroup(caption: "Obsidian Vault") {
            VStack(alignment: .leading, spacing: 12) {
                knowledgeFlowStrip(
                    tint: .purple,
                    steps: [
                        ("folder.fill", meL10n("knowledge_flow_obsidian_1")),
                        ("doc.text.fill", meL10n("knowledge_flow_obsidian_2")),
                        ("sparkles", meL10n("knowledge_flow_obsidian_3")),
                    ]
                )
                HStack(spacing: 12) {
                    Image(systemName: vaultName == nil ? "folder.badge.plus" : "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(vaultName == nil ? AppColors.accentBlue : .green)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meL10n("knowledge_obsidian_folder_label"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(vaultName ?? meL10n("knowledge_obsidian_not_linked"))
                            .font(.caption)
                            .foregroundStyle(vaultName == nil ? AppColors.secondaryText : AppColors.accentBlue)
                    }
                    Spacer()
                    if vaultName != nil {
                        Button(meL10n("knowledge_obsidian_change_folder")) {
                            showFolderPicker = true
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                    }
                }

                Button {
                    if vaultName == nil {
                        showFolderPicker = true
                    } else {
                        syncObsidian()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if obsidianBusy {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: vaultName == nil ? "folder.badge.plus" : "arrow.triangle.2.circlepath")
                        }
                        Text(meL10n(vaultName == nil ? "knowledge_obsidian_pick_and_sync" : "knowledge_obsidian_sync_now"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AppColors.accentBlue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(obsidianBusy)

                if let obsidianStatus {
                    Text(obsidianStatus)
                        .font(.caption)
                        .foregroundStyle(AppColors.secondaryText)
                }
            }
            .padding(16)
        }
    }

    private var notionCard: some View {
        EditorialSettingsGroup(caption: "Notion API") {
            VStack(alignment: .leading, spacing: 12) {
                knowledgeFlowStrip(
                    tint: AppColors.accentBlue,
                    steps: [
                        ("key.fill", meL10n("knowledge_flow_notion_1")),
                        ("tablecells.fill", meL10n("knowledge_flow_notion_2")),
                        ("arrow.up.doc.fill", meL10n("knowledge_flow_notion_3")),
                    ]
                )
                HStack(spacing: 10) {
                    Text("Token")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(width: 72, alignment: .leading)
                    Group {
                        if revealNotionToken {
                            TextField("ntn_... / secret_...", text: $notionToken)
                        } else {
                            SecureField("ntn_... / secret_...", text: $notionToken)
                        }
                    }
                    .font(.subheadline.monospaced())
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    if notionToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(meL10n("knowledge_paste")) {
                            if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                                notionToken = pasted
                                NotionNotesSyncService.saveToken(pasted)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .buttonStyle(.plain)
                    } else {
                        Button { revealNotionToken.toggle() } label: {
                            Image(systemName: revealNotionToken ? "eye.slash" : "eye")
                                .font(.caption)
                                .foregroundStyle(AppColors.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().opacity(colorScheme == .dark ? 0.32 : 0.55)

                HStack(spacing: 10) {
                    Text("Database")
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(width: 72, alignment: .leading)
                    TextField(meL10n("knowledge_notion_db_placeholder"), text: $notionDatabaseID)
                        .font(.subheadline)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: notionDatabaseID) { _, val in NotionNotesSyncService.databaseID = val }

                    if notionDatabaseID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(meL10n("knowledge_paste")) {
                            if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                                notionDatabaseID = pasted
                                NotionNotesSyncService.databaseID = pasted
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    Link(destination: URL(string: "https://www.notion.so/profile/integrations")!) {
                        Label(meL10n("knowledge_notion_get_token"), systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.accentBlue)
                    }
                    Spacer()
                }

                Button {
                    syncNotion()
                } label: {
                    HStack(spacing: 8) {
                        if notionBusy {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.up.doc")
                        }
                        Text(meL10n("knowledge_notion_sync_now"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AppColors.accentBlue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(notionBusy)

                if let notionStatus {
                    Text(notionStatus)
                        .font(.caption)
                        .foregroundStyle(AppColors.secondaryText)
                }
            }
            .padding(16)
        }
    }

    private var calibreCard: some View {
        EditorialSettingsGroup(caption: "Calibre") {
            VStack(alignment: .leading, spacing: 12) {
                knowledgeFlowStrip(
                    tint: AppColors.accentTeal,
                    steps: [
                        ("desktopcomputer", meL10n("knowledge_flow_calibre_1")),
                        ("wifi", meL10n("knowledge_flow_calibre_2")),
                        ("books.vertical.fill", meL10n("knowledge_flow_calibre_3")),
                    ]
                )
                HStack(spacing: 10) {
                    Text(meL10n("knowledge_calibre_name"))
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    TextField("Calibre", text: $calibreName)
                        .font(.subheadline)
                        .multilineTextAlignment(.trailing)
                }

                Divider().opacity(colorScheme == .dark ? 0.32 : 0.55)

                HStack(spacing: 10) {
                    Text(meL10n("knowledge_calibre_address"))
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    TextField("192.168.1.10:8080", text: $calibreURL)
                        .font(.subheadline)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    if calibreURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(meL10n("knowledge_paste")) {
                            if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                                calibreURL = pasted
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    saveCalibreFeed()
                } label: {
                    Label(meL10n("knowledge_calibre_add_button"), systemImage: "books.vertical")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                if let calibreSavedNotice {
                    Text(calibreSavedNotice)
                        .font(.caption)
                        .foregroundStyle(AppColors.secondaryText)
                }
            }
            .padding(16)
        }
    }

    private func syncObsidian() {
        obsidianBusy = true
        obsidianStatus = nil
        Task {
            do {
                guard let app = AppModule.shared else {
                    await MainActor.run { obsidianBusy = false }
                    return
                }
                let books = try await app.books.allOnce()
                let highlights = try await app.highlightRepository.allOnce()
                let result = try await Task.detached(priority: .userInitiated) {
                    try ObsidianVaultSyncService.syncAllHighlights(books: books, highlights: highlights)
                }.value
                await MainActor.run {
                    obsidianStatus = meL10n("knowledge_sync_done_format", result.bookCount, result.highlightCount)
                    obsidianBusy = false
                }
            } catch {
                await MainActor.run {
                    obsidianStatus = error.localizedDescription
                    obsidianBusy = false
                }
            }
        }
    }

    private func syncNotion() {
        notionBusy = true
        notionStatus = nil
        NotionNotesSyncService.saveToken(notionToken)
        NotionNotesSyncService.databaseID = notionDatabaseID
        Task {
            do {
                guard let app = AppModule.shared else {
                    await MainActor.run { notionBusy = false }
                    return
                }
                let books = try await app.books.allOnce()
                let highlights = try await app.highlightRepository.allOnce()
                let result = try await NotionNotesSyncService.syncAllHighlights(
                    books: books,
                    highlights: highlights,
                    token: notionToken,
                    rawDatabaseID: notionDatabaseID
                )
                await MainActor.run {
                    notionStatus = meL10n("knowledge_sync_done_format", result.bookCount, result.highlightCount)
                    notionBusy = false
                }
            } catch {
                await MainActor.run {
                    notionStatus = error.localizedDescription
                    notionBusy = false
                }
            }
        }
    }

    private func saveCalibreFeed() {
        guard let normalized = CalibreServerHelper.normalizedOPDSURL(from: calibreURL) else {
            calibreSavedNotice = KnowledgeSyncError.invalidCalibreURL.localizedDescription
            return
        }
        let title = calibreName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = title.isEmpty ? "Calibre" : title
        Task {
            do {
                guard let opdsFeeds = AppModule.shared?.opdsFeeds else { return }
                let existing = try await opdsFeeds.allOnce()
                if var matched = existing.first(where: { $0.url.caseInsensitiveCompare(normalized) == .orderedSame }) {
                    matched.title = resolvedTitle
                    try await opdsFeeds.update(matched)
                } else {
                    _ = try await opdsFeeds.add(OPDSFeed(title: resolvedTitle, url: normalized))
                }
                await MainActor.run {
                    calibreSavedNotice = meL10n("knowledge_calibre_saved", normalized)
                }
            } catch {
                await MainActor.run {
                    calibreSavedNotice = error.localizedDescription
                }
            }
        }
    }
}

private struct FolderPickerRepresentable: UIViewControllerRepresentable {
    let onPicked: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPicked: onPicked) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: (URL) -> Void
        init(onPicked: @escaping (URL) -> Void) { self.onPicked = onPicked }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPicked(url) }
        }
    }
}
