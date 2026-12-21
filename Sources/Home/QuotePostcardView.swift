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
        self.chapterTitle = nonEmpty(chapterTitle)
        self.date = date
    }
}

struct QuotePostcardView: View {
    let payload: QuotePostcardPayload

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedTheme: QuotePostcardTheme = .paper
    @State private var showMascotSeal = true
    @State private var isSaving = false
    @State private var toastMessage: String?
    @State private var showToast = false
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    themePicker
                    mascotSealToggle
                    postcardCanvas
                        .frame(maxWidth: 316).frame(minHeight: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.06), lineWidth: 0.75))
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.14), radius: 22, x: 0, y: 12)
                        .padding(.horizontal, 20)
                    actionButtons
                }
                .frame(maxWidth: 520).frame(maxWidth: .infinity).padding(.vertical, 16)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(homeL10n("quote_postcard_title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton { dismiss() } } }
            .overlay(toastOverlay)
            .sheet(isPresented: $showShareSheet) {
                if let shareImage {
                    QuotePostcardActivityView(image: shareImage) { completed in
                        guard completed else { return }
                        Analytics.shared.log(.quotePostcardShared(channel: "share_sheet", theme: selectedTheme.rawValue, hasNote: payload.note != nil))
                    }
                }
            }
        }
    }

    // MARK: - Controls

    private var themePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuotePostcardTheme.allCases) { theme in
                    let isSelected = selectedTheme == theme
                    chipButton(isSelected: isSelected, tint: AppColors.accentBlue, darkFill: 0.22,
                               borderColor: isSelected ? AppColors.accentBlue : Color.primary.opacity(0.06),
                               borderWidth: isSelected ? 1.4 : 0.75, hPadding: 13, vPadding: 8) {
                        selectedTheme = theme
                    } label: {
                        Circle().fill(theme.palette.swatch).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Color.primary.opacity(0.16), lineWidth: 0.6))
                        Text(theme.title).font(.system(size: 13, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.secondaryText)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private var mascotSealToggle: some View {
        chipButton(isSelected: showMascotSeal, tint: AppColors.accentTeal, darkFill: 0.20,
                   borderColor: showMascotSeal ? AppColors.accentTeal.opacity(0.6) : Color.primary.opacity(0.06),
                   borderWidth: 0.85, hPadding: 12, vPadding: 6) {
            showMascotSeal.toggle()
        } label: {
            Image(systemName: showMascotSeal ? "checkmark.seal.fill" : "seal").font(.system(size: 12, weight: .semibold))
            Text(homeL10n("quote_postcard_mascot_seal")).font(.system(size: 12.5, weight: .medium))
        }
        .foregroundStyle(showMascotSeal ? AppColors.accentTeal : AppColors.secondaryText)
    }

    private func chipButton<Content: View>(
        isSelected: Bool, tint: Color, darkFill: Double, borderColor: Color, borderWidth: CGFloat,
        hPadding: CGFloat, vPadding: CGFloat, action: @escaping () -> Void, @ViewBuilder label: () -> Content
    ) -> some View {
        Button {
            homeImpact()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82), action)
        } label: {
            HStack(spacing: 6, content: label)
                .padding(.horizontal, hPadding).padding(.vertical, vPadding)
                .background(isSelected ? tint.opacity(colorScheme == .dark ? darkFill : 0.10) : AppColors.cardBackground, in: Capsule())
                .overlay(Capsule().stroke(borderColor, lineWidth: borderWidth))
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button(action: savePostcardToPhotos) {
                HStack(spacing: 8) {
                    if isSaving { ProgressView().tint(AppColors.primaryButtonForeground) }
                    else { Image(systemName: "square.and.arrow.down.fill") }
                    Text(homeL10n("share_card_save"))
                }
                .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AppColors.primaryButtonForeground)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(isSaving).buttonStyle(PremiumButtonStyle())

            Button(action: presentSystemShare) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue).frame(width: 52, height: 48)
                    .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(isSaving).buttonStyle(PremiumButtonStyle())
        }
        .padding(.horizontal, 24).padding(.top, 4)
    }

    // MARK: - Postcard Canvas

    private var postcardCanvas: some View {
        let style = selectedTheme.palette
        let quoteFontSize: CGFloat = payload.quote.count > 160 ? 15.5 : (payload.quote.count > 90 ? 17.5 : 19.5)

        return ZStack {
            style.canvas
            Circle().fill(style.glow).frame(width: 240, height: 240).blur(radius: 56).offset(x: 96, y: -120)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(homeL10n("quote_postcard_kicker")).font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.3).foregroundStyle(style.accent)
                    Spacer()
                    Text(ReadingStatsView.text(payload.date, "yyyyMMMd"))
                        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(style.muted)
                }
                .padding(.bottom, 22)

                Text("“").font(.system(size: 46, weight: .bold, design: .serif))
                    .foregroundStyle(style.accent.opacity(0.45)).frame(height: 28, alignment: .topLeading)

                Text(payload.quote)
                    .font(.system(size: quoteFontSize, weight: .medium, design: .serif))
                    .foregroundStyle(style.primary).lineSpacing(7)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)

                if let note = payload.note {
                    VStack(alignment: .leading, spacing: 6) {
                        Rectangle().fill(style.divider).frame(height: 1).padding(.vertical, 14)
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "pencil.line").font(.system(size: 11, weight: .semibold)).foregroundStyle(style.accent).padding(.top, 2)
                            Text(note).font(.system(size: 13)).foregroundStyle(style.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Spacer(minLength: 28)

                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("《\(payload.bookTitle)》").font(.system(size: 13.5, weight: .bold, design: .serif))
                            .foregroundStyle(style.primary).lineLimit(2)
                        if let subtitle = attributionSubtitle {
                            Text(subtitle).font(.system(size: 11, weight: .medium)).foregroundStyle(style.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if showMascotSeal {
                        MascotPostcardSeal(accentColor: style.accent, borderColor: style.divider, surfaceColor: style.divider.opacity(0.45))
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(AppColors.accentGradient).frame(width: 24, height: 24)
                            Image(systemName: "book.pages.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
                }
                .padding(.top, 14)
                .overlay(alignment: .top) { Rectangle().fill(style.divider).frame(height: 0.75) }
            }
            .padding(24)
        }
    }

    private var attributionSubtitle: String? {
        let parts = [payload.author, payload.chapterTitle].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Export

    @MainActor
    private func renderImage() -> UIImage? {
        let renderer = ImageRenderer(content: postcardCanvas.frame(width: 360).frame(minHeight: 432))
        renderer.scale = 3.0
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
                    Analytics.shared.log(.quotePostcardShared(channel: "photos", theme: self.selectedTheme.rawValue, hasNote: self.payload.note != nil))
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

private enum QuotePostcardTheme: String, CaseIterable, Identifiable {
    case paper, midnight, dawn

    struct Palette {
        let swatch, canvas: LinearGradient
        let glow, primary, secondary, muted, accent, divider: Color
    }

    var id: String { rawValue }
    var title: String { homeL10n("share_card_theme_" + rawValue) }

    var palette: Palette {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        func grad(_ a: Color, _ b: Color) -> LinearGradient { LinearGradient(colors: [a, b], startPoint: .topLeading, endPoint: .bottomTrailing) }
        switch self {
        case .paper:
            return Palette(swatch: grad(rgb(251, 247, 239), rgb(242, 235, 222)), canvas: grad(rgb(252, 249, 243), rgb(245, 240, 231)),
                           glow: .orange.opacity(0.12), primary: rgb(33, 31, 28), secondary: rgb(105, 98, 88),
                           muted: rgb(142, 134, 123), accent: AppColors.accentBlue, divider: .black.opacity(0.1))
        case .midnight:
            return Palette(swatch: grad(rgb(21, 27, 40), rgb(13, 17, 26)), canvas: grad(rgb(24, 30, 44), rgb(14, 18, 27)),
                           glow: AppColors.accentTeal.opacity(0.24), primary: .white, secondary: .white.opacity(0.72),
                           muted: .white.opacity(0.48), accent: AppColors.accentTeal, divider: .white.opacity(0.18))
        case .dawn:
            return Palette(swatch: grad(AppColors.accentBlue, AppColors.accentTeal), canvas: grad(rgb(28, 84, 184), rgb(18, 132, 126)),
                           glow: .white.opacity(0.22), primary: .white, secondary: .white.opacity(0.84),
                           muted: .white.opacity(0.7), accent: .white, divider: .white.opacity(0.18))
        }
    }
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
