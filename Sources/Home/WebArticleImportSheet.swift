//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumShared
import SwiftUI
import UIKit

/// Sheet allowing users to turn a web article URL or pasted long-form text into an offline EPUB.
struct WebArticleImportSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case url, pastedText

        var id: String { rawValue }
        var title: String { homeL10n(self == .url ? "web_import_mode_url" : "web_import_mode_text") }
    }

    @Environment(\.dismiss) private var dismiss

    let library: LibraryService
    let initialURLString: String?
    let autoStartIfValidURL: Bool
    let onImported: (Book) -> Void

    @State private var mode: Mode = .url
    @State private var urlInput: String
    @State private var pastedTitle = ""
    @State private var pastedBody = ""
    @State private var isImporting = false
    @State private var progressStage: WebArticleImportProgress?
    @State private var errorMessage: String?
    @State private var showPasteFallbackAction = false
    @State private var showBookLimitPaywall = false
    @State private var didAutoStart = false

    init(
        library: LibraryService,
        initialURLString: String? = nil,
        autoStartIfValidURL: Bool = false,
        onImported: @escaping (Book) -> Void
    ) {
        self.library = library
        self.initialURLString = initialURLString
        self.autoStartIfValidURL = autoStartIfValidURL
        self.onImported = onImported
        _urlInput = State(initialValue: initialURLString ?? "")
    }

    private var detectedURL: URL? { WebArticleToEPUBConverter.normalizeWebURL(urlInput) }

    private var canSubmit: Bool {
        guard !isImporting else { return false }
        return mode == .url ? detectedURL != nil : !pastedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerIntro

                    Picker("", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isImporting)
                    .onChange(of: mode) { _, _ in
                        errorMessage = nil
                        showPasteFallbackAction = false
                    }

                    if mode == .url { urlInputSection } else { pastedTextSection }
                    if let errorMessage { errorBanner(errorMessage) }
                    if isImporting { progressCard }
                    submitButton
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(homeL10n("web_import_nav_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(homeL10n("cancel_button")) { dismiss() }.disabled(isImporting)
                }
            }
            .sheet(isPresented: $showBookLimitPaywall) {
                PaywallView(context: .bookLimit, analyticsSource: "web_article_book_limit")
            }
            .onAppear {
                PostHogAnalytics.shared.screen("web_article_import")
                if autoStartIfValidURL, !didAutoStart, detectedURL != nil {
                    didAutoStart = true
                    startImport()
                }
            }
        }
    }

    // MARK: - Subviews

    private var headerIntro: some View {
        HStack(alignment: .top, spacing: 12) {
            HomeIconBadge(systemName: "globe.badge.chevron.backward", size: 40, fontSize: 20, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 4) {
                Text(homeL10n("web_import_headline")).font(.system(size: 16, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                Text(homeL10n("web_import_subtitle")).font(.system(size: 13.5)).foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func fieldHeader(_ titleKey: String, onPaste: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(homeL10n(titleKey)).font(.subheadline.weight(.semibold)).foregroundStyle(AppColors.primaryText)
            Spacer()
            Button(action: onPaste) {
                Label(homeL10n("web_import_paste_button"), systemImage: "doc.on.clipboard").font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isImporting)
        }
    }

    private var urlInputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldHeader("web_import_url_label") { pasteFromClipboard(trim: true) { urlInput = $0 } }

            TextField(homeL10n("web_import_url_placeholder"), text: $urlInput, axis: .vertical)
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(14)
                .homeBorderedCard(cornerRadius: 14, borderOpacity: 0.10)
                .disabled(isImporting)

            if let host = detectedURL?.host {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(AppColors.accentTeal)
                    Text(homeL10n("web_import_detected_host_format", host))
                        .font(.caption).foregroundStyle(AppColors.secondaryText).lineLimit(1)
                }
            } else {
                Text(homeL10n("web_import_url_hint")).font(.caption).foregroundStyle(AppColors.secondaryText)
            }
        }
    }

    private var pastedTextSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(homeL10n("web_import_title_optional_label")).font(.subheadline.weight(.semibold)).foregroundStyle(AppColors.primaryText)

            TextField(homeL10n("web_import_title_placeholder"), text: $pastedTitle)
                .padding(12)
                .homeBorderedCard(cornerRadius: 12, borderOpacity: 0.10)
                .disabled(isImporting)

            fieldHeader("web_import_text_body_label") { pasteFromClipboard(trim: false) { pastedBody = $0 } }

            ZStack(alignment: .topLeading) {
                if pastedBody.isEmpty {
                    Text(homeL10n("web_import_text_placeholder"))
                        .font(.body).foregroundStyle(.tertiary)
                        .padding(14).allowsHitTesting(false)
                }
                TextEditor(text: $pastedBody)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180, maxHeight: 280)
                    .padding(10)
                    .disabled(isImporting)
            }
            .homeBorderedCard(cornerRadius: 14, borderOpacity: 0.10)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).font(.subheadline).foregroundStyle(AppColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showPasteFallbackAction && mode == .url {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { mode = .pastedText }
                } label: {
                    Label(homeL10n("web_import_switch_to_paste"), systemImage: "doc.text").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var progressCard: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(progressLabel).font(.subheadline.weight(.medium)).foregroundStyle(AppColors.primaryText)
            Spacer()
        }
        .padding(14)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var progressLabel: String {
        switch progressStage {
        case .fetchingPage: return homeL10n("web_import_progress_fetching")
        case .extractingContent: return homeL10n("web_import_progress_extracting")
        case .downloadingImages: return homeL10n("web_import_progress_images")
        case .packagingEPUB, .none: return homeL10n("web_import_progress_packaging")
        }
    }

    private var submitButton: some View {
        Button(action: startImport) {
            HStack(spacing: 8) {
                Image(systemName: "book.closed.fill")
                Text(homeL10n("web_import_submit_button"))
            }
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundStyle(canSubmit ? AppColors.primaryButtonForeground : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                canSubmit ? AnyShapeStyle(AppColors.primaryButtonFill) : AnyShapeStyle(Color.gray.opacity(0.35)),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    // MARK: - Actions

    private func pasteFromClipboard(trim: Bool, assign: (String) -> Void) {
        homeImpact()
        guard let raw = UIPasteboard.general.string else { return }
        let value = trim ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        guard !value.isEmpty else { return }
        assign(value)
        errorMessage = nil
    }

    private func startImport() {
        guard canSubmit else { return }
        homeImpact()
        isImporting = true
        errorMessage = nil
        showPasteFallbackAction = false
        progressStage = mode == .url ? .fetchingPage : .packagingEPUB

        let currentMode = mode
        let targetURL = detectedURL
        let titleInput = pastedTitle
        let bodyInput = pastedBody

        PostHogAnalytics.shared.capture("web_article_import_started", properties: [
            "mode": currentMode.rawValue,
            "host": targetURL?.host ?? "",
        ])

        Task { @MainActor in
            defer { isImporting = false }
            do {
                try await library.ensureCanImport(additionalBookCount: 1)
                let conversion: WebArticleConversionResult
                switch currentMode {
                case .url:
                    guard let targetURL else { throw WebArticleToEPUBConverter.ConversionError.invalidURL }
                    conversion = try await WebArticleToEPUBConverter.convert(url: targetURL) { progressStage = $0 }
                case .pastedText:
                    conversion = try await WebArticleToEPUBConverter.convertPastedText(title: titleInput, content: bodyInput)
                }

                defer { try? FileManager.default.removeItem(at: conversion.epubURL) }
                guard let absolute = conversion.epubURL.anyURL.absoluteURL else {
                    throw WebArticleToEPUBConverter.ConversionError.packagingFailed("Invalid EPUB URL")
                }
                let importedBook = try await library.importPublication(from: absolute)
                PostHogAnalytics.shared.capture("web_article_import_succeeded", properties: [
                    "mode": currentMode.rawValue,
                    "host": conversion.sourceHost ?? "",
                    "word_count": conversion.wordCount,
                    "image_count": conversion.embeddedImageCount,
                ])
                homeNotify(.success)
                dismiss()
                onImported(importedBook)
            } catch LibraryError.bookLimitReached {
                showBookLimitPaywall = true
            } catch {
                errorMessage = error.localizedDescription
                showPasteFallbackAction = currentMode == .url
                PostHogAnalytics.shared.capture("web_article_import_failed", properties: [
                    "mode": currentMode.rawValue,
                    "host": targetURL?.host ?? "",
                    "error": error.localizedDescription,
                ])
                homeNotify(.warning)
            }
        }
    }
}
