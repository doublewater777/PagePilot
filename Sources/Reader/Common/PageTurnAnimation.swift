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
import WebKit

/// User-selectable page-turn animation style for paginated reading.
enum PageTurnAnimationStyle: String, CaseIterable, Identifiable {
    case curl, slide, fade, scroll

    static let defaultStyle: Self = .slide
    static let userDefaultsKey = "reader_page_turn_animation_style"

    var id: String { rawValue }

    static func savedPaginationStyle(_ raw: String?) -> Self {
        if raw == "none" { return .fade }
        guard let raw, let style = Self(rawValue: raw), style != .scroll else { return defaultStyle }
        return style
    }

    static var current: Self {
        savedPaginationStyle(UserDefaults.standard.string(forKey: userDefaultsKey))
    }

    var localizedTitle: String {
        switch self {
        case .curl: NSLocalizedString("reader_page_turn_curl", comment: "")
        case .slide: NSLocalizedString("reader_page_turn_slide", comment: "")
        case .fade: NSLocalizedString("reader_page_turn_fade", comment: "")
        case .scroll: NSLocalizedString("reader_prefs_scrolling", comment: "")
        }
    }

    var systemImage: String {
        switch self {
        case .curl: "book.pages"
        case .slide: "rectangle.portrait.and.arrow.right"
        case .fade: "sparkles"
        case .scroll: "arrow.up.and.down.text.horizontal"
        }
    }

    /// Respects Reduce Motion by gracefully degrading curl/slide to a calm fade.
    static func effectiveStyle(requested: PageTurnAnimationStyle, reduceMotion: Bool) -> PageTurnAnimationStyle {
        guard reduceMotion else { return requested }
        return (requested == .curl || requested == .slide) ? .fade : requested
    }
}

enum PageTurnDirection: Equatable {
    case forward, backward, left, right

    /// Visual forward/backward polarity used for paper-curl & slide direction.
    func isVisuallyForward(readingProgression: ReadingProgression) -> Bool {
        switch self {
        case .forward: true
        case .backward: false
        case .right: readingProgression != .rtl
        case .left: readingProgression == .rtl
        }
    }
}

/// Animates paginated navigation while Readium owns the live reading surface.
@MainActor
enum PageTurnAnimator {
    private static var turningNavigators = Set<ObjectIdentifier>()

    static func isTurning(navigator: VisualNavigator) -> Bool {
        turningNavigators.contains(ObjectIdentifier(navigator))
    }

