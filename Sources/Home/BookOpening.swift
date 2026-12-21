//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import UIKit

/// A book leaves its place, its cover turns, and the page behind it grows into the reader.
/// Core Animation moves everything, so it stays smooth while the reader loads the book underneath.
@MainActor
final class BookOpening: UIView {
    private(set) static weak var current: BookOpening?

    private static let length = 0.78
    private let began = CACurrentMediaTime()
    private let blur = UIVisualEffectView(effect: nil)
    private let words: UIView
    private var hasReader = false
    private var isEnding = false

    init(cover picture: UIImage, title: String, author: String?, from start: CGRect, page: ReaderThemeAppearance, in window: UIWindow) {
        let column = min(window.bounds.width, 520)
        words = Self.words(title: title, author: author, ink: page.primaryTextColor, width: column)
        super.init(frame: window.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let full = bounds.size
        let width = min(full.width * 0.72, full.height / 3)
        let air = CGSize(width: width, height: width * 1.5)
        let hinge = CGPoint(x: (full.width - air.width) / 2 + air.width * 0.09, y: full.height * 0.45)
        let small = air.width / column

        let veil = UIView(frame: bounds)
        veil.backgroundColor = UIColor(red: 0.12, green: 0.065, blue: 0.025, alpha: 1)
        for backdrop in [blur, veil] {
            backdrop.frame = bounds
            backdrop.autoresizingMask = autoresizingMask
            addSubview(backdrop)
        }
        UIView.animate(withDuration: 0.4) { self.blur.effect = UIBlurEffect(style: .regular) }
        animate(veil, "opacity", [(0, 0), (0.4, 0.5), (Self.length, 0.5)])

        let book = UIView()
        book.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        book.bounds.size = air
        book.layer.sublayerTransform.m34 = -1 / (air.width * 4.2)
        addSubview(book)
        animate(book, "position", [(0, CGPoint(x: start.minX, y: start.midY)), (0.42, hinge), (Self.length, CGPoint(x: 0, y: full.height / 2))])
        animate(book, "transform.scale", [(0, start.width / air.width), (0.42, 1), (Self.length, 1)])

        let leaf = UIView()
        for view in [UIView(), leaf] {
            view.backgroundColor = page.backgroundColor
            view.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
            view.layer.position = CGPoint(x: 0, y: air.height / 2)
            book.addSubview(view)
            animate(view, "bounds.size", [(0, air), (0.42, air), (Self.length, full)])
            if view === leaf {
                view.clipsToBounds = true
                animate(view, "cornerRadius", [(0, 4), (0.42, 4), (Self.length, 0)])
            } else {
                view.layer.shadowOffset = CGSize(width: 0, height: 24)
                view.layer.shadowRadius = 30
                animate(view, "shadowOpacity", [(0, 0.2), (0.42, 0.5), (Self.length, 0)])
            }
        }

        let ribbon = Self.ribbon(CGSize(width: 17 * column / 402, height: 148 * column / 402))
        for (item, startPos, endPos) in [
            (words, CGPoint(x: air.width / 2, y: air.height * 0.335), CGPoint(x: full.width / 2, y: full.height * 0.335)),
            (ribbon, CGPoint(x: air.width * 0.84, y: 0), CGPoint(x: full.width / 2 + column * 0.34, y: 0)),
        ] {
            item.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
            leaf.addSubview(item)
            animate(item, "position", [(0, startPos), (0.42, startPos), (Self.length, endPos)])
            animate(item, "transform.scale", [(0, small), (0.42, small), (Self.length, 1)])
        }

        let shade = Self.gradient(air, [
            (UIColor(red: 0.24, green: 0.13, blue: 0.04, alpha: 0.5), 0),
            (UIColor(red: 0.24, green: 0.13, blue: 0.04, alpha: 0.14), 0.6),
            (.clear, 1),
        ])
        leaf.addSubview(shade)
        animate(shade, "opacity", [(0, 1), (0.14, 1), (0.48, 0), (Self.length, 0)])

        let cover = TurningCover(frame: CGRect(origin: .zero, size: air))
        cover.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        cover.layer.position = CGPoint(x: 0, y: air.height / 2)
        let inside = Self.gradient(air, [
            (UIColor(red: 0.85, green: 0.80, blue: 0.69, alpha: 1), 1),
            (UIColor(red: 0.94, green: 0.90, blue: 0.83, alpha: 1), 0.7),
        ])
        inside.layer.transform = CATransform3DMakeRotation(.pi, 0, 1, 0)
        for side in [UIImageView(image: picture), inside] {
            side.frame = cover.bounds
            side.layer.isDoubleSided = false
            cover.addSubview(side)
        }
        book.addSubview(cover)
        animate(cover, "transform.rotation.y", [(0, 0), (0.1, 0), (0.6, -165 * Double.pi / 180), (Self.length, -165 * Double.pi / 180)])
        animate(cover, "opacity", [(0, 1), (0.46, 1), (0.6, 0), (Self.length, 0)])

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = page.secondaryTextColor
        spinner.center = CGPoint(x: full.width / 2, y: full.height * 0.82)
        spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        spinner.alpha = 0
        spinner.startAnimating()
        addSubview(spinner)
        UIView.animate(withDuration: 0.3, delay: 1.5) { spinner.alpha = 1 }

        window.addSubview(self)
        Self.current = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func push(_ reader: UIViewController, in navigation: UINavigationController) {
        hasReader = true
        if let desk = window?.rootViewController?.view.snapshotView(afterScreenUpdates: false) {
            insertSubview(desk, at: 0)
        }
        navigation.pushViewController(reader, animated: false)
        let waiting = Task {
            await (reader as? EPUBViewController)?.firstPageIsDrawn()
            await (reader as? PDFViewController)?.firstPageIsDrawn()
            end()
        }
        Task {
            try? await Task.sleep(for: .seconds(8))
            waiting.cancel()
            end()
        }
    }

    func close() {
        guard !hasReader else { return }
        end()
    }

    private func end() {
        guard !isEnding else { return }
        isEnding = true
        let rest = hasReader ? max(0, began + Self.length - CACurrentMediaTime()) : 0
        UIView.animate(withDuration: 0.16, delay: rest) { self.words.alpha = 0 }
        UIView.animate(withDuration: 0.26, delay: rest + 0.1) { self.alpha = 0 } completion: { _ in
            self.removeFromSuperview()
        }
    }

    private func animate(_ view: UIView, _ key: String, _ steps: [(second: Double, value: Any)]) {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = steps.map(\.value)
        animation.keyTimes = steps.map { NSNumber(value: $0.second / Self.length) }
        animation.timingFunctions = steps.dropFirst().map { _ in CAMediaTimingFunction(controlPoints: 0.45, 0, 0.25, 1) }
        animation.duration = Self.length
        view.layer.add(animation, forKey: key)
        view.layer.setValue(steps.last?.value, forKeyPath: key)
    }

    private static func words(title: String, author: String?, ink: UIColor, width: CGFloat) -> UIView {
        let scale = width / 402
        func font(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size * scale, weight: weight)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 0) } ?? base
        }
        let container = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 0))
        func add(_ text: String, _ font: UIFont, at y: CGFloat) -> CGFloat {
            let label = UILabel()
            label.text = text
            label.font = font
            label.textColor = ink
            label.textAlignment = .center
            label.numberOfLines = 4
            let height = label.sizeThatFits(CGSize(width: width * 0.8, height: .greatestFiniteMagnitude)).height
            label.frame = CGRect(x: width * 0.1, y: y, width: width * 0.8, height: height)
            container.addSubview(label)
            return y + height
        }

        let box = CGSize(width: width * 0.8, height: .greatestFiniteMagnitude)
        let titleFont: UIFont = ([44, 36, 29, 23] as [CGFloat]).lazy.map { font($0, .heavy) }.first { candidate in
            let attrs = [NSAttributedString.Key.font: candidate]
            let height = (title as NSString).boundingRect(with: box, options: .usesLineFragmentOrigin, attributes: attrs, context: nil).height
            return height < candidate.lineHeight * 3.5 && title.split(separator: " ").allSatisfy { word in
                word.unicodeScalars.contains { $0.value > 0x2E7F } || (String(word) as NSString).size(withAttributes: attrs).width <= box.width
            }
        } ?? font(23, .heavy)

        let y = add(title, titleFont, at: 0)
        container.bounds.origin.y = (y - titleFont.lineHeight) / 2
        if let author {
            let line = UIView(frame: CGRect(x: (width - 34 * scale) / 2, y: y + 20 * scale, width: 34 * scale, height: 1))
            line.backgroundColor = ink.withAlphaComponent(0.4)
            container.addSubview(line)
            _ = add(author, font(19, .regular), at: y + 41 * scale)
        }
        return container
    }

    private static func ribbon(_ size: CGSize) -> UIView {
        let teal = UIColor(red: 0.114, green: 0.353, blue: 0.361, alpha: 1)
        let view = gradient(size, [(teal, 0), (UIColor(red: 0.184, green: 0.49, blue: 0.486, alpha: 1), 0.45), (teal, 1)])
        let path = UIBezierPath()
        path.move(to: .zero)
        for point in [
            CGPoint(x: size.width, y: 0),
            CGPoint(x: size.width, y: size.height),
            CGPoint(x: size.width / 2, y: size.height - size.width * 0.55),
            CGPoint(x: 0, y: size.height),
        ] {
            path.addLine(to: point)
        }
        path.close()
        let mask = CAShapeLayer()
        mask.path = path.cgPath
        view.layer.mask = mask
        return view
    }

    private static func gradient(_ size: CGSize, _ stops: [(color: UIColor, location: Double)]) -> UIView {
        let view = UIView(frame: CGRect(origin: .zero, size: size))
        let layer = CAGradientLayer()
        layer.frame = view.bounds
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        let sorted = stops.sorted { $0.location < $1.location }
        layer.colors = sorted.map(\.color.cgColor)
        layer.locations = sorted.map { NSNumber(value: $0.location) }
        view.layer.addSublayer(layer)
        return view
    }
}

private final class TurningCover: UIView {
    override class var layerClass: AnyClass { CATransformLayer.self }
}
