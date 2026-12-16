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
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var accountStore = WebDAVAccountStore.shared

    let library: LibraryService
    let onOpenBook: (Book) -> Void

    @State private var editingAccount: WebDAVAccount?
    @State private var addPresetToCreate: WebDAVPreset?

    var body: some View {
        NavigationStack {
            Group {
                if accountStore.accounts.isEmpty {
                    emptyStateView
                } else {
                    accountListView
                }
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(NSLocalizedString("webdav_nav_title", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("close_button", comment: "")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        addPresetToCreate = .custom
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(NSLocalizedString("webdav_add_server", comment: ""))
                }
            }
            .sheet(item: $addPresetToCreate) { preset in
                WebDAVAccountEditorView(
                    accountStore: accountStore,
                    existingAccount: nil,
                    initialPreset: preset
                )
            }
            .sheet(item: $editingAccount) { account in
                WebDAVAccountEditorView(
                    accountStore: accountStore,
                    existingAccount: account,
                    initialPreset: WebDAVPreset(rawValue: account.presetID ?? "") ?? .custom
                )
            }
            .onAppear {
                PostHogAnalytics.shared.screen("webdav_browser")
            }
        }
    }

    private var emptyStateView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .frame(width: 56, height: 56)
                        .background(AppColors.accentBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Text(NSLocalizedString("webdav_empty_title", comment: ""))
                        .font(.title3.bold())
                        .foregroundStyle(AppColors.primaryText)

                    Text(NSLocalizedString("webdav_empty_subtitle", comment: ""))
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 10) {
                    ForEach(WebDAVPreset.allCases) { preset in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            addPresetToCreate = preset
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: preset.systemImage)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(AppColors.accentBlue)
                                    .frame(width: 36, height: 36)
                                    .background(AppColors.accentBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(AppColors.primaryText)
                                    Text(preset.defaultURLString)
                                        .font(.caption)
                                        .foregroundStyle(AppColors.secondaryText)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(14)
                            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    private var accountListView: some View {
        List {
            Section {
                ForEach(accountStore.accounts) { account in
                    NavigationLink {
                        if let rootURL = account.baseURL {
                            WebDAVDirectoryView(
                                account: account,
                                password: accountStore.password(for: account),
                                directoryURL: rootURL,
                                title: account.name,
                                library: library,
                                onOpenBook: { book in
                                    dismiss()
                                    onOpenBook(book)
                                }
                            )
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "externaldrive.connected.to.line.below")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AppColors.accentBlue)
                                .frame(width: 36, height: 36)
                                .background(AppColors.accentBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name)
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(AppColors.primaryText)
                                Text(account.username.isEmpty ? account.hostLabel : "\(account.username) · \(account.hostLabel)")
                                    .font(.caption)
                                    .foregroundStyle(AppColors.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            accountStore.delete(account)
                        } label: {
                            Label(NSLocalizedString("library_delete_button", comment: ""), systemImage: "trash")
                        }
                        Button {
                            editingAccount = account
                        } label: {
                            Label(NSLocalizedString("webdav_edit_button", comment: ""), systemImage: "pencil")
                        }
                        .tint(AppColors.actionFill)
                    }
                }
            } header: {
                Text(NSLocalizedString("webdav_saved_servers_section", comment: ""))
            } footer: {
                Text(NSLocalizedString("webdav_keychain_footer", comment: ""))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Add / Edit Account Sheet

struct WebDAVAccountEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let accountStore: WebDAVAccountStore
    let existingAccount: WebDAVAccount?
    let initialPreset: WebDAVPreset

    @State private var name: String = ""
    @State private var serverURL: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var selectedPreset: WebDAVPreset = .custom
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false

    init(
        accountStore: WebDAVAccountStore,
        existingAccount: WebDAVAccount?,
        initialPreset: WebDAVPreset
    ) {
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
        }
    }

    private var normalizedURL: URL? {
        WebDAVClient.normalizeServerURL(serverURL)
    }

    private var canSave: Bool {
        normalizedURL != nil && !isTesting
    }

    var body: some View {
        NavigationStack {
            Form {
                if existingAccount == nil {
                    Section(NSLocalizedString("webdav_quick_preset_section", comment: "")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(WebDAVPreset.allCases) { preset in
                                    Button {
                                        selectedPreset = preset
                                        serverURL = preset.defaultURLString
                                        if preset != .custom {
                                            name = preset.displayName
                                        }
                                        testStatusMessage = nil
                                    } label: {
                                        Text(preset.displayName)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(
                                                selectedPreset == preset
                                                    ? AppColors.accentBlue.opacity(0.18)
                                                    : AppColors.cardBackground,
                                                in: Capsule()
                                            )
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
                    TextField(NSLocalizedString("webdav_field_name", comment: ""), text: $name)
                    TextField(NSLocalizedString("webdav_field_url", comment: ""), text: $serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField(NSLocalizedString("webdav_field_username", comment: ""), text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(NSLocalizedString("webdav_field_password", comment: ""), text: $password)
                } header: {
                    Text(NSLocalizedString("webdav_server_details_section", comment: ""))
                } footer: {
                    Text(selectedPreset.setupHint)
                }

                Section {
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            if isTesting {
                                ProgressView()
                                    .padding(.trailing, 4)
                            } else {
                                Image(systemName: "bolt.horizontal.circle")
                            }
                            Text(NSLocalizedString("webdav_test_connection", comment: ""))
                        }
                    }
                    .disabled(!canSave)

                    if let testStatusMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(testSucceeded ? AppColors.accentTeal : .orange)
                            Text(testStatusMessage)
                                .font(.footnote)
                                .foregroundStyle(testSucceeded ? AppColors.accentTeal : .orange)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(
                existingAccount == nil
                    ? NSLocalizedString("webdav_add_server", comment: "")
                    : NSLocalizedString("webdav_edit_server", comment: "")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("cancel_button", comment: "")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("webdav_save_button", comment: "")) {
                        saveAccount()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private func runConnectionTest() {
        guard let url = normalizedURL else { return }
        isTesting = true
        testStatusMessage = nil
        testSucceeded = false

        Task {
            do {
                try await WebDAVClient.testConnection(
                    serverURL: url,
                    username: username,
                    password: password
                )
                await MainActor.run {
                    isTesting = false
                    testSucceeded = true
                    testStatusMessage = NSLocalizedString("webdav_test_success", comment: "")
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } catch {
                await MainActor.run {
                    isTesting = false
                    testSucceeded = false
                    testStatusMessage = error.localizedDescription
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
        }
    }

    private func saveAccount() {
        guard let url = normalizedURL else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? (url.host ?? "WebDAV") : trimmedName
        let account = WebDAVAccount(
            id: existingAccount?.id ?? UUID(),
            name: resolvedName,
            baseURLString: url.absoluteString,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            presetID: selectedPreset.rawValue
        )
        accountStore.save(account, password: password)
        if existingAccount == nil {
            PostHogAnalytics.shared.capture("webdav_account_added", properties: [
                "preset": selectedPreset.rawValue,
            ])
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
        items.filter { item in
            let matchesType = !booksOnly || item.isDirectory || item.isSupportedBook
            guard matchesType else { return false }
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            return item.name.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Group {
            if isLoading && items.isEmpty {
                ProgressView(NSLocalizedString("webdav_loading_directory", comment: ""))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, items.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .multilineTextAlignment(.center)
                    Button(NSLocalizedString("webdav_retry_button", comment: "")) {
                        Task { await loadDirectory() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "folder")
                        .font(.system(size: 34))
                        .foregroundStyle(AppColors.secondaryText)
                    Text(NSLocalizedString("webdav_empty_folder", comment: ""))
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if let downloadError {
                        Section {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(downloadError)
                                    .font(.footnote)
                                    .foregroundStyle(AppColors.primaryText)
                            }
                        }
                    }

                    ForEach(visibleItems) { item in
                        if item.isDirectory {
                            NavigationLink {
                                WebDAVDirectoryView(
                                    account: account,
                                    password: password,
                                    directoryURL: item.url,
                                    title: item.name,
                                    library: library,
                                    onOpenBook: onOpenBook
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(AppColors.accentBlue)
                                        .frame(width: 28)
                                    Text(item.name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(AppColors.primaryText)
                                        .lineLimit(2)
                                }
                                .padding(.vertical, 4)
                            }
                        } else {
                            fileRow(for: item)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable {
                    await loadDirectory()
                }
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, prompt: NSLocalizedString("webdav_search_placeholder", comment: ""))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    booksOnly.toggle()
                } label: {
                    Image(systemName: booksOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(NSLocalizedString("webdav_filter_books_only", comment: ""))
            }
        }
        .sheet(isPresented: $showBookLimitPaywall) {
            PaywallView(context: .bookLimit, analyticsSource: "webdav_book_limit")
        }
        .task {
            if items.isEmpty {
                await loadDirectory()
            }
        }
    }

    private func fileRow(for item: WebDAVItem) -> some View {
        let isDownloading = downloadingIDs.contains(item.id)
        let importedBook = importedBooksByID[item.id]

        return HStack(spacing: 12) {
            Text(item.fileExtension.isEmpty ? "FILE" : item.fileExtension.uppercased())
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(item.isSupportedBook ? AppColors.accentTeal : AppColors.secondaryText)
                .frame(width: 42, height: 28)
                .background(
                    (item.isSupportedBook ? AppColors.accentTeal : Color.gray).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(2)
                if let size = item.formattedSize {
                    Text(size)
                        .font(.caption)
                        .foregroundStyle(AppColors.secondaryText)
                }
            }

            Spacer(minLength: 8)

            if isDownloading {
                ProgressView()
            } else if let importedBook {
                Button {
                    onOpenBook(importedBook)
                } label: {
                    Text(NSLocalizedString("webdav_open_book", comment: ""))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.primaryButtonForeground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AppColors.primaryButtonFill, in: Capsule())
                }
                .buttonStyle(.plain)
            } else if item.isSupportedBook {
                Button {
                    downloadAndImport(item)
                } label: {
                    Label(NSLocalizedString("webdav_import_button", comment: ""), systemImage: "arrow.down.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppColors.accentBlue.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private func loadDirectory() async {
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        do {
            let loaded = try await WebDAVClient.listDirectory(
                at: directoryURL,
                username: account.username,
                password: password
            )
            await MainActor.run {
                items = loaded
                isLoading = false
            }
        } catch {
            await MainActor.run {
                errorMessage = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func downloadAndImport(_ item: WebDAVItem) {
        guard !downloadingIDs.contains(item.id) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        downloadingIDs.insert(item.id)
        downloadError = nil

        Task {
            do {
                let localURL = try await WebDAVClient.downloadFile(
                    item,
                    username: account.username,
                    password: password
                )
                defer { try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent()) }

                guard let absolute = localURL.anyURL.absoluteURL else {
                    throw WebDAVError.downloadFailed("Invalid temporary file URL")
                }
                let book = try await library.importPublication(from: absolute)
                await MainActor.run {
                    downloadingIDs.remove(item.id)
                    importedBooksByID[item.id] = book
                    PostHogAnalytics.shared.capture("webdav_book_imported", properties: [
                        "format": item.fileExtension,
                        "preset": account.presetID ?? "custom",
                    ])
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } catch LibraryError.bookLimitReached {
                await MainActor.run {
                    downloadingIDs.remove(item.id)
                    showBookLimitPaywall = true
                }
            } catch {
                await MainActor.run {
                    downloadingIDs.remove(item.id)
                    downloadError = error.localizedDescription
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
        }
    }
}
