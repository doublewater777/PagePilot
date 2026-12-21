//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Centralized size-class, container-measure, and reserved-region layout rules for
/// iPhone Duo, iPhone, iPad, and Mac.
enum DuoLayoutPolicy {
    static func bookshelfColumnCount(for availableWidth: CGFloat) -> Int {
        min(6, max(3, Int((availableWidth + 14) / 84)))
    }

    static func pageFrame(in bounds: CGRect, insets: UIEdgeInsets) -> CGRect {
        let twoPages: CGFloat = 804
        guard bounds.width >= twoPages else { return bounds.inset(by: insets) }
        let side = min(max(insets.left, insets.right), (bounds.width - twoPages) / 2)
        return bounds.inset(by: UIEdgeInsets(top: insets.top, left: side, bottom: insets.bottom, right: side))
    }

    struct FloatingControlPlacement: Equatable {
        let centerX: CGFloat
        let maxWidth: CGFloat
        let avoidsVerticalDivision: Bool
    }

    static func floatingControlPlacement(
        safeBounds: CGRect,
        activeDivision: CGRect?,
        preferredMaxWidth: CGFloat = 500,
        horizontalMargin: CGFloat = 14
    ) -> FloatingControlPlacement {
        let usableFullWidth = max(120, safeBounds.width - horizontalMargin * 2)
        guard let division = activeDivision, division.width > 0, division.height > division.width,
              division.minX > safeBounds.minX + 120, division.maxX < safeBounds.maxX - 120 else {
            return FloatingControlPlacement(centerX: safeBounds.midX, maxWidth: min(preferredMaxWidth, usableFullWidth), avoidsVerticalDivision: false)
        }

        let leading = CGRect(x: safeBounds.minX, y: safeBounds.minY, width: max(0, division.minX - safeBounds.minX), height: safeBounds.height)
        let trailing = CGRect(x: division.maxX, y: safeBounds.minY, width: max(0, safeBounds.maxX - division.maxX), height: safeBounds.height)
        let chosen = leading.width >= trailing.width ? leading : trailing
        return FloatingControlPlacement(
            centerX: chosen.midX,
            maxWidth: min(preferredMaxWidth, max(120, chosen.width - horizontalMargin * 2)),
            avoidsVerticalDivision: true
        )
    }

    @MainActor
    static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }
            ?? scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
            ?? scenes.first
    }

    @MainActor
    static func activeDisplayScreen() -> UIScreen? { activeWindowScene()?.screen }
}

// MARK: - SwiftUI Vertical Bar & Reserved Region Helpers

struct VerticalBarAwareReader<Content: View>: View {
    let content: (_ hasVerticalBar: Bool) -> Content

    init(@ViewBuilder content: @escaping (_ hasVerticalBar: Bool) -> Content) {
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            VerticalBarAwareReader271(content: content)
        } else {
            content(false)
        }
        #else
        content(false)
        #endif
    }
}

#if compiler(>=6.4.1)
@available(iOS 27.1, *)
private struct VerticalBarAwareReader271<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    let content: (_ hasVerticalBar: Bool) -> Content

    var body: some View { content(toolbarVerticalEdge != nil) }
}
#endif

extension View {
    @ViewBuilder
    func verticalBarActions<Actions: View>(visible: Bool, @ViewBuilder actions: () -> Actions) -> some View {
        if #available(iOS 27.1, *) {
            toolbar {
                if visible {
                    ToolbarItemGroup(placement: .topBarTrailing, content: actions).visibilityPriority(.high)
                }
            }
        } else {
            self
        }
    }
}
