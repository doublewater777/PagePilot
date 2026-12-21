//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ImageIO
import SwiftUI
import UIKit

/// Loads local cover images asynchronously and caches downsampled thumbnails in memory.
actor CoverImageLoader {
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.totalCostLimit = 32 * 1024 * 1024 }

    func load(url: URL, bookId: Int64, maxPixelSize: Int = 512) async -> UIImage? {
        let key = "\(bookId)-\(maxPixelSize)-\(url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: thumbnail)
        cache.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
        return image
    }

    func clearCache() { cache.removeAllObjects() }
}

// MARK: - Editorial Procedural Book Cover

enum GeneratedBookCover {
    struct Palette: Equatable {
        let top: UIColor
        let bottom: UIColor
        let accent: UIColor
        let text: UIColor
        let secondaryText: UIColor
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    static let palettes: [Palette] = [
        Palette(top: rgb(43, 62, 92), bottom: rgb(25, 38, 60), accent: rgb(196, 212, 238, 0.45), text: rgb(245, 247, 252), secondaryText: rgb(198, 210, 230, 0.85)),
        Palette(top: rgb(36, 87, 83), bottom: rgb(22, 56, 54), accent: rgb(185, 226, 219, 0.45), text: rgb(244, 250, 248), secondaryText: rgb(194, 223, 218, 0.85)),
        Palette(top: rgb(138, 66, 54), bottom: rgb(95, 42, 34), accent: rgb(242, 207, 188, 0.45), text: rgb(253, 247, 242), secondaryText: rgb(236, 205, 192, 0.85)),
        Palette(top: rgb(238, 229, 212), bottom: rgb(222, 210, 188), accent: rgb(112, 88, 62, 0.35), text: rgb(52, 41, 30), secondaryText: rgb(102, 84, 64, 0.9)),
        Palette(top: rgb(73, 89, 63), bottom: rgb(48, 60, 41), accent: rgb(210, 224, 196, 0.42), text: rgb(247, 249, 243), secondaryText: rgb(209, 220, 198, 0.85)),
        Palette(top: rgb(82, 56, 86), bottom: rgb(52, 34, 56), accent: rgb(222, 199, 227, 0.42), text: rgb(250, 246, 252), secondaryText: rgb(219, 198, 224, 0.85)),
        Palette(top: rgb(74, 58, 47), bottom: rgb(46, 35, 28), accent: rgb(230, 198, 146, 0.48), text: rgb(250, 245, 236), secondaryText: rgb(222, 203, 175, 0.85)),
        Palette(top: rgb(219, 228, 239), bottom: rgb(198, 212, 228), accent: rgb(52, 84, 124, 0.35), text: rgb(30, 45, 66), secondaryText: rgb(68, 89, 116, 0.9)),
    ]

