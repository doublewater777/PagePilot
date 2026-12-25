//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Photos
import SwiftUI
import UIKit

/// Payload for rendering a single-quote editorial postcard from Reader or Journal.
struct QuotePostcardPayload: Identifiable, Equatable {
    let id: String
    let quote: String
    let note: String?
    let bookTitle: String
    let author: String?
    let chapterTitle: String?
    let date: Date

    init?(highlight: Highlight, bookTitle: String, author: String?) {
        guard let quote = highlight.locator.text.sanitized().highlight,
              !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.init(id: highlight.id.map { "hl-\($0.rawValue)" } ?? UUID().uuidString,
                  quote: quote, note: highlight.note, bookTitle: bookTitle, author: author,
                  chapterTitle: highlight.locator.title, date: highlight.created)
    }

    init(
        id: String = UUID().uuidString,
        quote: String,
        note: String? = nil,
        bookTitle: String,
        author: String? = nil,
        chapterTitle: String? = nil,
        date: Date = Date()
    ) {
        let nonEmpty: (String?) -> String? = {
            let trimmed = $0?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        self.id = id
        self.quote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = nonEmpty(note)
        self.bookTitle = bookTitle
        self.author = homeCleanAuthor(author)
        let chapter = nonEmpty(chapterTitle)
        self.chapterTitle = chapter == nonEmpty(bookTitle) ? nil : chapter
        self.date = date
    }
}

struct QuotePostcardView: View {
    let payload: QuotePostcardPayload

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var canvasWidth: CGFloat = 360
    @State private var isSaving = false
    @State private var toastMessage: String?
    @State private var showToast = false
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false

