//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - iPhone Duo & Adaptive Multi-Display Layout Policy

/// Centralized size-class, container-measure, and reserved-region layout rules for
/// iPhone Duo (outer 466×678, inner portrait 669×951, inner landscape 951×669,
/// half-folded Book / Table-top poses, Split View) alongside iPhone, iPad, and Mac.
///
/// Follows Apple's core principle: decide layout from size classes, container bounds,
/// and active reserved regions — never from device model names or orientation flags.
enum DuoLayoutPolicy {
    /// Covers in one row of the shelf: four on an iPhone, up to six on an iPad.
    static func bookshelfColumnCount(for availableWidth: CGFloat) -> Int {
        min(6, max(3, Int((availableWidth + 14) / 84)))
    }

    /// The part of the screen for the pages of a book. Where there is room for two, they meet in the middle:
    /// the bar on one side of iPhone Duo must not push them off the fold.
    static func pageFrame(in bounds: CGRect, insets: UIEdgeInsets) -> CGRect {
        // Readium shows two from 50 em on.
        let twoPages: CGFloat = 804
        guard bounds.width >= twoPages else { return bounds.inset(by: insets) }
        let side = min(max(insets.left, insets.right), (bounds.width - twoPages) / 2)
        return bounds.inset(by: UIEdgeInsets(top: insets.top, left: side, bottom: insets.bottom, right: side))
    }

    /// Placement result for hand-positioned Reader floating controls (bottom dock / top micro pill)
    /// that must stay inside asymmetric safe areas and clear of an active 40pt `.division` fold.
    struct FloatingControlPlacement: Equatable {
        /// Horizontal center X in the parent view's coordinate space.
        let centerX: CGFloat
        /// Maximum width available without clipping into safe-area bars or the fold.
        let maxWidth: CGFloat
        /// Whether controls sit on a single split half (e.g. half-folded Book pose).
        let avoidsVerticalDivision: Bool
    }

    /// Computes horizontal placement for a floating Reader control bar inside `safeBounds`,
    /// staying completely clear of an active vertical division (Book pose) while staying
    /// centered inside the asymmetric safe area when flat or folded horizontally (Table-top).
    ///
    /// - Parameters:
    ///   - safeBounds: `view.bounds.inset(by: view.safeAreaInsets)` in view coordinates.
    ///   - activeDivision: Active `.division` frame in the same coordinate space, or `nil` when flat.
    ///   - preferredMaxWidth: Ideal max width when unsplit (e.g. 500pt for reader dock).
    ///   - horizontalMargin: Margin from safe bounds and from the division band edge.
    static func floatingControlPlacement(
        safeBounds: CGRect,
        activeDivision: CGRect?,
        preferredMaxWidth: CGFloat = 500,
        horizontalMargin: CGFloat = 14
    ) -> FloatingControlPlacement {
        let usableFullWidth = max(120, safeBounds.width - horizontalMargin * 2)

        guard let division = activeDivision,
              division.width > 0,
              division.height > division.width,
              division.minX > safeBounds.minX + 120,
              division.maxX < safeBounds.maxX - 120
        else {
            return FloatingControlPlacement(
                centerX: safeBounds.midX,
                maxWidth: min(preferredMaxWidth, usableFullWidth),
                avoidsVerticalDivision: false
            )
        }

        // Vertical fold in Book pose: split into leading and trailing halves and pick the
        // wider half (e.g. 455.5pt leading vs 371.5pt trailing when bar is trailing, or
        // 371.5pt leading vs 455.5pt trailing when Split View bar is leading) so the slider
        // and 4 paper preset buttons have maximum breathing room with zero fold overlap.
        let leadingHalf = CGRect(
            x: safeBounds.minX,
            y: safeBounds.minY,
            width: max(0, division.minX - safeBounds.minX),
            height: safeBounds.height
        )
        let trailingHalf = CGRect(
            x: division.maxX,
            y: safeBounds.minY,
            width: max(0, safeBounds.maxX - division.maxX),
            height: safeBounds.height
        )

        let chosenHalf = leadingHalf.width >= trailingHalf.width ? leadingHalf : trailingHalf
        let halfWidth = max(120, chosenHalf.width - horizontalMargin * 2)
        return FloatingControlPlacement(
            centerX: chosenHalf.midX,
            maxWidth: min(preferredMaxWidth, halfWidth),
            avoidsVerticalDivision: true
        )
    }

    /// Returns the active foreground `UIWindowScene`, preferring the key window's scene
    /// rather than an arbitrary `connectedScenes.first` on multi-scene iPhone Duo / iPad.
    @MainActor
    static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let activeWithKey = scenes.first(where: {
            $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow)
        }) {
            return activeWithKey
        }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
    }

    /// Returns the screen of the active foreground window scene (avoiding deprecated `UIScreen.main`).
    @MainActor
    static func activeDisplayScreen() -> UIScreen? {
        activeWindowScene()?.screen
    }
}

// MARK: - SwiftUI Vertical Bar & Reserved Region Helpers

/// Reads whether the current view sits beside a vertical bar on iPhone Duo (`iOS 27.1+`).
/// Always reports `false` on older OS versions or horizontal-bar configurations.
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

    var body: some View {
        content(toolbarVerticalEdge != nil)
    }
}
#endif

extension View {
    // Keep the availability check in ViewBuilder. ToolbarContentBuilder's
    // availability wrapper itself requires iOS 17.5, and these tabs launch on 17.0.
    @ViewBuilder
    func verticalBarActions<Actions: View>(visible: Bool, @ViewBuilder actions: () -> Actions) -> some View {
        if #available(iOS 27.1, *) {
            self.toolbar {
                if visible {
                    ToolbarItemGroup(placement: .topBarTrailing, content: actions)
                        .visibilityPriority(.high)
                }
            }
        } else {
            self
        }
    }
}