    @discardableResult
    static func turn(
        navigator: VisualNavigator,
        direction: PageTurnDirection,
        style: PageTurnAnimationStyle = .current,
        drag: PageCurlDrag? = nil,
        reduceMotion: Bool? = nil,
        onCommit: (@MainActor (Bool) -> Void)? = nil
    ) async -> Bool {
        var didNotifyCommit = false
        @MainActor func notifyCommit(_ succeeded: Bool) {
            guard !didNotifyCommit else { return }
            didNotifyCommit = true
            onCommit?(succeeded)
        }

        let effective = PageTurnAnimationStyle.effectiveStyle(
            requested: style,
            reduceMotion: reduceMotion ?? UIAccessibility.isReduceMotionEnabled
        )
        let id = ObjectIdentifier(navigator)
        guard turningNavigators.insert(id).inserted else {
            notifyCommit(false)
            return false
        }
        defer { turningNavigators.remove(id) }

        guard !navigator.presentation.scroll, effective != .scroll,
              let host = navigator.view, host.window != nil, let parent = host.superview,
              host.bounds.width > 1, host.bounds.height > 1 else {
            let ok = await performGo(navigator: navigator, direction: direction, animated: false)
            notifyCommit(ok)
            return ok
        }

        let frame = host.convert(host.bounds, to: parent)
        let old = renderHostSnapshot(of: host, afterScreenUpdates: true)
        let cover = UIImageView(image: old)
        cover.frame = frame
        parent.insertSubview(cover, aboveSubview: host)
        defer { cover.removeFromSuperview() }

        let origin: Locator?
        if drag != nil {
            origin = await navigator.firstVisibleElementLocator() ?? navigator.currentLocation
            guard origin != nil else { notifyCommit(false); return false }
        } else {
            origin = nil
        }

        guard await performGo(navigator: navigator, direction: direction, animated: false) else {
            notifyCommit(false)
            return false
        }
        host.layoutIfNeeded()
        if drag == nil { notifyCommit(true) }

        let progression = navigator.presentation.readingProgression
        let forward = direction.isVisuallyForward(readingProgression: progression)

        if effective == .slide {
            let dx = forward ? -frame.width : frame.width
            let nextImage = await captureDestination(of: host, previousPage: old.cgImage)
            let clip = UIView(frame: frame)
            clip.clipsToBounds = true
            parent.insertSubview(clip, aboveSubview: host)
            defer { clip.removeFromSuperview() }
            let nextSnapshot = UIImageView(image: nextImage)
            nextSnapshot.frame = clip.bounds.offsetBy(dx: -dx, dy: 0)
            cover.frame = clip.bounds
            clip.addSubview(nextSnapshot)
            clip.addSubview(cover)
            await animate(duration: 0.18, options: [.curveEaseOut]) {
                cover.frame = clip.bounds.offsetBy(dx: dx, dy: 0)
                nextSnapshot.frame = clip.bounds
            }
            notifyCommit(true)
            return true
        }

        if effective == .fade {
            if let webView = activeWebView(in: host) { await flushWebViewPresentation(webView) }
            await animate(duration: 0.14) { cover.alpha = 0 }
            notifyCommit(true)
            return true
        }

        let next = await captureDestination(of: host, previousPage: old.cgImage)
        guard let oldPage = old.cgImage, let newPage = next.cgImage else {
            notifyCommit(true)
            return true
        }
        let resolvedPaper = sampledPaperColor(from: oldPage, fallback: paperColor(in: host))
        let paper = PaperCurlSurface(
            frame: cover.bounds, old: oldPage, new: newPage,
            forward: forward, rtl: progression == .rtl, paperColor: resolvedPaper
        )
        cover.addSubview(paper)
        paper.setFold(drag?.fraction ?? 0, tilt: drag?.tilt ?? 0.16)
        paper.draw()

        let commit = if let drag {
            await drag.track { paper.setFold($0, tilt: drag.tilt) }
        } else {
            true
        }
        await paper.settle(to: commit ? 1 : 0)
        if !commit, let origin {
            let finalOutcome = !(await navigator.go(to: origin, options: .init(animated: false)))
            notifyCommit(finalOutcome)
            return finalOutcome
        }
        notifyCommit(true)
        return true
    }

    private static func animate(duration: TimeInterval, options: UIView.AnimationOptions = [], _ animations: @escaping () -> Void) async {
        await withCheckedContinuation { continuation in
            UIView.animate(withDuration: duration, delay: 0, options: options, animations: animations) { _ in
                continuation.resume()
            }
        }
    }

