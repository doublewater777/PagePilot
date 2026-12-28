//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

struct PaintedLayout {
    let size: CGSize
    var insets: EdgeInsets
    let isWide: Bool
    var windowButtons: CGFloat = 0

    private var isBig: Bool { size.width >= (isWide ? 1000 : 600) }
    var textFont: Font { isBig ? .title3 : .body }
    var titleScale: CGFloat { isBig ? 1.3 : isWide && size.width < 700 ? 0.82 : 1 }
    var paintingWidth: CGFloat {
        isWide ? size.width * (size.width >= 1000 ? 0.62 : size.width < 720 ? 0.46 : 0.5) : size.width + insets.trailing
    }
    var headerBottom: CGFloat { insets.top + 54 }
    var headerMargin: CGFloat { size.width >= 730 ? 28 : 20 }
    var wholeWidth: PaintedLayout {
        var layout = self
        layout.insets.trailing = 0
        return layout
    }
    var pageWidth: CGFloat { min(760, size.width - (isWide ? paintingWidth : insets.leading) - insets.trailing - 48) }
    var paperHeight: CGFloat { max(0, size.height - headerBottom - max(insets.bottom, 12) - 22) }

    func paintingHeight(_ share: CGFloat, _ typeSize: DynamicTypeSize, isSearching: Bool = false) -> ClosedRange<CGFloat> {
        let height = isSearching ? headerBottom + 36
            : min(size.width * 1.5, size.height * (typeSize.isAccessibilitySize ? 0.4 : size.height < 700 ? min(share, 0.52) : share))
        return height...height
    }
}

struct PaintedReader<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: (PaintedLayout) -> Content

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let size = CGSize(width: proxy.size.width + insets.leading + insets.trailing,
                              height: proxy.size.height + insets.top + insets.bottom)
            let isWide = size.width > size.height && size.width >= (typeSize.isAccessibilitySize ? 700 : 600)
            content(PaintedLayout(size: size, insets: insets, isWide: isWide, windowButtons: windowButtons(proxy)))
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()
        }
        .background(AppColors.paper.ignoresSafeArea())
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private func windowButtons(_ proxy: GeometryProxy) -> CGFloat {
        guard #available(iOS 26, *) else { return 0 }
        let corners = proxy.containerCornerInsets
        return corners.topLeading.width > corners.topTrailing.width ? corners.topLeading.width : 0
    }
}

struct PaintedPage<Art: View, Words: View, Controls: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let layout: PaintedLayout
    @ViewBuilder let art: Art
    @ViewBuilder let words: Words
    @ViewBuilder let controls: Controls

    var body: some View {
        let stack = layout.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        stack {
            art
                .frame(width: layout.isWide ? layout.paintingWidth : nil)
                .frame(minHeight: layout.isWide ? nil : max(layout.size.height * (typeSize.isAccessibilitySize ? 0.24 : 0.36), layout.insets.top + 80))
            VStack(spacing: 0) {
                if layout.isWide { Spacer(minLength: layout.insets.top + 64) }
                words.padding(.horizontal, 4).layoutPriority(1)
                controls.fixedSize(horizontal: false, vertical: true)
                if layout.isWide { Spacer(minLength: max(layout.insets.bottom, 16)) }
            }
            .multilineTextAlignment(.center)
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .padding(.horizontal, 24)
            .frame(maxWidth: 528)
            .padding(.leading, layout.isWide ? 0 : layout.insets.leading)
            .padding(.trailing, layout.insets.trailing)
            .frame(maxWidth: .infinity)
            .layoutPriority(1)
        }
    }
}

struct Painting: View {
    let name: String
    let focus: UnitPoint

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height)
            Image(decorative: name)
                .resizable()
                .frame(width: side, height: side)
                .overlay(alignment: .topLeading) {
                    BlindPaintingScreenOverlay(paintingName: name, side: side)
                }
                .offset(x: (proxy.size.width - side) * focus.x, y: (proxy.size.height - side) * focus.y)
        }
        .clipped()
    }
}

