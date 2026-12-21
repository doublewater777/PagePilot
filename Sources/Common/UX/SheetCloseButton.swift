//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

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

enum AppSheetStyle { case compact, content, painted }

private struct AppSheetStyleModifier: ViewModifier {
    let style: AppSheetStyle

    func body(content: Content) -> some View {
        content
            .presentationDetents(style == .compact ? [.medium, .large] : [.large])
            .presentationDragIndicator(style == .painted ? .hidden : .visible)
    }
}

extension View {
    func appSheetStyle(_ style: AppSheetStyle) -> some View {
        modifier(AppSheetStyleModifier(style: style))
    }

    func settingsSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            NavigationStack {
                MeView().toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        SheetCloseButton { isPresented.wrappedValue = false }
                    }
                }
            }
            .appSheetStyle(.content)
        }
    }
}