    private static func renderHostSnapshot(
        of view: UIView,
        afterScreenUpdates: Bool,
        overlay: (() -> Void)? = nil
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(view.traitCollection.displayScale, 2)
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            paperColor(in: view).setFill()
            context.fill(view.bounds)
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: afterScreenUpdates)
            overlay?()
        }
    }

    /// Synchronizes out-of-process EPUB `WKWebView` presentation (`2x rAF` + `takeSnapshot`) before
    /// starting a curl/slide so destination content reveals immediately as the page turns.
    static func captureDestination(of host: UIView, previousPage: CGImage?) async -> UIImage {
        guard let webView = activeWebView(in: host) else { return renderHostSnapshot(of: host, afterScreenUpdates: true) }

        var latestImage: UIImage?
        for attempt in 0..<3 {
            host.layoutIfNeeded()
            let currentWebView = activeWebView(in: host) ?? webView
            await flushWebViewPresentation(currentWebView)

            let candidate = await takeWebViewSnapshot(currentWebView).map { snapshot in
                renderHostSnapshot(of: host, afterScreenUpdates: false) {
                    snapshot.draw(in: currentWebView.convert(currentWebView.bounds, to: host))
                }
            } ?? renderHostSnapshot(of: host, afterScreenUpdates: true)
            latestImage = candidate

            guard let previousPage, let candidateCG = candidate.cgImage,
                  imagesAppearVisuallyIdentical(previousPage, candidateCG) else {
                return candidate
            }
            if attempt < 2 { try? await Task.sleep(for: .milliseconds(25)) }
        }
        return latestImage ?? renderHostSnapshot(of: host, afterScreenUpdates: true)
    }

    private static func activeWebView(in root: UIView) -> WKWebView? {
        let hostArea = root.bounds.width * root.bounds.height
        guard hostArea > 1 else { return nil }
        var best: (view: WKWebView, area: CGFloat)?

        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let webView = view as? WKWebView {
                let hit = root.bounds.intersection(webView.convert(webView.bounds, to: root))
                let area = hit.isNull ? 0 : hit.width * hit.height
                if area > max(hostArea * 0.25, best?.area ?? 0) { best = (webView, area) }
                return
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        return best?.view
    }

    private static func flushWebViewPresentation(_ webView: WKWebView) async {
        for _ in 0..<10 where webView.isLoading { try? await Task.sleep(for: .milliseconds(15)) }
        let script = """
        return await new Promise(r => {
          let done = false; const fin = v => { if (!done) { done = true; r(v); } };
          setTimeout(() => fin(false), 80);
          requestAnimationFrame(() => requestAnimationFrame(() => fin(true)));
        });
        """
        _ = try? await webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page)
    }

    private static func takeWebViewSnapshot(_ webView: WKWebView) async -> UIImage? {
        guard webView.bounds.width > 1, webView.bounds.height > 1 else { return nil }
        let config = WKSnapshotConfiguration()
        config.rect = webView.bounds
        config.afterScreenUpdates = true
        config.snapshotWidth = NSNumber(value: Double(webView.bounds.width))
        return try? await webView.takeSnapshot(configuration: config)
    }

    /// Fast 32x48 grayscale grid comparison (<0.2ms) to detect stale WebKit destination frames.
    static func imagesAppearVisuallyIdentical(_ lhs: CGImage, _ rhs: CGImage) -> Bool {
        guard lhs.width == rhs.width, lhs.height == rhs.height, lhs.width >= 32, lhs.height >= 48 else { return false }
        let (cols, rows, space) = (32, 48, CGColorSpaceCreateDeviceGray())

        func sample(_ image: CGImage) -> [UInt8]? {
            let crop = CGRect(x: Double(image.width) * 0.06, y: Double(image.height) * 0.08,
                              width: Double(image.width) * 0.88, height: Double(image.height) * 0.84)
            guard let cropped = image.cropping(to: crop) else { return nil }
            var buf = [UInt8](repeating: 0, count: cols * rows)
            let ok = buf.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress,
                      let ctx = CGContext(data: base, width: cols, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: cols, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.interpolationQuality = .none
                ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: cols, height: rows))
                return true
            }
            return ok ? buf : nil
        }

        guard let a = sample(lhs), let b = sample(rhs) else { return false }
        var diff = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 10 {
            diff += 1
            if diff >= 8 { return false }
        }
        return true
    }

    /// Samples the rendered page corner margins so custom CSS/WebView themes always get the true paper color.
    static func sampledPaperColor(from image: CGImage, fallback: UIColor) -> UIColor {
        let (width, height) = (image.width, image.height)
        guard width >= 12, height >= 12 else { return fallback }
        let (insetX, insetY) = (min(12, max(2, width / 20)), min(12, max(2, height / 20)))
        let points = [(insetX, insetY), (width - 1 - insetX, insetY), (insetX, height - 1 - insetY), (width - 1 - insetX, height - 1 - insetY)]

        var pixel = [UInt8](repeating: 0, count: 4)
        var (rSum, gSum, bSum, count) = (0.0, 0.0, 0.0, 0.0)
        pixel.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(data: base, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            let bytes = raw.bindMemory(to: UInt8.self)
            let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            for (x, y) in points {
                guard let cropped = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { continue }
                ctx.clear(unitRect)
                ctx.draw(cropped, in: unitRect)
                if bytes[3] > 200 {
                    rSum += Double(bytes[0]) / 255.0
                    gSum += Double(bytes[1]) / 255.0
                    bSum += Double(bytes[2]) / 255.0
                    count += 1
                }
            }
        }
        guard count > 0 else { return fallback }
        return UIColor(red: rSum / count, green: gSum / count, blue: bSum / count, alpha: 1.0)
    }

    static func isPerceptuallyDark(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.299 * r + 0.587 * g + 0.114 * b) < 0.35
    }

    /// Configures `CIPageCurlTransition` with a matte dark-mode shading texture without white specular glare.
    static func configureDarkCurlFilter(
        _ filter: CIFilter & CIPageCurlTransition,
        front: CIImage,
        beneath: CIImage,
        paperColor: UIColor
    ) {
        filter.inputImage = front
        filter.targetImage = beneath
        filter.extent = front.extent
        let darkWash = CIImage(color: CIColor(color: paperColor.withAlphaComponent(0.95)))
        let blended = darkWash.composited(over: front).cropped(to: front.extent)
        let controls = CIFilter.colorControls()
        controls.inputImage = blended
        controls.brightness = -0.05
        controls.contrast = 0.85
        filter.backsideImage = (controls.outputImage ?? blended).cropped(to: front.extent)
        filter.shadingImage = makeDarkModeCurlShadingImage()
    }

    private static var cachedDarkShadingImage: CIImage?

    private static func makeDarkModeCurlShadingImage() -> CIImage {
        if let cached = cachedDarkShadingImage { return cached }
        let size = CGSize(width: 64, height: 64)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let uiImage = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let colors = [
                UIColor(white: 0.04, alpha: 0.55).cgColor,
                UIColor(white: 0.14, alpha: 0.22).cgColor,
                UIColor(white: 0.03, alpha: 0.65).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.45, 1.0]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
        }
        let ci = uiImage.cgImage.map { CIImage(cgImage: $0) }
            ?? CIImage(color: CIColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 0.35)).cropped(to: CGRect(origin: .zero, size: size))
        cachedDarkShadingImage = ci
        return ci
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

    private static func performGo(navigator: VisualNavigator, direction: PageTurnDirection, animated: Bool) async -> Bool {
        let options = NavigatorGoOptions(animated: animated)
        return switch direction {
        case .forward: await navigator.goForward(options: options)
        case .backward: await navigator.goBackward(options: options)
        case .left: await navigator.goLeft(options: options)
        case .right: await navigator.goRight(options: options)
        }
    }
}