struct PaintedScene<Things: View>: View {
    let name: String
    var scale: CGFloat = 1
    var point = UnitPoint.center
    var spot = UnitPoint.center
    @ViewBuilder let things: (CGFloat) -> Things

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height * scale)
            Image(decorative: name)
                .resizable()
                .frame(width: side, height: side)
                .overlay(alignment: .topLeading) {
                    BlindPaintingScreenOverlay(paintingName: name, side: side)
                }
                .overlay(alignment: .topLeading) { things(side) }
                .offset(x: offset(side, in: proxy.size.width, point.x, spot.x),
                        y: offset(side, in: proxy.size.height, point.y, spot.y))
        }
        .clipped()
    }

    private func offset(_ side: CGFloat, in length: CGFloat, _ point: CGFloat, _ spot: CGFloat) -> CGFloat {
        min(0, max(length - side, length * spot - side * point))
    }
}

/// Renders a crisp, perspective-aligned darkroom OLED cue inside the painted Watch/iPhone glass:
/// a warm-ivory right chevron (`>`) for next page and a downward motion-trail swipe arrow for previous page.
private struct BlindPaintingScreenOverlay: View {
    enum Surface {
        case watch, watchPad, phone

        init?(paintingName: String) {
            switch paintingName {
            case "TourTurnWatchBlind": self = .watch
            case "TourTurnWatchPadBlind": self = .watchPad
            case "TourTurnPhoneBlind": self = .phone
            default: return nil
            }
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let paintingName: String
    let side: CGFloat

    private let warmIvory = Color(red: 0.95, green: 0.91, blue: 0.84)
    private let warmAmber = Color(red: 0.87, green: 0.70, blue: 0.48)

    var body: some View {
        if let surface = Surface(paintingName: paintingName), side > 0 {
            Group {
                if reduceMotion {
                    content(for: surface, phase: 0.55)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let period = 2.4
                        let t = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: period) / period
                        content(for: surface, phase: t)
                    }
                }
            }
            .frame(width: side, height: side, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func content(for surface: Surface, phase: Double) -> some View {
        switch surface {
        case .watch:
            watchScreen(cx: 0.488, cy: 0.574, widthRatio: 0.162, heightRatio: 0.160, angle: -4.3, phase: phase)
        case .watchPad:
            watchScreen(cx: 0.491, cy: 0.492, widthRatio: 0.166, heightRatio: 0.164, angle: -5.3, phase: phase)
        case .phone:
            phoneScreen(phase: phase)
        }
    }

    private func watchScreen(
        cx: CGFloat,
        cy: CGFloat,
        widthRatio: CGFloat,
        heightRatio: CGFloat,
        angle: Double,
        phase: Double
    ) -> some View {
        let boxW = side * widthRatio
        let boxH = side * heightRatio
        return VStack(spacing: 0) {
            Spacer(minLength: 0)

            nextChevron(size: side * 0.044, stroke: max(1.6, side * 0.0050))
                .padding(.top, side * 0.004)

            Spacer(minLength: side * 0.012)

            swipeDownMotionArrow(
                width: side * 0.036,
                height: side * 0.056,
                stroke: max(1.3, side * 0.0038),
                phase: phase
            )

            Spacer(minLength: 0)
        }
        .frame(width: boxW, height: boxH)
        .rotationEffect(.degrees(angle))
        .position(x: side * cx, y: side * cy)
    }

    private func phoneScreen(phase: Double) -> some View {
        ZStack {
            // Upper OLED zone cleanly above the tapping thumb
            nextChevron(size: side * 0.042, stroke: max(1.6, side * 0.0048))
                .position(x: side * 0.487, y: side * 0.568)

            // Lower OLED zone cleanly below the tapping thumb
            swipeDownMotionArrow(
                width: side * 0.032,
                height: side * 0.048,
                stroke: max(1.25, side * 0.0036),
                phase: phase
            )
            .position(x: side * 0.488, y: side * 0.741)
        }
    }

    private func nextChevron(size: CGFloat, stroke: CGFloat) -> some View {
        ZStack {
            RightChevronShape()
                .stroke(warmIvory.opacity(0.22), style: StrokeStyle(lineWidth: stroke * 2.1, lineCap: .round, lineJoin: .round))
                .blur(radius: stroke * 1.1)

            RightChevronShape()
                .stroke(warmIvory.opacity(0.95), style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size * 0.56, height: size)
    }

    private func swipeDownMotionArrow(width: CGFloat, height: CGFloat, stroke: CGFloat, phase: Double) -> some View {
        // Smooth eased downward glide in [0, 1] with a brief rest between loops
        let active = min(max((phase - 0.12) / 0.68, 0), 1)
        let eased = active * active * (3 - 2 * active)
        let travel = CGFloat(eased - 0.5) * height * 0.16
        let trailPulse = 0.72 + 0.28 * sin(active * .pi)
        let headPulse = 0.78 + 0.22 * sin(active * .pi)
        let chevronH = width * 0.46

        return ZStack {
            // Soft fading downward swipe trail (comet streak)
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            warmAmber.opacity(0.0),
                            warmAmber.opacity(0.26 * trailPulse),
                            warmAmber.opacity(0.84 * trailPulse)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: stroke * 0.92, height: height * 0.66)
                .offset(y: -height * 0.14 + travel * 0.75)

            // Faint trailing echo chevron conveying downward velocity even in still frames
            DownChevronShape()
                .stroke(
                    warmAmber.opacity(0.28 * trailPulse),
                    style: StrokeStyle(lineWidth: stroke * 0.85, lineCap: .round, lineJoin: .round)
                )
                .frame(width: width * 0.76, height: chevronH * 0.76)
                .offset(y: -height * 0.04 + travel * 0.55)

            // Primary crisp downward arrowhead with soft warm OLED halo
            DownChevronShape()
                .stroke(
                    warmAmber.opacity(0.24 * headPulse),
                    style: StrokeStyle(lineWidth: stroke * 2.0, lineCap: .round, lineJoin: .round)
                )
                .blur(radius: stroke * 1.0)
                .frame(width: width, height: chevronH)
                .offset(y: height * 0.24 + travel)

            DownChevronShape()
                .stroke(
                    warmAmber.opacity(0.92 * headPulse),
                    style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round)
                )
                .frame(width: width, height: chevronH)
                .offset(y: height * 0.24 + travel)
        }
        .frame(width: width, height: height)
    }
}

private struct RightChevronShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
    }
}

