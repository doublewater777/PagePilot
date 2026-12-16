//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumShared
import SwiftUI
import UIKit

/// Sheet allowing users to turn any web article URL (WeChat Official Accounts,
/// Substack, blogs, news) or pasted long-form text into a clean offline EPUB
/// and start reading immediately.
struct WebArticleImportSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case url
        case pastedText

        var id: String { rawValue }

        var title: String {
            switch self {
            case .url:
                return NSLocalizedString("web_import_mode_url", comment: "")
            case .pastedText:
                return NSLocalizedString("web_import_mode_text", comment: "")
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    let library: LibraryService
    let initialURLString: String?
    let autoStartIfValidURL: Bool
    let onImported: (Book) -> Void

    @State private var mode: Mode = .url
    @State private var urlInput: String = ""
    @State private var pastedTitle: String = ""
    @State private var pastedBody: String = ""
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

    private var detectedURL: URL? {
        WebArticleToEPUBConverter.normalizeWebURL(urlInput)
    }

    private var canSubmit: Bool {
        guard !isImporting else { return false }
        switch mode {
        case .url:
            return detectedURL != nil
        case .pastedText:
            return !pastedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerIntro

                    Picker("", selection: $mode) {
                        ForEach(Mode.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isImporting)
                    .onChange(of: mode) { _, _ in
                        errorMessage = nil
                        showPasteFallbackAction = false
                    }

                    if mode == .url {
                        urlInputSection
                    } else {
                        pastedTextSection
                    }

                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    if isImporting {
                        progressCard
                    }

                    submitButton
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(NSLocalizedString("web_import_nav_title", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("cancel_button", comment: "")) {
                        dismiss()
                    }
                    .disabled(isImporting)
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
            Image(systemName: "globe.badge.chevron.backward")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(AppColors.accentBlue)
                .frame(width: 40, height: 40)
                .background(AppColors.accentBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(NSLocalizedString("web_import_headline", comment: ""))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                Text(NSLocalizedString("web_import_subtitle", comment: ""))
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var urlInputSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(NSLocalizedString("web_import_url_label", comment: ""))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppColors.primaryText)
                Spacer()
                Button {
                    pasteURLFromClipboard()
                } label: {
                    Label(NSLocalizedString("web_import_paste_button", comment: ""), systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isImporting)
            }

            TextField(
                NSLocalizedString("web_import_url_placeholder", comment: ""),
                text: $urlInput,
                axis: .vertical
            )
            .lineLimit(2...4)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            .padding(14)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
            .disabled(isImporting)

            if let host = detectedURL?.host {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(AppColors.accentTeal)
                    Text(String(format: NSLocalizedString("web_import_detected_host_format", comment: ""), host))
                        .font(.caption)
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }
            } else {
                Text(NSLocalizedString("web_import_url_hint", comment: ""))
                    .font(.caption)
                    .foregroundStyle(AppColors.secondaryText)
            }
        }
    }

    private var pastedTextSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(NSLocalizedString("web_import_title_optional_label", comment: ""))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.primaryText)

            TextField(
                NSLocalizedString("web_import_title_placeholder", comment: ""),
                text: $pastedTitle
            )
            .padding(12)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
            .disabled(isImporting)

            HStack {
                Text(NSLocalizedString("web_import_text_body_label", comment: ""))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppColors.primaryText)
                Spacer()
                Button {
                    pasteTextFromClipboard()
                } label: {
                    Label(NSLocalizedString("web_import_paste_button", comment: ""), systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isImporting)
            }

            ZStack(alignment: .topLeading) {
                if pastedBody.isEmpty {
                    Text(NSLocalizedString("web_import_text_placeholder", comment: ""))
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $pastedBody)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180, maxHeight: 280)
                    .padding(10)
                    .disabled(isImporting)
            }
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
        }
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showPasteFallbackAction && mode == .url {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mode = .pastedText
                    }
                } label: {
                    Label(NSLocalizedString("web_import_switch_to_paste", comment: ""), systemImage: "doc.text")
                        .font(.subheadline.weight(.semibold))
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
            Text(progressLabel)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppColors.primaryText)
            Spacer()
        }
        .padding(14)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var progressLabel: String {
        switch progressStage {
        case .fetchingPage:
            return NSLocalizedString("web_import_progress_fetching", comment: "")
        case .extractingContent:
            return NSLocalizedString("web_import_progress_extracting", comment: "")
        case .downloadingImages:
            return NSLocalizedString("web_import_progress_images", comment: "")
        case .packagingEPUB, .none:
            return NSLocalizedString("web_import_progress_packaging", comment: "")
        }
    }

    private var submitButton: some View {
        Button {
            startImport()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "book.closed.fill")
                Text(NSLocalizedString("web_import_submit_button", comment: ""))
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

    private func pasteURLFromClipboard() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return }
        urlInput = raw
        errorMessage = nil
    }

    private func pasteTextFromClipboard() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard let raw = UIPasteboard.general.string, !raw.isEmpty else { return }
        pastedBody = raw
        errorMessage = nil
    }

    private func startImport() {
        guard canSubmit else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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

        Task {
            do {
                let conversion: WebArticleConversionResult
                switch currentMode {
                case .url:
                    guard let targetURL else {
                        throw WebArticleToEPUBConverter.ConversionError.invalidURL
                    }
                    conversion = try await WebArticleToEPUBConverter.convert(url: targetURL) { stage in
                        progressStage = stage
                    }
                case .pastedText:
                    conversion = try await WebArticleToEPUBConverter.convertPastedText(
                        title: titleInput,
                        content: bodyInput
                    )
                }

                defer { try? FileManager.default.removeItem(at: conversion.epubURL) }
                guard let absolute = conversion.epubURL.anyURL.absoluteURL else {
                    throw WebArticleToEPUBConverter.ConversionError.packagingFailed("Invalid EPUB URL")
                }
                let importedBook = try await library.importPublication(from: absolute)

                await MainActor.run {
                    isImporting = false
                    PostHogAnalytics.shared.capture("web_article_import_succeeded", properties: [
                        "mode": currentMode.rawValue,
                        "host": conversion.sourceHost ?? "",
                        "word_count": conversion.wordCount,
                        "image_count": conversion.embeddedImageCount,
                    ])
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    dismiss()
                    onImported(importedBook)
                }
            } catch LibraryError.bookLimitReached {
                await MainActor.run {
                    isImporting = false
                    showBookLimitPaywall = true
                }
            } catch {
                await MainActor.run {
                    isImporting = false
                    errorMessage = error.localizedDescription
                    showPasteFallbackAction = (currentMode == .url)
                    PostHogAnalytics.shared.capture("web_article_import_failed", properties: [
                        "mode": currentMode.rawValue,
                        "host": targetURL?.host ?? "",
                        "error": error.localizedDescription,
                    ])
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
        }
    }
}
