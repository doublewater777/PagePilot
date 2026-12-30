//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumShared
import SwiftUI
import UIKit

/// Root sheet for managing and browsing WebDAV / NAS / Calibre cloud book libraries.
struct WebDAVLibraryView: View {
    private enum EditorTarget: Identifiable {
        case create(WebDAVPreset), edit(WebDAVAccount)
        var id: String {
            switch self {
            case .create(let preset): return "create-\(preset.rawValue)"
            case .edit(let account): return "edit-\(account.id.uuidString)"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var accountStore = WebDAVAccountStore.shared

    let library: LibraryService
    let onOpenBook: (Book) -> Void

    @State private var editorTarget: EditorTarget?

    var body: some View {
        NavigationStack {
            Group {
                if accountStore.accounts.isEmpty { emptyStateView } else { accountListView }
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(homeL10n("webdav_nav_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(homeL10n("close_button")) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editorTarget = .create(.custom) } label: { Image(systemName: "plus") }
                        .accessibilityLabel(homeL10n("webdav_add_server"))
                }
            }
            .sheet(item: $editorTarget) { target in
                switch target {
                case .create(let preset):
                    WebDAVAccountEditorView(accountStore: accountStore, existingAccount: nil, initialPreset: preset)
                case .edit(let account):
                    WebDAVAccountEditorView(
                        accountStore: accountStore, existingAccount: account,
                        initialPreset: WebDAVPreset(rawValue: account.presetID ?? "") ?? .custom
                    )
                }
            }
            .onAppear { PostHogAnalytics.shared.screen("webdav_browser") }
        }
    }

    private var emptyStateView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HomeIconBadge(systemName: "externaldrive.connected.to.line.below", size: 56, fontSize: 32, cornerRadius: 16)
                    Text(homeL10n("webdav_empty_title")).font(.title3.bold()).foregroundStyle(AppColors.primaryText)
                    Text(homeL10n("webdav_empty_subtitle")).font(.subheadline).foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 10) {
                    ForEach(WebDAVPreset.allCases) { preset in
                        Button {
                            homeImpact()
                            editorTarget = .create(preset)
                        } label: {
                            HStack(spacing: 12) {
                                HomeIconBadge(systemName: preset.systemImage, fillOpacity: 0.10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.displayName).font(.system(size: 15, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                                    Text(preset.defaultURLString).font(.caption).foregroundStyle(AppColors.secondaryText).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(14).homeBorderedCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
    }

    private var accountListView: some View {
        List {
            Section {
                ForEach(accountStore.accounts) { account in
                    NavigationLink {
                        if let rootURL = account.baseURL {
                            WebDAVDirectoryView(
                                account: account, password: accountStore.password(for: account),
                                directoryURL: rootURL, title: account.name, library: library,
                                onOpenBook: {
                                    dismiss()
                                    onOpenBook($0)
                                }
                            )
                        }
                    } label: {
                        HStack(spacing: 12) {
                            HomeIconBadge(systemName: "externaldrive.connected.to.line.below", fillOpacity: 0.10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                                Text(account.username.isEmpty ? account.hostLabel : "\(account.username) · \(account.hostLabel)")
                                    .font(.caption).foregroundStyle(AppColors.secondaryText).lineLimit(1)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { accountStore.delete(account) } label: {
                            Label(homeL10n("library_delete_button"), systemImage: "trash")
                        }
                        Button { editorTarget = .edit(account) } label: {
                            Label(homeL10n("webdav_edit_button"), systemImage: "pencil")
                        }
                        .tint(AppColors.actionFill)
                    }
                }
            } header: { Text(homeL10n("webdav_saved_servers_section")) }
            footer: { Text(homeL10n("webdav_keychain_footer")) }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
    }
}

// MARK: - Add / Edit Account Sheet

struct WebDAVAccountEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let accountStore: WebDAVAccountStore
    let existingAccount: WebDAVAccount?
    let initialPreset: WebDAVPreset

    @State private var name: String
    @State private var serverURL: String
    @State private var username: String
    @State private var password: String
    @State private var selectedPreset: WebDAVPreset
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false

    init(accountStore: WebDAVAccountStore, existingAccount: WebDAVAccount?, initialPreset: WebDAVPreset) {
        self.accountStore = accountStore
        self.existingAccount = existingAccount
        self.initialPreset = initialPreset
        if let existingAccount {
            _name = State(initialValue: existingAccount.name)
            _serverURL = State(initialValue: existingAccount.baseURLString)
            _username = State(initialValue: existingAccount.username)
            _password = State(initialValue: accountStore.password(for: existingAccount))
            _selectedPreset = State(initialValue: WebDAVPreset(rawValue: existingAccount.presetID ?? "") ?? .custom)
        } else {
            _selectedPreset = State(initialValue: initialPreset)
            _name = State(initialValue: initialPreset == .custom ? "" : initialPreset.displayName)
            _serverURL = State(initialValue: initialPreset.defaultURLString)
            _username = State(initialValue: "")
            _password = State(initialValue: "")
        }
    }

    private var normalizedURL: URL? { WebDAVClient.normalizeServerURL(serverURL) }
    private var canSave: Bool { normalizedURL != nil && !isTesting }

    var body: some View {
        NavigationStack {
            Form {
                if existingAccount == nil {
                    Section(homeL10n("webdav_quick_preset_section")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(WebDAVPreset.allCases) { preset in
                                    Button {
                                        selectedPreset = preset
                                        serverURL = preset.defaultURLString
                                        if preset != .custom { name = preset.displayName }
                                        testStatusMessage = nil
                                    } label: {
                                        Text(preset.displayName).font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12).padding(.vertical, 7)
                                            .background(selectedPreset == preset ? AppColors.accentBlue.opacity(0.18) : AppColors.cardBackground, in: Capsule())
                                            .foregroundStyle(selectedPreset == preset ? AppColors.accentBlue : AppColors.primaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section {
                    TextField(homeL10n("webdav_field_name"), text: $name)
                    TextField(homeL10n("webdav_field_url"), text: $serverURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    TextField(homeL10n("webdav_field_username"), text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(homeL10n("webdav_field_password"), text: $password)
                } header: { Text(homeL10n("webdav_server_details_section")) }
                footer: { Text(selectedPreset.setupHint) }

                Section {
                    Button(action: runConnectionTest) {
                        HStack {
                            if isTesting { ProgressView().padding(.trailing, 4) } else { Image(systemName: "bolt.horizontal.circle") }
                            Text(homeL10n("webdav_test_connection"))
                        }
                    }
                    .disabled(!canSave)

                    if let testStatusMessage {
                        let tint = testSucceeded ? AppColors.accentTeal : Color.orange
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(tint)
                            Text(testStatusMessage).font(.footnote).foregroundStyle(tint)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(homeL10n(existingAccount == nil ? "webdav_add_server" : "webdav_edit_server"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(homeL10n("cancel_button")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(homeL10n("webdav_save_button"), action: saveAccount).disabled(!canSave) }
            }
        }
    }

    private func runConnectionTest() {
        guard let url = normalizedURL else { return }
        isTesting = true
        testStatusMessage = nil
        testSucceeded = false
        Task { @MainActor in
            defer { isTesting = false }
            do {
                try await WebDAVClient.testConnection(serverURL: url, username: username, password: password)
                testSucceeded = true
                testStatusMessage = homeL10n("webdav_test_success")
                homeNotify(.success)
            } catch {
                testSucceeded = false
                testStatusMessage = error.localizedDescription
                homeNotify(.warning)
            }
        }
    }

    private func saveAccount() {
        guard let url = normalizedURL else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = WebDAVAccount(
            id: existingAccount?.id ?? UUID(),
            name: trimmed.isEmpty ? (url.host ?? "WebDAV") : trimmed,
            baseURLString: url.absoluteString,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            presetID: selectedPreset.rawValue
        )
        accountStore.save(account, password: password)
        if existingAccount == nil {
            PostHogAnalytics.shared.capture("webdav_account_added", properties: ["preset": selectedPreset.rawValue])
        }
        dismiss()
    }
}

// MARK: - Directory Browser & On-Demand Book Download

struct WebDAVDirectoryView: View {
    let account: WebDAVAccount
    let password: String
    let directoryURL: URL
    let title: String
    let library: LibraryService
    let onOpenBook: (Book) -> Void

    @State private var items: [WebDAVItem] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var searchQuery = ""
    @State private var booksOnly = true
    @State private var downloadingIDs: Set<String> = []
    @State private var importedBooksByID: [String: Book] = [:]
    @State private var downloadError: String?
    @State private var showBookLimitPaywall = false

    private var visibleItems: [WebDAVItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { (!booksOnly || $0.isDirectory || $0.isSupportedBook) && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }
    }

    var body: some View {
        Group {
            if isLoading && items.isEmpty {
                ProgressView(homeL10n("webdav_loading_directory")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, items.isEmpty {
                statusPlaceholder(icon: "exclamationmark.triangle", iconSize: 36, color: .orange, message: errorMessage, showsRetry: true)
            } else if visibleItems.isEmpty {
                statusPlaceholder(icon: "folder", iconSize: 34, color: AppColors.secondaryText, message: homeL10n("webdav_empty_folder"), showsRetry: false)
            } else {
                directoryList
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, prompt: homeL10n("webdav_search_placeholder"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { booksOnly.toggle() } label: {
                    Image(systemName: booksOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(homeL10n("webdav_filter_books_only"))
            }
        }
        .sheet(isPresented: $showBookLimitPaywall) {
            PaywallView(
                context: ProPurchaseManager.shared.hasProAccess ? .bookLimit : .webDAV,
                analyticsSource: ProPurchaseManager.shared.hasProAccess ? "webdav_book_limit" : "webdav_pro_gate"
            )
        }
        .task { if items.isEmpty { await loadDirectory() } }
    }

    private func statusPlaceholder(icon: String, iconSize: CGFloat, color: Color, message: String, showsRetry: Bool) -> some View {
        VStack(spacing: showsRetry ? 14 : 12) {
            Image(systemName: icon).font(.system(size: iconSize)).foregroundStyle(color)
            Text(message).font(.subheadline).foregroundStyle(AppColors.secondaryText).multilineTextAlignment(.center)
            if showsRetry {
                Button(homeL10n("webdav_retry_button")) { Task { await loadDirectory() } }.buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var directoryList: some View {
        List {
            if let downloadError {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(downloadError).font(.footnote).foregroundStyle(AppColors.primaryText)
                    }
                }
            }
            ForEach(visibleItems) { item in
                if item.isDirectory {
                    NavigationLink {
                        WebDAVDirectoryView(account: account, password: password, directoryURL: item.url, title: item.name, library: library, onOpenBook: onOpenBook)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.fill").font(.system(size: 18)).foregroundStyle(AppColors.accentBlue).frame(width: 28)
                            Text(item.name).font(.system(size: 15, weight: .medium)).foregroundStyle(AppColors.primaryText).lineLimit(2)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    fileRow(for: item)
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .refreshable { await loadDirectory() }
    }

    private func fileRow(for item: WebDAVItem) -> some View {
        HStack(spacing: 12) {
            Text(item.fileExtension.isEmpty ? "FILE" : item.fileExtension.uppercased())
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(item.isSupportedBook ? AppColors.accentTeal : AppColors.secondaryText)
                .frame(width: 42, height: 28)
                .background((item.isSupportedBook ? AppColors.accentTeal : Color.gray).opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 14.5, weight: .medium)).foregroundStyle(AppColors.primaryText).lineLimit(2)
                if let size = item.formattedSize { Text(size).font(.caption).foregroundStyle(AppColors.secondaryText) }
            }

            Spacer(minLength: 8)

            if downloadingIDs.contains(item.id) {
                ProgressView()
            } else if let importedBook = importedBooksByID[item.id] {
                actionPill(foreground: AppColors.primaryButtonForeground, background: AppColors.primaryButtonFill, hPadding: 12) {
                    onOpenBook(importedBook)
                } label: { Text(homeL10n("webdav_open_book")) }
            } else if item.isSupportedBook {
                actionPill(foreground: AppColors.accentBlue, background: AppColors.accentBlue.opacity(0.12), hPadding: 10) {
                    downloadAndImport(item)
                } label: { Label(homeL10n("webdav_import_button"), systemImage: "arrow.down.circle") }
            }
        }
        .padding(.vertical, 4)
    }

    private func actionPill<Label: View>(
        foreground: Color, background: Color, hPadding: CGFloat, action: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label().font(.caption.weight(.semibold)).foregroundStyle(foreground)
                .padding(.horizontal, hPadding).padding(.vertical, 6)
                .background(background, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func loadDirectory() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do { items = try await WebDAVClient.listDirectory(at: directoryURL, username: account.username, password: password) }
        catch { errorMessage = error.localizedDescription }
    }

    private func downloadAndImport(_ item: WebDAVItem) {
        guard !downloadingIDs.contains(item.id) else { return }
        homeImpact()
        downloadingIDs.insert(item.id)
        downloadError = nil

        Task { @MainActor in
            defer { downloadingIDs.remove(item.id) }
            guard ProPurchaseManager.shared.hasProAccess else {
                showBookLimitPaywall = true
                return
            }
            do {
                try await library.ensureCanImport(additionalBookCount: 1)
                let localURL = try await WebDAVClient.downloadFile(item, username: account.username, password: password)
                defer { try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent()) }
                guard let absolute = localURL.anyURL.absoluteURL else { throw WebDAVError.downloadFailed("Invalid temporary file URL") }
                importedBooksByID[item.id] = try await library.importPublication(from: absolute)
                PostHogAnalytics.shared.capture("webdav_book_imported", properties: [
                    "format": item.fileExtension, "preset": account.presetID ?? "custom",
                ])
                homeNotify(.success)
            } catch LibraryError.bookLimitReached {
                showBookLimitPaywall = true
            } catch {
                downloadError = error.localizedDescription
                homeNotify(.warning)
            }
        }
    }
}