private struct DownChevronShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

struct PaintedTab<Art: View, Actions: View, Page: View>: View {
    @Environment(\.paintingUnderClock) private var paintingUnderClock
    @State private var isPaperUnderClock = false
    let layout: PaintedLayout
    let title: LocalizedStringKey?
    let artHeight: ClosedRange<CGFloat>
    var overlap: CGFloat = 0
    @ViewBuilder let art: Art
    @ViewBuilder let actions: Actions
    @ViewBuilder let page: Page

    var body: some View {
        Group {
            if layout.isWide {
                HStack(spacing: 0) {
                    art.frame(width: layout.paintingWidth)
                    VStack(spacing: 0) {
                        HStack(spacing: 2) { actions }
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .trailing)
                            .padding(.trailing, layout.headerMargin)
                            .padding(.top, layout.insets.top + 8)
                        ScrollView(showsIndicators: false) { sheet.padding(.top, 10) }
                            .scrollDismissesKeyboard(.interactively)
                            .clearTopEdge()
                            .overlay(alignment: .bottom) { bottomTabFeather }
                    }
                    .padding(.trailing, layout.insets.trailing)
                }
                .overlay(alignment: .topLeading) {
                    if let title {
                        PaintedTitle(title).paintedHeaderPlace(layout)
                            .frame(width: layout.paintingWidth * 0.86, alignment: .leading)
                    }
                }
            } else {
                ScrollView(showsIndicators: false) {
                    PaintingOverPage(screen: layout.size.height, limits: artHeight, overlap: overlap) {
                        art
                            .overWords(layout)
                            .onGeometryChange(for: Bool.self) { [clock = layout.insets.top] proxy in
                                proxy.frame(in: .scrollView).maxY - proxy.size.height * 0.2 < clock
                            } action: { isPaperUnderClock = $0 }
                            .visualEffect { painting, proxy in
                                let pull = max(0, proxy.frame(in: .scrollView).minY)
                                return painting.scaleEffect(1 + pull / max(1, proxy.size.height), anchor: .bottom)
                            }
                            .overlay(alignment: .top) {
                                HStack(spacing: 2) {
                                    if let title {
                                        PaintedTitle(title)
                                        Spacer(minLength: 6)
                                    }
                                    actions
                                }
                                .paintedHeaderPlace(layout)
                            }
                        sheet
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .clearTopEdge()
                .overlay(alignment: .top) {
                    LinearGradient(stops: [.init(color: AppColors.paper, location: 0.6), .init(color: AppColors.paper.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: layout.insets.top + 20)
                        .opacity(isPaperUnderClock ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: isPaperUnderClock)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) { bottomTabFeather }
                .onChange(of: isPaperUnderClock, initial: true) { paintingUnderClock(!isPaperUnderClock) }
            }
        }
        .buttonStyle(PremiumButtonStyle())
    }

    @ViewBuilder
    private var bottomTabFeather: some View {
        if #unavailable(iOS 26), layout.insets.bottom >= 44 {
            LinearGradient(
                stops: [
                    .init(color: AppColors.paper.opacity(0), location: 0),
                    .init(color: AppColors.paper.opacity(0.92), location: 0.42),
                    .init(color: AppColors.paper, location: 0.72),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: layout.insets.bottom + 18)
            .allowsHitTesting(false)
        }
    }

    private var sheet: some View {
        page
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .padding(.leading, layout.isWide ? 0 : layout.insets.leading)
            .padding(.trailing, layout.isWide ? 0 : layout.insets.trailing)
            .padding(.bottom, max(layout.insets.bottom, 12) + 12)
    }
}

private struct PaintingOverPage: Layout {
    let screen: CGFloat
    let limits: ClosedRange<CGFloat>
    let overlap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let h = heights(width, subviews)
        return CGSize(width: width, height: h.painting + h.page - overlap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let h = heights(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, proposal: .init(width: bounds.width, height: h.painting))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + h.painting - overlap),
                          proposal: .init(width: bounds.width, height: h.page))
    }

    private func heights(_ width: CGFloat, _ subviews: Subviews) -> (painting: CGFloat, page: CGFloat) {
        let page = subviews[1].sizeThatFits(.init(width: width, height: nil)).height
        return (min(max(screen - page + overlap, limits.lowerBound), limits.upperBound), page)
    }
}

struct PaintedTitle: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34
    private let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.serifTitle(size: size))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PaintedHeading: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 22
    private let key: String

    init(_ key: String) { self.key = key }

    var body: some View {
        Text(NSLocalizedString(key, comment: "").kerningCommas(-0.3 * size))
            .font(.serifTitle(size: size))
            .foregroundStyle(AppColors.primaryText)
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct HeadingIcon: View {
    let name: String
    var isOn = false

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(isOn ? AppColors.accentBlue : AppColors.secondaryText)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

struct QuotaPill: View {
    let count: Int
    let limit: Int
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text("\(count)/\(limit)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(count >= limit ? AppColors.accentBlue : AppColors.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(AppColors.progressTrack, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(label)
    }
}

struct PaintedSearchField: View {
    @Environment(\.colorScheme) private var colorScheme
    let prompt: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AppColors.secondaryText)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("clear_button"))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty ? 14 : 2)
        .frame(minHeight: 48)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
    }
}