    var body: some View {
        NavigationStack {
            GeometryReader { available in
                ScrollView(.vertical, showsIndicators: false) {
                    postcardCanvas
                        .frame(maxWidth: 360)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                            if width > 0 { canvasWidth = width }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.06), lineWidth: 0.75))
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.14), radius: 22, x: 0, y: 12)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, minHeight: available.size.height)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionButtons
                    .frame(maxWidth: 520)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
            .background(AppColors.paper.ignoresSafeArea())
            .navigationTitle(homeL10n("quote_postcard_title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() } } }
            .overlay(toastOverlay)
            .sheet(isPresented: $showShareSheet) {
                if let shareImage {
                    QuotePostcardActivityView(image: shareImage) { completed in
                        guard completed else { return }
                        Analytics.shared.log(.quotePostcardShared(channel: "share_sheet", theme: "paper", hasNote: payload.note != nil))
                    }
                }
            }
        }
    }

    // MARK: - Controls

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button(action: savePostcardToPhotos) {
                HStack(spacing: 8) {
                    if isSaving { ProgressView().tint(AppColors.primaryButtonForeground) }
                    else { Image(systemName: "square.and.arrow.down.fill") }
                    Text(homeL10n("share_card_save"))
                }
                .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AppColors.primaryButtonForeground)
                .frame(maxWidth: .infinity).frame(minHeight: 52)
                .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(isSaving).buttonStyle(PremiumButtonStyle())

            Button(action: presentSystemShare) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue).frame(width: 52, height: 52)
                    .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .accessibilityLabel(Text("reader_share"))
            .disabled(isSaving).buttonStyle(PremiumButtonStyle())
        }
        .padding(.horizontal, 24).padding(.top, 4)
    }

    // MARK: - Postcard Canvas

    private var postcardCanvas: some View {
        let quoteFontSize: CGFloat = payload.quote.count > 160 ? 16 : (payload.quote.count > 90 ? 18 : (payload.quote.count > 40 ? 20 : 25))

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(homeL10n("quote_postcard_kicker")).font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.3).foregroundStyle(Paper.accent)
                Spacer()
                Text(ReadingStatsView.text(payload.date, "yyyyMMMd"))
                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(Paper.muted)
            }
            .padding(.bottom, 22)

            Spacer(minLength: 4)
            Text("“").font(.system(size: 46, weight: .bold, design: .serif))
                .foregroundStyle(Paper.accent.opacity(0.45)).frame(height: 28, alignment: .topLeading)

            Text(verbatim: payload.quote)
                .font(.system(size: quoteFontSize, weight: .medium, design: .serif))
                .foregroundStyle(Paper.primary).lineSpacing(7)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)

            if let note = payload.note {
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle().fill(Paper.divider).frame(height: 1).padding(.vertical, 14)
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "pencil.line").font(.system(size: 11, weight: .semibold)).foregroundStyle(Paper.accent).padding(.top, 2)
                        Text(verbatim: note).font(.system(size: 13)).foregroundStyle(Paper.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Spacer(minLength: 28)

            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: payload.bookTitle).font(.system(size: 13.5, weight: .bold, design: .serif))
                        .foregroundStyle(Paper.primary).fixedSize(horizontal: false, vertical: true)
                    if let subtitle = attributionSubtitle {
                        Text(subtitle).font(.system(size: 11, weight: .medium)).foregroundStyle(Paper.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Image(decorative: "PagePilotAppIcon").resizable().scaledToFit()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .padding(.top, 14)
            .overlay(alignment: .top) { Rectangle().fill(Paper.divider).frame(height: 0.75) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: payload.quote.count <= 40 ? 320 : 432)
        .background(Paper.canvas)
        .environment(\.colorScheme, .light)
    }

    private var attributionSubtitle: String? {
        let parts = [payload.author, payload.chapterTitle].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Export

    @MainActor
    func renderImage() -> UIImage? {
        let renderer = ImageRenderer(content: postcardCanvas.frame(width: canvasWidth).fixedSize(horizontal: false, vertical: true))
        renderer.scale = 1080 / canvasWidth
        return renderer.uiImage
    }

    private func presentSystemShare() {
        Task { @MainActor in
            guard let image = renderImage() else { return }
            shareImage = image
            showShareSheet = true
        }
    }

    private func savePostcardToPhotos() {
        isSaving = true
        Task { @MainActor in
            guard let image = renderImage() else {
                displayToast(homeL10n("share_card_saved_error"))
                isSaving = false
                return
            }
            var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
            guard status == .authorized || status == .limited else {
                displayToast(homeL10n("share_card_saved_error"))
                isSaving = false
                return
            }
            persistToPhotoLibrary(image)
        }
    }

    private func persistToPhotoLibrary(_ image: UIImage) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        } completionHandler: { success, error in
            DispatchQueue.main.async {
                self.isSaving = false
                if success {
                    Analytics.shared.log(.quotePostcardShared(channel: "photos", theme: "paper", hasNote: self.payload.note != nil))
                    self.displayToast(homeL10n("share_card_saved_success"))
                    homeImpact(.medium)
                } else {
                    self.displayToast(error?.localizedDescription ?? homeL10n("share_card_saved_error"))
                }
            }
        }
    }

    private func displayToast(_ message: String) {
        toastMessage = message
        showToast = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { self.showToast = false }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if showToast, let toastMessage {
            VStack {
                Spacer()
                Text(toastMessage)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                    .shadow(color: Color.black.opacity(0.14), radius: 12, y: 5).padding(.bottom, 32)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showToast)
        }
    }
}

private enum Paper {
    static let canvas = LinearGradient(
        colors: [Color(red: 0.99, green: 0.98, blue: 0.95), Color(red: 0.96, green: 0.94, blue: 0.91)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let primary = Color(red: 0.13, green: 0.12, blue: 0.11)
    static let secondary = Color(red: 0.41, green: 0.38, blue: 0.35)
    static let muted = Color(red: 0.47, green: 0.44, blue: 0.4)
    static let accent = AppColors.actionFill
    static let divider = Color.black.opacity(0.1)
}

private struct QuotePostcardActivityView: UIViewControllerRepresentable {
    let image: UIImage
    var onComplete: ((Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onComplete?(completed) }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
