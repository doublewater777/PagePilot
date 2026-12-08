//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import MetalKit
import ReadiumNavigator
import struct ReadiumShared.Locator
import UIKit

/// User-selectable page-turn animation style for paginated reading.
enum PageTurnAnimationStyle: String, CaseIterable, Identifiable {
    case curl
    case slide
    case fade
    case scroll

    static let defaultStyle: Self = .slide
    static let userDefaultsKey = "reader_page_turn_animation_style"

    var id: String { rawValue }

    static func savedPaginationStyle(_ raw: String?) -> Self {
        // The former instant turn maps to the shortest paginated transition.
        if raw == "none" { return .fade }
        guard let raw, let style = Self(rawValue: raw), style != .scroll else { return defaultStyle }
        return style
    }

    static var current: Self {
        savedPaginationStyle(UserDefaults.standard.string(forKey: userDefaultsKey))
    }

    var localizedTitle: String {
        switch self {
        case .curl:
            return NSLocalizedString("reader_page_turn_curl", comment: "")
        case .slide:
            return NSLocalizedString("reader_page_turn_slide", comment: "")
        case .fade:
            return NSLocalizedString("reader_page_turn_fade", comment: "")
        case .scroll:
            return NSLocalizedString("reader_prefs_scrolling", comment: "")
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
        case .scroll:
            return "arrow.up.and.down.text.horizontal"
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
        case .fade, .scroll:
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

/// Animates paginated navigation while Readium owns the live reading surface.
@MainActor
enum PageTurnAnimator {
    private static var turningNavigators = Set<ObjectIdentifier>()

    @discardableResult
    static func turn(
        navigator: VisualNavigator,
        direction: PageTurnDirection,
        style: PageTurnAnimationStyle = .current,
        drag: PageCurlDrag? = nil,
        reduceMotion: Bool? = nil
    ) async -> Bool {
        let effective = PageTurnAnimationStyle.effectiveStyle(
            requested: style,
            reduceMotion: reduceMotion ?? UIAccessibility.isReduceMotionEnabled
        )

        let id = ObjectIdentifier(navigator)
        guard turningNavigators.insert(id).inserted else { return false }
        defer { turningNavigators.remove(id) }

        if navigator.presentation.scroll || effective == .scroll {
            return await performGo(navigator: navigator, direction: direction, animated: false)
        }

        // Slide mode uses Readium's native animated slide directly when available.
        if effective == .slide {
            return await performGo(navigator: navigator, direction: direction, animated: true)
        }

        guard let host = navigator.view, host.window != nil, let parent = host.superview,
              host.bounds.width > 1, host.bounds.height > 1 else {
            return await performGo(navigator: navigator, direction: direction, animated: false)
        }

        // Keep the captured page outside Readium so the destination capture never includes it.
        let frame = host.convert(host.bounds, to: parent)
        let old = capture(host)
        let cover = UIImageView(image: old)
        cover.frame = frame
        parent.insertSubview(cover, aboveSubview: host)
        defer { cover.removeFromSuperview() }

        let origin: Locator?
        if drag != nil {
            origin = await navigator.firstVisibleElementLocator() ?? navigator.currentLocation
            guard origin != nil else { return false }
        } else {
            origin = nil
        }
        guard await performGo(navigator: navigator, direction: direction, animated: false) else { return false }
        host.layoutIfNeeded()
        if effective == .fade {
            await withCheckedContinuation { continuation in
                UIView.animate(withDuration: 0.14, animations: { cover.alpha = 0 }) { _ in continuation.resume() }
            }
            return true
        }

        let progression = navigator.presentation.readingProgression
        let forward = direction.isVisuallyForward(readingProgression: progression)
        let next = capture(host)
        guard let oldPage = old.cgImage, let newPage = next.cgImage else { return true }
        let paper = PaperCurlSurface(frame: cover.bounds, old: oldPage, new: newPage, forward: forward,
                                    rtl: progression == .rtl, paperColor: paperColor(in: host))
        cover.addSubview(paper)
        let commit: Bool
        if let drag {
            commit = await drag.track { fraction in
                paper.setFold(fraction, tilt: drag.tilt)
            }
        } else {
            commit = true
        }
        await paper.settle(to: commit ? 1 : 0)
        if !commit, let origin {
            let restored = await navigator.go(to: origin, options: .init(animated: false))
            return !restored
        }
        return true
    }

    private static func capture(_ view: UIView) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(view.traitCollection.displayScale, 2)
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            paperColor(in: view).setFill()
            context.fill(view.bounds)
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
    }

    private static func paperColor(in view: UIView) -> UIColor {
        var candidate: UIView? = view
        while let current = candidate {
            if let color = current.backgroundColor?.resolvedColor(with: view.traitCollection),
               color.cgColor.alpha > 0.95 { return color }
            candidate = current.superview
        }
        return UIColor.systemBackground.resolvedColor(with: view.traitCollection)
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

/// Composites the turning sheet and its cast shadow over a stationary page.
/// Going backwards unwinds the previous sheet around the same binding.
@MainActor
private final class PaperCurlSurface: MTKView {
    private static let gpu = MTLCreateSystemDefaultDevice()
    private static let queue = gpu?.makeCommandQueue()
    private static let context = queue.map { CIContext(mtlCommandQueue: $0, options: [.cacheIntermediates: false]) } ?? CIContext()
    private let filter = CIFilter.pageCurlWithShadowTransition()
    private let front: CIImage
    private let beneath: CIImage
    private let forward: Bool
    private let rtl: Bool
    private let fallback = CALayer()
    private var fraction = 0.0
    private var tilt = 0.16
    private var settling: (start: Double, end: Double, time: CFTimeInterval, duration: Double)?
    private var completion: CheckedContinuation<Void, Never>?
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(frame: CGRect, old: CGImage, new: CGImage, forward: Bool, rtl: Bool, paperColor: UIColor) {
        front = CIImage(cgImage: forward ? old : new)
        beneath = CIImage(cgImage: forward ? new : old)
        self.forward = forward
        self.rtl = rtl
        super.init(frame: frame, device: Self.gpu)
        framebufferOnly = false
        autoResizeDrawable = false
        drawableSize = front.extent.size
        isPaused = true
        enableSetNeedsDisplay = true
        isUserInteractionEnabled = false
        filter.inputImage = front
        filter.targetImage = beneath
        filter.extent = front.extent
        filter.shadowExtent = front.extent
        let wash = CIImage(color: CIColor(color: paperColor.withAlphaComponent(0.87)))
        filter.backsideImage = wash.composited(over: front).cropped(to: front.extent)
        filter.shadowAmount = 0.48
        fallback.frame = bounds
        fallback.actions = ["contents": NSNull()]
        layer.addSublayer(fallback)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setFold(_ value: Double, tilt: Double) {
        self.tilt = tilt
        fraction = value
        setNeedsDisplay()
    }

    func settle(to end: Double) async {
        let duration = max(0.12, 0.44 * abs(end - fraction))
        settling = (fraction, end, CACurrentMediaTime(), duration)
        await withCheckedContinuation { continuation in
            completion = continuation
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let segment = settling else { link.invalidate(); return }
        let t = min(1, max(0, (link.targetTimestamp - segment.time) / segment.duration))
        let eased = t * t * (3 - 2 * t)
        fraction = segment.start + (segment.end - segment.start) * eased
        draw()
        if t >= 1 {
            link.invalidate()
            settling = nil
            completion?.resume()
            completion = nil
        }
    }

    override func draw(_ rect: CGRect) {
        let time = forward ? fraction : 1 - fraction
        let extent = front.extent
        filter.time = Float(time)
        filter.angle = Float(rtl ? tilt : .pi - tilt)
        let width = Double(extent.width)
        filter.radius = Float(width * (0.035 + 0.065 * sin(.pi * time)))
        filter.shadowSize = Float(width * 0.075)
        let image = time <= 0 ? front : time >= 1 ? beneath : filter.outputImage ?? front
        if let drawable = currentDrawable, let buffer = Self.queue?.makeCommandBuffer() {
            Self.context.render(image, to: drawable.texture, commandBuffer: buffer, bounds: extent, colorSpace: colorSpace)
            buffer.present(drawable)
            buffer.commit()
        } else {
            fallback.contents = Self.context.createCGImage(image, from: extent)
        }
    }
}

/// Keeps the latest drag state while Readium is loading the adjacent page.
@MainActor
final class PageCurlDrag {
    var tilt: Double = 0.16
    var fraction: Double = 0 { didSet { update?(fraction) } }
    private var update: ((Double) -> Void)?
    private var decision: Bool?
    private var waiter: CheckedContinuation<Bool, Never>?

    func track(_ update: @escaping (Double) -> Void) async -> Bool {
        update(fraction)
        if let decision { return decision }
        self.update = update
        return await withCheckedContinuation { waiter = $0 }
    }

    func finish(commit: Bool) {
        decision = commit
        update = nil
        waiter?.resume(returning: commit)
        waiter = nil
    }
}

/// Takes precedence over the navigator's paging pan only for custom transitions.
@MainActor
final class PageTurnPan: NSObject, UIGestureRecognizerDelegate {
    private let canTurn: () -> Bool
    private var curl: PageCurlDrag?
    private var anchorHeight: CGFloat = 0.5
    private var direction: PageTurnDirection = .right
    private let turn: (PageTurnDirection, PageCurlDrag?) -> Void

    init(view: UIView, canTurn: @escaping () -> Bool, turn: @escaping (PageTurnDirection, PageCurlDrag?) -> Void) {
        self.canTurn = canTurn
        self.turn = turn
        super.init()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        canTurn()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: pan.view)
        return abs(velocity.x) > abs(velocity.y) * 1.3
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        if other is UIScreenEdgePanGestureRecognizer { return false }
        return other is UIPanGestureRecognizer || other is UISwipeGestureRecognizer
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let view = pan.view else { return }
        let distance = pan.translation(in: view).x
        switch pan.state {
        case .began:
            direction = pan.velocity(in: view).x < 0 ? .right : .left
            if PageTurnAnimationStyle.current == .curl && !UIAccessibility.isReduceMotionEnabled {
                let drag = PageCurlDrag()
                anchorHeight = pan.location(in: view).y / max(1, view.bounds.height)
                drag.tilt = Double((anchorHeight - 0.5) * 0.65)
                curl = drag
                turn(direction, drag)
            }
        case .changed:
            let advance = direction == .right ? -distance : distance
            let lift = pan.translation(in: view).y / max(1, view.bounds.height)
            curl?.tilt = Double(max(-0.6, min(0.6, (anchorHeight - 0.5) * 0.65 - lift)))
            curl?.fraction = min(0.98, max(0, advance / max(1, view.bounds.width)))
        case .ended:
            let sign: CGFloat = direction == .right ? -1 : 1
            let advance = sign * distance
            let velocity = sign * pan.velocity(in: view).x
            let commit = velocity > -300 && (advance > min(80, view.bounds.width * 0.2)
                || (advance > 12 && velocity > 450))
            if let curl {
                curl.finish(commit: commit)
                self.curl = nil
            } else if commit {
                turn(direction, nil)
            }
        case .cancelled, .failed:
            curl?.finish(commit: false)
            curl = nil
        default:
            break
        }
    }
}