struct RoundIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    let name: String
    let onPainting: Bool

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(onPainting ? .white : AppColors.primaryText)
            .frame(width: 36, height: 36)
            .background(onPainting ? Color.paintedGlass : AppColors.cardBackground, in: Circle())
            .overlay(Circle().stroke(Color.paintedRim(onPainting, colorScheme), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(onPainting || colorScheme == .dark ? 0 : 0.035), radius: 6, y: 2)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

extension Color {
    static let paintedGlass = Color(red: 0.08, green: 0.07, blue: 0.06).opacity(0.34)

    static func paintedRim(_ onPainting: Bool, _ scheme: ColorScheme) -> Color {
        onPainting ? .white.opacity(0.28) : .primary.opacity(scheme == .dark ? 0.10 : 0.06)
    }
}

private struct PaintedEdges: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let isWide: Bool
    let fade: CGFloat
    let dusk: (CGFloat, CGFloat, CGFloat)

    func body(content: Content) -> some View {
        let axis: (start: UnitPoint, end: UnitPoint) = isWide ? (.leading, .trailing) : (.top, .bottom)
        let shade = Color(red: 0.09, green: 0.05, blue: 0.02)
        content
            .overlay {
                if colorScheme == .dark {
                    LinearGradient(stops: [
                        .init(color: Color(white: 0.8), location: dusk.0),
                        .init(color: Color(red: 0.49, green: 0.41, blue: 0.33), location: dusk.1),
                        .init(color: Color(red: 0.09, green: 0.06, blue: 0.04), location: dusk.2),
                        .init(color: AppColors.paper, location: 1),
                    ], startPoint: axis.start, endPoint: axis.end)
                    .blendMode(.multiply)
                    .allowsHitTesting(false)
                    if isWide {
                        LinearGradient(colors: [.white, Color(red: 0.68, green: 0.6, blue: 0.52)],
                                       startPoint: UnitPoint(x: 0.5, y: 0.55), endPoint: .bottom)
                            .blendMode(.multiply)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(stops: [
                    .init(color: shade.opacity(isWide ? 0.9 : 0.62), location: isWide ? 0.16 : 0),
                    .init(color: shade.opacity(0.3), location: 0.55),
                    .init(color: shade.opacity(0), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .frame(height: 150)
                .allowsHitTesting(false)
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: fade), .init(color: .clear, location: 1)],
                               startPoint: axis.start, endPoint: axis.end)
            }
    }
}

private struct PaperSlip: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colorScheme == .dark ? AppColors.cardBackground : Color(red: 1, green: 0.99, blue: 0.97), in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.primary.opacity(colorScheme == .dark ? 0.1 : 0), lineWidth: 0.75))
            .shadow(color: Color(red: 0.31, green: 0.21, blue: 0.08).opacity(colorScheme == .dark ? 0 : 0.11), radius: 8, y: 4)
    }
}