/// Composites the turning sheet and its cast shadow over a stationary page.
@MainActor
private final class PaperCurlSurface: MTKView {
    private static let gpu = MTLCreateSystemDefaultDevice()
    private static let queue = gpu?.makeCommandQueue()
    private static let context = queue.map { CIContext(mtlCommandQueue: $0, options: [.cacheIntermediates: false]) } ?? CIContext()
    private let lightFilter: (CIFilter & CIPageCurlWithShadowTransition)?
    private let darkFilter: (CIFilter & CIPageCurlTransition)?
    private let isDarkPaper: Bool
    private let front: CIImage
    private let beneath: CIImage
    private let forward: Bool
    private let rtl: Bool
    private let fallback = CALayer()
    private var fraction = 0.0
    private var tilt = 0.16
    private var settling: (start: Double, end: Double, time: CFTimeInterval, duration: Double)?
    private var completion: CheckedContinuation<Void, Never>?
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    init(frame: CGRect, old: CGImage, new: CGImage, forward: Bool, rtl: Bool, paperColor: UIColor) {
        front = CIImage(cgImage: forward ? old : new)
        beneath = CIImage(cgImage: forward ? new : old)
        self.forward = forward
        self.rtl = rtl
        let darkPaper = PageTurnAnimator.isPerceptuallyDark(paperColor)
        self.isDarkPaper = darkPaper
        if darkPaper {
            let filter = CIFilter.pageCurlTransition()
            PageTurnAnimator.configureDarkCurlFilter(filter, front: front, beneath: beneath, paperColor: paperColor)
            darkFilter = filter
            lightFilter = nil
        } else {
            let filter = CIFilter.pageCurlWithShadowTransition()
            filter.inputImage = front
            filter.targetImage = beneath
            filter.extent = front.extent
            filter.shadowExtent = front.extent
            filter.backsideImage = CIImage(color: CIColor(color: paperColor.withAlphaComponent(0.87))).composited(over: front).cropped(to: front.extent)
            filter.shadowAmount = 0.48
            lightFilter = filter
            darkFilter = nil
        }
        super.init(frame: frame, device: Self.gpu)
        framebufferOnly = false
        autoResizeDrawable = false
        drawableSize = front.extent.size
        isPaused = true
        enableSetNeedsDisplay = true
        isUserInteractionEnabled = false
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
        settling = (fraction, end, CACurrentMediaTime(), max(0.12, 0.44 * abs(end - fraction)))
        await withCheckedContinuation { continuation in
            completion = continuation
            CADisplayLink(target: self, selector: #selector(step(_:))).add(to: .main, forMode: .common)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let segment = settling else { link.invalidate(); return }
        let t = min(1, max(0, (link.targetTimestamp - segment.time) / segment.duration))
        fraction = segment.start + (segment.end - segment.start) * (t * t * (3 - 2 * t))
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
        guard extent.width > 0, extent.height > 0 else { return }
        let width = Double(extent.width)
        let angle = Float(rtl ? tilt : .pi - tilt)
        let radius = Float(width * (0.035 + 0.065 * sin(.pi * time)))

        let curledOutput: CIImage?
        if isDarkPaper, let darkFilter {
            darkFilter.time = Float(time)
            darkFilter.angle = angle
            darkFilter.radius = radius
            curledOutput = darkFilter.outputImage
        } else if let lightFilter {
            lightFilter.time = Float(time)
            lightFilter.angle = angle
            lightFilter.radius = radius
            lightFilter.shadowSize = Float(width * 0.075)
            curledOutput = lightFilter.outputImage
        } else {
            curledOutput = nil
        }

        let image = time <= 0 ? front : time >= 1 ? beneath : curledOutput ?? front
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { canTurn() }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: pan.view)
        return abs(velocity.x) > abs(velocity.y) * 1.3
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        !(other is UIScreenEdgePanGestureRecognizer) && (other is UIPanGestureRecognizer || other is UISwipeGestureRecognizer)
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
            let commit = velocity > -300 && (advance > min(80, view.bounds.width * 0.2) || (advance > 12 && velocity > 450))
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

/// On iPhone Duo a column beside the page holds the clock and camera; taps there turn the page too.
final class PageTouchView: UIView, UIGestureRecognizerDelegate {
    weak var page: UIView?
    var onTapBesidePage: ((CGFloat) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard hit === self, let page else { return hit }
        let inPage = CGPoint(x: min(max(point.x - page.frame.minX, 1), page.bounds.width - 1), y: point.y - page.frame.minY)
        var view = page.hitTest(inPage, with: event)
        while let current = view, !(current is UIScrollView) { view = current.superview }
        return view ?? hit
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let page, touch.view?.isDescendant(of: page) == true else { return false }
        return !page.frame.contains(touch.location(in: self))
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        onTapBesidePage?(tap.location(in: page).x)
    }
}
