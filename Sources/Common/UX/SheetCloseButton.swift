//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

/// Circular × control for dismissing sheets, adapting to native symbol+title
/// presentation when hosted inside an iPhone Duo vertical toolbar.
struct SheetCloseButton: View {
    var accessibilityLabel: String = NSLocalizedString("close_button", comment: "")
    var usesInlineOverlayStyle: Bool = false
    var action: () -> Void

    var body: some View {
        VerticalBarAwareReader { hasVerticalBar in
            if hasVerticalBar && !usesInlineOverlayStyle {
                Button(accessibilityLabel, systemImage: "xmark", action: action)
            } else {
                Button(action: action) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color(.secondarySystemFill))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel)
            }
        }
    }
}


/// PagePilot presentation levels for first-party sheets.
/// System-owned presentations such as share sheets and Safari keep their native behavior.
enum AppSheetStyle {
    /// Short, focused tasks start compact and can expand when content needs more room.
    case compact
    /// Navigation or content-heavy tasks use the system large sheet.
    case content
    /// A painting reaches the top edge and has its own close button there.
    case painted
}

private struct AppSheetStyleModifier: ViewModifier {
    let style: AppSheetStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        switch style {
        case .compact:
            content
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        case .content:
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        case .painted:
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
    }
}

extension View {
    func appSheetStyle(_ style: AppSheetStyle) -> some View {
        modifier(AppSheetStyleModifier(style: style))
    }

    /// Every tab opens the settings the same way.
    func settingsSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            NavigationStack {
                MeView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            SheetCloseButton { isPresented.wrappedValue = false }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
    }
}