extension View {
    func paperSlip() -> some View { modifier(PaperSlip()) }

    func paintedEdges(_ layout: PaintedLayout, fade: CGFloat = 0.78, dusk: (CGFloat, CGFloat, CGFloat)? = nil) -> some View {
        modifier(PaintedEdges(isWide: layout.isWide, fade: fade,
                              dusk: dusk ?? (layout.isWide ? (0.52, 0.76, 0.92) : (0.46, 0.68, 0.88))))
    }

    func overWords(_ layout: PaintedLayout) -> some View {
        padding(.leading, layout.isWide ? 0 : layout.size.width - layout.paintingWidth)
    }

    @ViewBuilder
    func clearTopEdge() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectHidden(for: .top) } else { self }
    }

    func inMiddleOfPaper(_ layout: PaintedLayout) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: layout.isWide ? layout.paperHeight : nil)
    }

    @ViewBuilder
    func besideWindowButtons() -> some View {
        if #available(iOS 26, *) {
            padding(.leading, 8).containerCornerOffset(.leading, sizeToFit: true).padding(.leading, -8)
        } else {
            self
        }
    }

    func paintedHeaderPlace(_ layout: PaintedLayout) -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.top, layout.insets.top + 8)
            .padding(.leading, max(layout.insets.leading + layout.headerMargin, layout.windowButtons + 8))
            .padding(.trailing, layout.insets.trailing + layout.headerMargin)
    }
}

struct PaintedWords<Detail: View>: View {
    @ScaledMetric(relativeTo: .largeTitle) private var baseSize: CGFloat = 34
    let title: String
    let layout: PaintedLayout
    var isBook = false
    @ViewBuilder let detail: Detail

    var body: some View {
        let words = VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                ForEach([1, 0.94, 0.88], id: \.self) { scale in
                    Text(title.kerningCommas(commaKern(scale))).font(titleFont(scale))
                }
                EvenText(text: title, commaKern: commaKern(1)).font(titleFont(isBook ? 0.82 : 1))
            }
            .foregroundStyle(AppColors.primaryText)
            .accessibilityAddTraits(.isHeader)
            detail
        }
        .frame(maxWidth: .infinity)
        ViewThatFits(in: .vertical) {
            words
            ScrollView { words }
        }
    }

    private func titleSize(_ scale: CGFloat) -> CGFloat { min(baseSize, 40) * layout.titleScale * scale }
    private func titleFont(_ scale: CGFloat) -> Font {
        isBook ? .system(size: titleSize(scale), weight: .bold, design: .serif) : .serifTitle(size: titleSize(scale), weight: .black)
    }
    private func commaKern(_ scale: CGFloat) -> CGFloat { -0.3 * titleSize(scale) }
}

struct PaintedText: View {
    let text: String
    let font: Font

