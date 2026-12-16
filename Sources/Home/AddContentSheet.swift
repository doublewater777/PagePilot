//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// A parcel of books has come. Files first, because most books arrive that way, the rare places in a menu.
struct AddContentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var onOpenPublicLibrary: (() -> Void)? = nil
    let onImportWebArticle: () -> Void
    let onImportLocalFiles: () -> Void
    let onOpenWebDAV: () -> Void
    let onOpenWiFiTransfer: () -> Void
    let onOpenDeviceTransfer: () -> Void
    let onOpenOPDS: () -> Void

    #if targetEnvironment(macCatalyst)
    private let computerTitle: LocalizedStringKey = "add_content_wifi_title_mac"
    #else
    private let computerTitle: LocalizedStringKey = "add_content_wifi_title"
    #endif

    var body: some View {
        PaintedReader { layout in
            PaintedTab(layout: layout, title: nil, artHeight: layout.size.height * 0.24...layout.size.height * 0.56, overlap: 16) {
                PaintedScene(name: "ImportParcel", scale: layout.isWide ? 1 : 1.39,
                             point: UnitPoint(x: 0.5, y: 0.55), spot: UnitPoint(x: 0.5, y: 0.48)) { _ in }
                    .paintedEdges(layout)
                    .accessibilityHidden(true)
            } actions: {
                Spacer()
                Button { dismiss() } label: { RoundIcon(name: "xmark", onPainting: !layout.isWide) }
                    .accessibilityLabel(Text("close_button"))
            } page: {
                VStack(spacing: 0) {
                    PaintedWords(title: NSLocalizedString("add_content_sheet_title", comment: ""), layout: layout) {
                        PaintedText("add_content_local_subtitle", font: layout.textFont)
                    }
                    Button { choose(onImportLocalFiles) } label: {
                        Label("add_content_files_button", systemImage: "folder.fill")
                    }
                    .buttonStyle(PaintedButtonStyle())
                    .padding(.top, 20)
                    .padding(.bottom, 16)
                    VStack(spacing: 0) {
                        row("globe", "add_content_web_title", "add_content_web_subtitle", action: onImportWebArticle)
                        Divider().padding(.leading, 56)
                        row("laptopcomputer", computerTitle, "add_content_wifi_subtitle", action: onOpenWiFiTransfer)
                    }
                    .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
                    Menu {
                        if let onOpenPublicLibrary {
                            menuItem("text.book.closed", "public_library_title", "add_content_public_library_subtitle", action: onOpenPublicLibrary)
                        }
                        menuItem("externaldrive.connected.to.line.below", "library_webdav_cloud", "add_content_webdav_subtitle", action: onOpenWebDAV)
                        menuItem("ipad.and.iphone", "library_device_transfer", "add_content_device_subtitle", action: onOpenDeviceTransfer)
                        menuItem("books.vertical", "opds_add_feed", "add_content_opds_subtitle", action: onOpenOPDS)
                    } label: {
                        Text("add_content_more")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(AppColors.accentBlue)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .padding(.top, 4)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .inMiddleOfPaper(layout)
            }
        }
        // The desk stays in sight above it.
        .presentationDetents([.fraction(0.84)])
    }

    private func choose(_ action: () -> Void) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        action()
        dismiss()
    }

    private func row(_ icon: String, _ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button { choose(action) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(AppColors.primaryText)
                    Text(subtitle).font(.footnote).foregroundStyle(AppColors.secondaryText)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
    }

    private func menuItem(_ icon: String, _ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button { choose(action) } label: {
            Text(title)
            Text(subtitle)
            Image(systemName: icon)
        }
    }
}