    static func seed(for title: String) -> UInt64 {
        title.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    static func palette(for title: String) -> Palette {
        palettes[Int(seed(for: title) % UInt64(palettes.count))]
    }

    fileprivate static func cleanAuthor(_ author: String?) -> String? {
        let trimmed = author?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !trimmed.isEmpty && trimmed.lowercased() != "unknown" ? trimmed : nil
    }

    private static func drawText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor, lineBreak: NSLineBreakMode, lineHeight: CGFloat = 0) {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.lineBreakMode = lineBreak
        if lineHeight > 0 { style.lineHeightMultiple = lineHeight }
        (text as NSString).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style],
            context: nil
        )
    }

    static func renderImage(title: String, author: String? = nil, size: CGSize) -> UIImage {
        let safeSize = CGSize(width: max(60, size.width), height: max(90, size.height))
        let palette = palette(for: title)
        let renderer = UIGraphicsImageRenderer(size: safeSize, format: .preferred())

        return renderer.image { context in
            let cg = context.cgContext
            let rect = CGRect(origin: .zero, size: safeSize)

            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [palette.top.cgColor, palette.bottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: safeSize.width * 0.25, y: safeSize.height),
                                      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }

            let spineWidth = max(5, safeSize.width * 0.055)
            cg.setFillColor(UIColor.black.withAlphaComponent(0.16).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: spineWidth, height: safeSize.height))
            cg.setFillColor(UIColor.white.withAlphaComponent(0.18).cgColor)
            cg.fill(CGRect(x: spineWidth, y: 0, width: 1, height: safeSize.height))

            let marginX = max(8, safeSize.width * 0.075)
            let insetX = spineWidth + marginX
            let insetY = max(10, safeSize.height * 0.07)
            let frameRect = CGRect(x: insetX, y: insetY, width: max(20, safeSize.width - insetX - marginX), height: max(20, safeSize.height - insetY * 2))
            cg.setStrokeColor(palette.accent.cgColor)
            cg.setLineWidth(0.8)
            cg.stroke(frameRect)

            let pad = max(8, frameRect.width * 0.1)
            let ruleRect = CGRect(x: frameRect.minX + pad, y: frameRect.minY + pad + 2, width: min(22, frameRect.width * 0.26), height: 1.5)
            cg.setFillColor(palette.accent.cgColor)
            cg.fill(ruleRect)

            let titleSize = max(11, min(19, safeSize.width * 0.125))
            let baseFont = UIFont.systemFont(ofSize: titleSize, weight: .semibold)
            let titleFont = UIFont(descriptor: baseFont.fontDescriptor.withDesign(.serif) ?? baseFont.fontDescriptor, size: titleSize)
            drawText(
                title,
                in: CGRect(x: frameRect.minX + pad, y: ruleRect.maxY + max(8, safeSize.height * 0.055), width: frameRect.width - pad * 2, height: frameRect.height * 0.56),
                font: titleFont, color: palette.text, lineBreak: .byWordWrapping, lineHeight: 1.15
            )

            if let cleanAuthor = cleanAuthor(author) {
                let authorFont = UIFont.systemFont(ofSize: max(8.5, min(11.5, safeSize.width * 0.075)), weight: .medium)
                let authorHeight = authorFont.lineHeight * 1.4
                drawText(
                    cleanAuthor,
                    in: CGRect(x: frameRect.minX + pad, y: frameRect.maxY - pad - authorHeight, width: frameRect.width - pad * 2, height: authorHeight),
                    font: authorFont, color: palette.secondaryText, lineBreak: .byTruncatingTail
                )
            }

            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.08).cgColor)
            cg.setLineWidth(1)
            cg.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
        }
    }
}

struct GeneratedBookCoverView: View {
    let title: String
    var author: String? = nil
    var showsSpine = true

    private var palette: GeneratedBookCover.Palette { GeneratedBookCover.palette(for: title) }
    private var displayAuthor: String? { GeneratedBookCover.cleanAuthor(author) }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let spineWidth = showsSpine ? max(4, w * 0.055) : 0
            let frameInsetX = max(6, w * 0.075)
            let frameInsetY = max(7, proxy.size.height * 0.07)

            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(uiColor: palette.top), Color(uiColor: palette.bottom)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if showsSpine {
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.black.opacity(0.16)).frame(width: spineWidth)
                        Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1)
                        Spacer(minLength: 0)
                    }
                }
                if w < 58 {
                    let initial = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
                    ZStack {
                        Rectangle().stroke(Color(uiColor: palette.accent), lineWidth: 0.75)
                        Text(initial.isEmpty ? "P" : initial)
                            .font(.system(size: max(14, w * 0.36), weight: .semibold, design: .serif))
                            .foregroundStyle(Color(uiColor: palette.text))
                    }
                    .padding(.leading, spineWidth + max(4, w * 0.08))
                    .padding(.trailing, max(4, w * 0.08))
                    .padding(.vertical, max(5, proxy.size.height * 0.08))
                } else {
                    VStack(alignment: .leading, spacing: max(5, w * 0.06)) {
                        Rectangle().fill(Color(uiColor: palette.accent)).frame(width: min(22, w * 0.24), height: 1.5)
                        Text(title)
                            .font(.system(size: max(9, min(17, w * 0.118)), weight: .semibold, design: .serif))
                            .foregroundStyle(Color(uiColor: palette.text))
                            .lineLimit(4)
                            .minimumScaleFactor(0.75)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        if let displayAuthor {
                            Text(displayAuthor)
                                .font(.system(size: max(8, min(11, w * 0.085)), weight: .medium))
                                .foregroundStyle(Color(uiColor: palette.secondaryText))
                                .lineLimit(1)
                        }
                    }
                    .padding(max(7, w * 0.085))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(Rectangle().stroke(Color(uiColor: palette.accent), lineWidth: 0.8))
                    .padding(.leading, spineWidth + frameInsetX)
                    .padding(.trailing, frameInsetX)
                    .padding(.vertical, frameInsetY)
                }
            }
        }
    }
}
