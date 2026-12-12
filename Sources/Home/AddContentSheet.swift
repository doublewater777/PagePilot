//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Clean categorized sheet for importing books, web articles, and cloud libraries from the Desk "+" button.
struct AddContentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let onImportWebArticle: () -> Void
    let onImportLocalFiles: () -> Void
    let onOpenWebDAV: () -> Void
    let onOpenWiFiTransfer: () -> Void
    let onOpenDeviceTransfer: () -> Void
    let onOpenOPDS: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    sectionGroup(title: NSLocalizedString("add_content_section_quick", comment: "")) {
                        actionRow(
                            icon: "globe",
                            tint: AppColors.accentTeal,
                            title: NSLocalizedString("library_import_web_article", comment: ""),
                            subtitle: NSLocalizedString("add_content_web_subtitle", comment: ""),
                            action: onImportWebArticle
                        )
                        Divider().padding(.leading, 58)
                        actionRow(
                            icon: "folder",
                            tint: AppColors.accentBlue,
                            title: NSLocalizedString("library_import_local", comment: ""),
                            subtitle: NSLocalizedString("add_content_local_subtitle", comment: ""),
                            action: onImportLocalFiles
                        )
                    }

                    sectionGroup(title: NSLocalizedString("add_content_section_cloud", comment: "")) {
                        actionRow(
                            icon: "externaldrive.connected.to.line.below",
                            tint: .indigo,
                            title: NSLocalizedString("library_webdav_cloud", comment: ""),
                            subtitle: NSLocalizedString("add_content_webdav_subtitle", comment: ""),
                            action: onOpenWebDAV
                        )
                        Divider().padding(.leading, 58)
                        actionRow(
                            icon: "wifi",
                            tint: AppColors.accentTeal,
                            title: NSLocalizedString("library_wifi_transfer", comment: ""),
                            subtitle: NSLocalizedString("add_content_wifi_subtitle", comment: ""),
                            action: onOpenWiFiTransfer
                        )
                        Divider().padding(.leading, 58)
                        actionRow(
                            icon: "ipad.and.iphone",
                            tint: AppColors.accentBlue,
                            title: NSLocalizedString("library_device_transfer", comment: ""),
                            subtitle: NSLocalizedString("add_content_device_subtitle", comment: ""),
                            action: onOpenDeviceTransfer
                        )
                        Divider().padding(.leading, 58)
                        actionRow(
                            icon: "books.vertical",
                            tint: .orange,
                            title: NSLocalizedString("opds_add_feed", comment: ""),
                            subtitle: NSLocalizedString("add_content_opds_subtitle", comment: ""),
                            action: onOpenOPDS
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(NSLocalizedString("add_content_sheet_title", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(NSLocalizedString("done_button", comment: "")) {
                        dismiss()
                    }
                }
            }
        }
    }

    private func sectionGroup<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(AppColors.secondaryText)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
        }
    }

    private func actionRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(colorScheme == .dark ? 0.20 : 0.11))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.tertiaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