    init(text: String, font: Font) { self.text = text; self.font = font }
    init(_ key: String, font: Font) { self.init(text: NSLocalizedString(key, comment: ""), font: font) }

    var body: some View {
        EvenText(text: text)
            .font(font)
            .foregroundStyle(.primary.opacity(0.62))
            .lineSpacing(3)
    }
}

private struct EvenText: View {
    let text: String
    var commaKern: CGFloat = 0

    var body: some View {
        let words = text.replacingOccurrences(of: "Apple Watch", with: "Apple\u{A0}Watch")
        ViewThatFits(in: .horizontal) {
            if text.isChinese {
                ForEach(words.chineseLines, id: \.self) { Text($0.kerningCommas(commaKern)) }
                VStack(spacing: 3) {
                    ForEach(words.chinesePhrases, id: \.self) { phrase in
                        EvenLines {
                            Text(verbatim: phrase)
                            Color.clear
                            Text(verbatim: phrase).lineLimit(nil).hidden()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            } else {
                EvenLines {
                    Text(verbatim: words)
                    Text(verbatim: words.replacingOccurrences(of: " ", with: "\n")).hidden()
                    Text(verbatim: words).lineLimit(nil).hidden()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct EvenLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let full = subviews[0].sizeThatFits(proposal)
        let limit = subviews[1].sizeThatFits(.unspecified).width.rounded(.up)
        guard proposal.width != nil else { return CGSize(width: limit, height: full.height) }
        guard subviews[2].sizeThatFits(proposal).height <= full.height else { return full }
        var tooNarrow = min(limit, full.width), fits = full.width
        while fits - tooNarrow > 1 {
            let middle = (tooNarrow + fits) / 2
            if subviews[0].sizeThatFits(.init(width: middle, height: nil)).height > full.height { tooNarrow = middle } else { fits = middle }
        }
        return CGSize(width: fits, height: full.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: .init(bounds.size)) }
    }
}

private extension String {
    var isChinese: Bool { unicodeScalars.contains { $0.properties.isIdeographic } }

    var chinesePhrases: [String] {
        reduce(into: [""]) { phrases, character in
            phrases[phrases.count - 1].append(character)
            if "，。、；：！？".contains(character) { phrases.append("") }
        }
        .filter { !$0.isEmpty }
    }

    var chineseLines: [String] {
        let phrases = chinesePhrases
        return phrases.indices.map { phrases[...].onEvenLines($0 + 1).joined(separator: "\n") }
    }

    func kerningCommas(_ kern: CGFloat) -> AttributedString {
        reduce(into: AttributedString()) { result, character in
            var next = AttributedString(String(character))
            if character == "，" { next.kern = kern }
            result += next
        }
    }
}

private extension ArraySlice<String> {
    func onEvenLines(_ count: Int) -> [String] {
        guard count > 1 else { return [joined()] }
        func longest(_ lines: [String]) -> Int { lines.map { $0.reduce(0) { $0 + ($1.isASCII ? 1 : 2) } }.max() ?? 0 }
        return (1...(self.count - count + 1))
            .map { [prefix($0).joined()] + dropFirst($0).onEvenLines(count - 1) }
            .min { longest($0) < longest($1) } ?? []
    }
}

final class PaintedHostingController<Content: View>: UIHostingController<Content> {
    var showsPainting = true {
        didSet { if showsPainting != oldValue { setNeedsStatusBarAppearanceUpdate() } }
    }
    private var isTall = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        showsPainting && isTall ? .lightContent : .default
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard isTall != (view.bounds.width < view.bounds.height) else { return }
        isTall.toggle()
        setNeedsStatusBarAppearanceUpdate()
    }
}

extension PaintedHostingController where Content == AnyView {
    convenience init(page: some View) {
        self.init(rootView: AnyView(EmptyView()))
        rootView = AnyView(page.environment(\.paintingUnderClock) { [weak self] in self?.showsPainting = $0 })
    }
}

extension EnvironmentValues {
    private struct PaintingUnderClock: EnvironmentKey {
        static let defaultValue: (Bool) -> Void = { _ in }
    }

    var paintingUnderClock: (Bool) -> Void {
        get { self[PaintingUnderClock.self] }
        set { self[PaintingUnderClock.self] = newValue }
    }
}

struct PaintedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(AppColors.primaryButtonForeground)
            .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}
