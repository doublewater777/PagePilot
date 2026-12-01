//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumNavigator
import UIKit

/// User-selectable page-turn animation style for paginated reading.
enum PageTurnAnimationStyle: String, CaseIterable, Identifiable {
    case curl
    case slide
    case fade
    case none

    static let userDefaultsKey = "reader_page_turn_animation_style"

    var id: String { rawValue }

    static var current: PageTurnAnimationStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
                  let style = PageTurnAnimationStyle(rawValue: raw) else {
                return .curl
            }
            return style
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey)
        }
    }

    var localizedTitle: String {
        switch self {
        case .curl:
            return NSLocalizedString("reader_page_turn_curl", comment: "")
        case .slide:
            return NSLocalizedString("reader_page_turn_slide", comment: "")
        case .fade:
            return NSLocalizedString("reader_page_turn_fade", comment: "")
        case .none:
            return NSLocalizedString("reader_page_turn_none", comment: "")
        }
    }

    var systemImage: String {
        switch self {
        case .curl:
            return "book.pages"
        case .slide:
            return "rectangle.portrait.and.arrow.right"
        case .fade:
            return "sparkles"
        case .none:
            return "bolt"
        }
    }

    /// Respects Reduce Motion by gracefully degrading curl/slide to a calm fade.
    static func effectiveStyle(
        requested: PageTurnAnimationStyle,
        reduceMotion: Bool
    ) -> PageTurnAnimationStyle {
        guard reduceMotion else { return requested }
        switch requested {
        case .curl, .slide:
            return .fade
        case .fade, .none:
            return requested
        }
    }
}

enum PageTurnDirection: Equatable {
    case forward
    case backward
    case left
    case right

    /// Visual forward/backward polarity used for paper-curl & slide direction.
    func isVisuallyForward(readingProgression: ReadingProgression) -> Bool {
        switch self {
        case .forward:
            return true
        case .backward:
            return false
        case .right:
            return readingProgression != .rtl
        case .left:
            return readingProgression == .rtl
        }
    }
}

/// Runs hardware-accelerated paper curl, slide, fade, or instant page turns on any `VisualNavigator`.
@MainActor
enum PageTurnAnimator {
    private static var isAnimating = false

    @discardableResult
    static func turn(
        navigator: VisualNavigator,
        direction: PageTurnDirection,
        style: PageTurnAnimationStyle = .current,
        reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled
    ) async -> Bool {
        let effective = PageTurnAnimationStyle.effectiveStyle(
            requested: style,
            reduceMotion: reduceMotion
        )

        // Scroll mode or instant mode delegates straight to Readium without snapshot overlays.
        if navigator.presentation.scroll || effective == .none {
            return await performGo(navigator: navigator, direction: direction, animated: false)
        }

        // Slide mode uses Readium's native animated slide directly when available.
        if effective == .slide {
            return await performGo(navigator: navigator, direction: direction, animated: true)
        }

        guard !isAnimating,
              let hostView = navigator.view,
              hostView.window != nil,
              hostView.bounds.width > 1,
              hostView.bounds.height > 1,
              let snapshot = hostView.snapshotView(afterScreenUpdates: false) else {
            return await performGo(navigator: navigator, direction: direction, animated: effective != .none)
        }

        isAnimating = true
        defer { isAnimating = false }

        let container = UIView(frame: hostView.bounds)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        snapshot.frame = container.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(snapshot)
        hostView.addSubview(container)

        let turned = await performGo(navigator: navigator, direction: direction, animated: false)
        guard turned else {
            container.removeFromSuperview()
            return false
        }

        // Allow WKWebView / PDFView one frame to composite the destination page beneath the snapshot.
        try? await Task.sleep(nanoseconds: 24_000_000)

        let isForward = direction.isVisuallyForward(readingProgression: navigator.presentation.readingProgression)

        switch effective {
        case .curl:
            let options: UIView.AnimationOptions = [
                isForward ? .transitionCurlUp : .transitionCurlDown,
                .curveEaseInOut,
                .allowUserInteraction,
            ]
            await withCheckedContinuation { continuation in
                UIView.transition(
                    with: container,
                    duration: 0.42,
                    options: options,
                    animations: {
                        snapshot.removeFromSuperview()
                    },
                    completion: { _ in
                        container.removeFromSuperview()
                        continuation.resume()
                    }
                )
            }
        case .fade:
            await withCheckedContinuation { continuation in
                UIView.animate(
                    withDuration: 0.22,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction],
                    animations: {
                        snapshot.alpha = 0
                    },
                    completion: { _ in
                        container.removeFromSuperview()
                        continuation.resume()
                    }
                )
            }
        case .slide, .none:
            container.removeFromSuperview()
        }

        return true
    }

    private static func performGo(
        navigator: VisualNavigator,
        direction: PageTurnDirection,
        animated: Bool
    ) async -> Bool {
        let options = NavigatorGoOptions(animated: animated)
        switch direction {
        case .forward:
            return await navigator.goForward(options: options)
        case .backward:
            return await navigator.goBackward(options: options)
        case .left:
            return await navigator.goLeft(options: options)
        case .right:
            return await navigator.goRight(options: options)
        }
    }
}
