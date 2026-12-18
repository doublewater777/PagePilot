//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

/// How a painting and its words share the screen. The tour and the empty desk both use it.
struct PaintedLayout {
    /// The whole screen, safe areas included.
    let size: CGSize
    var insets: EdgeInsets
    /// Words beside the painting instead of under it.
    let isWide: Bool
    /// What the buttons of an iPad window take of its upper edge.
    var windowButtons: CGFloat = 0

    private var isBig: Bool { size.width >= (isWide ? 1000 : 600) }
    var textFont: Font { isBig ? .title3 : .body }
    /// Larger on roomy screens, smaller in the smallest windows.
    var titleScale: CGFloat { isBig ? 1.3 : isWide && size.width < 700 ? 0.82 : 1 }
    /// Beside the words. In a sheet on the iPad, 704 wide, half would leave too little for our titles.
    /// Above them it starts left of a folded iPhone Duo, where the clock and the tabs stand on the right. So its middle is over the words.
    var paintingWidth: CGFloat {
        isWide ? size.width * (size.width >= 1000 ? 0.62 : size.width < 720 ? 0.46 : 0.5) : size.width + insets.trailing
    }
    /// Where the title and the round buttons over a painting end.
    var headerBottom: CGFloat { insets.top + 54 }
    var headerMargin: CGFloat { size.width >= 730 ? 28 : 20 }
    /// For a page without the clock and the tabs.
    var wholeWidth: PaintedLayout {
        var layout = self
        layout.insets.trailing = 0
        return layout
    }
    /// What a scrolling page has for its content.
    var pageWidth: CGFloat { min(760, size.width - (isWide ? paintingWidth : insets.leading) - insets.trailing - 48) }
    /// What the paper beside a painting shows without scrolling.
    var paperHeight: CGFloat { max(0, size.height - headerBottom - max(insets.bottom, 12) - 22) }

    /// The height of a painting above a scrolling page. Small screens and very large text leave it less, a search only a strip.
    /// In a high and narrow window a higher one would lose its sides.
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
        // A page that UIKit or a sheet shows does not get the language of the app from its surroundings.
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private func windowButtons(_ proxy: GeometryProxy) -> CGFloat {
        guard #available(iOS 26, *) else { return 0 }
        let corners = proxy.containerCornerInsets
        // The round corners of a sheet count as well, but on both sides.
        return corners.topLeading.width > corners.topTrailing.width ? corners.topLeading.width : 0
    }
}

/// A painting with words and controls under it, or beside it on wide screens.
/// The painting takes whatever room they leave.
struct PaintedPage<Art: View, Words: View, Controls: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let layout: PaintedLayout
    @ViewBuilder let art: Art
    @ViewBuilder let words: Words
    /// Brings its own distance to the bottom edge, because a tab bar may sit there.
    @ViewBuilder let controls: Controls

    var body: some View {
        let stack = layout.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        stack {
            art
                .frame(width: layout.isWide ? layout.paintingWidth : nil)
                .frame(minHeight: layout.isWide ? nil : max(layout.size.height * (typeSize.isAccessibilitySize ? 0.24 : 0.36), layout.insets.top + 80))
            VStack(spacing: 0) {
                // Beside the painting the words sit in the middle, but never under the header buttons.
                if layout.isWide { Spacer(minLength: layout.insets.top + 64) }
                words.padding(.horizontal, 4).layoutPriority(1)
                controls.fixedSize(horizontal: false, vertical: true)
                if layout.isWide { Spacer(minLength: max(layout.insets.bottom, 16)) }
            }
            .multilineTextAlignment(.center)
            // More than twice the normal size. Beyond that the page would only be scrolled.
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

/// A square painting that fills its frame and stays on `focus`, however the frame is shaped.
struct Painting: View {
    let name: String
    let focus: UnitPoint

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height)
            Image(decorative: name)
                .resizable()
                .frame(width: side, height: side)
                .offset(x: (proxy.size.width - side) * focus.x, y: (proxy.size.height - side) * focus.y)
        }
        .clipped()
    }
}

/// A square painting with real things in it: a book on the stand, a calendar on the wall.
struct PaintedScene<Things: View>: View {
    let name: String
    /// Above 1 the painting is larger than its frame and only the middle of it shows.
    var scale: CGFloat = 1
    /// This point of the painting lies on `spot` of the frame, as far as no edge of the painting comes into view.
    var point = UnitPoint.center
    var spot = UnitPoint.center
    /// Drawn in the square of the painting, whose side it gets.
    @ViewBuilder let things: (CGFloat) -> Things

    var body: some View {
        GeometryReader { proxy in
            let side = max(proxy.size.width, proxy.size.height * scale)
            Image(decorative: name)
                .resizable()
                .frame(width: side, height: side)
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

/// A page with more to read than fits on one screen. The painting on top scrolls away with it.
/// On wide screens it stays, and only the paper beside it scrolls.
struct PaintedTab<Art: View, Actions: View, Page: View>: View {
    @Environment(\.paintingUnderClock) private var paintingUnderClock
    @State private var isPaperUnderClock = false
    let layout: PaintedLayout
    /// Without a title the actions have the whole header.
    let title: LocalizedStringKey?
    /// On top of the page the painting takes the room the page leaves, within these limits.
    let artHeight: ClosedRange<CGFloat>
    /// How far the page lies on the faded end of the painting.
    var overlap: CGFloat = 0
    @ViewBuilder let art: Art
    /// Round buttons. They lie on the painting, or on the paper beside it.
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
                    }
                    .padding(.trailing, layout.insets.trailing)
                }
                .overlay(alignment: .topLeading) {
                    if let title {
                        // White letters must not reach the faded side.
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
                                // Pulled down, the painting grows, so no paper shows above it.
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
                    LinearGradient(stops: [.init(color: AppColors.paper, location: 0.6),
                                           .init(color: AppColors.paper.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: layout.insets.top + 20)
                        .opacity(isPaperUnderClock ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: isPaperUnderClock)
                        .allowsHitTesting(false)
                }
                .onChange(of: isPaperUnderClock, initial: true) { paintingUnderClock(!isPaperUnderClock) }
            }
        }
        .buttonStyle(PremiumButtonStyle())
    }

    private var sheet: some View {
        page
            // A stack with a given height offers its first views too little of it.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .padding(.leading, layout.isWide ? 0 : layout.insets.leading)
            .padding(.trailing, layout.isWide ? 0 : layout.insets.trailing)
            .padding(.bottom, max(layout.insets.bottom, 12) + 12)
    }
}

/// A scroll view offers its content no height, so this gives the painting what the page leaves of the screen.
private struct PaintingOverPage: Layout {
    let screen: CGFloat
    let limits: ClosedRange<CGFloat>
    let overlap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let heights = heights(width, subviews)
        return CGSize(width: width, height: heights.painting + heights.page - overlap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = heights(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, proposal: .init(width: bounds.width, height: heights.painting))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + heights.painting - overlap),
                          proposal: .init(width: bounds.width, height: heights.page))
    }

    private func heights(_ width: CGFloat, _ subviews: Subviews) -> (painting: CGFloat, page: CGFloat) {
        let page = subviews[1].sizeThatFits(.init(width: width, height: nil)).height
        return (min(max(screen - page + overlap, limits.lowerBound), limits.upperBound), page)
    }
}

/// The name of a tab, white on its painting.
struct PaintedTitle: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34
    private let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.serifTitle(size: size))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A heading on the paper.
struct PaintedHeading: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 22
    private let key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        Text(NSLocalizedString(key, comment: "").kerningCommas(-0.3 * size))
            .font(.serifTitle(size: size))
            .foregroundStyle(AppColors.primaryText)
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A plain icon at the end of a heading.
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

/// "8/10", beside a heading when the free version is nearly full.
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
        // The heading needs the room.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(label)
    }
}

/// White on the paper, with a button that empties it.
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

/// A round button beside the title, dark glass on a painting and white on paper.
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

/// Shades the top for the header, dims the painting at night and fades its free edge into the paper.
private struct PaintedEdges: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let isWide: Bool
    let fade: CGFloat
    let dusk: (CGFloat, CGFloat, CGFloat)

    func body(content: Content) -> some View {
        let axis: (start: UnitPoint, end: UnitPoint) = isWide ? (.leading, .trailing) : (.top, .bottom)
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
                    // The book on the desk and the other things in the painting still take taps.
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
                let shade = Color(red: 0.09, green: 0.05, blue: 0.02)
                LinearGradient(stops: [
                    // Beside the words the system picks the color of the clock, and it picks white only over a very dark strip.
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

/// A slip of paper with a line from a book.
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
    func paperSlip() -> some View {
        modifier(PaperSlip())
    }

    /// The free edge starts to fade at `fade` and to darken at night at the first value of `dusk`.
    func paintedEdges(_ layout: PaintedLayout, fade: CGFloat = 0.78, dusk: (CGFloat, CGFloat, CGFloat)? = nil) -> some View {
        modifier(PaintedEdges(isWide: layout.isWide, fade: fade,
                              dusk: dusk ?? (layout.isWide ? (0.52, 0.76, 0.92) : (0.46, 0.68, 0.88))))
    }

    /// The place of a painting above the words, see `paintingWidth`.
    func overWords(_ layout: PaintedLayout) -> some View {
        padding(.leading, layout.isWide ? 0 : layout.size.width - layout.paintingWidth)
    }

    /// Without this the system shades the top of a scroll view, on the Mac with a light strip.
    @ViewBuilder
    func clearTopEdge() -> some View {
        if #available(iOS 26, *) {
            scrollEdgeEffectHidden(for: .top)
        } else {
            self
        }
    }

    /// Beside a painting, a short page has its words in the middle.
    func inMiddleOfPaper(_ layout: PaintedLayout) -> some View {
        // Its own height first, because a stack with a given height offers some of its views too little.
        fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: layout.isWide ? layout.paperHeight : nil)
    }

    /// Moves a header out from under the buttons of an iPad window. Does nothing in a scroll view.
    @ViewBuilder
    func besideWindowButtons() -> some View {
        if #available(iOS 26, *) {
            padding(.leading, 8).containerCornerOffset(.leading, sizeToFit: true).padding(.leading, -8)
        } else {
            self
        }
    }

    /// A title and round buttons at the top of a page, beside the buttons of an iPad window.
    func paintedHeaderPlace(_ layout: PaintedLayout) -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.top, layout.insets.top + 8)
            .padding(.leading, max(layout.insets.leading + layout.headerMargin, layout.windowButtons + 8))
            .padding(.trailing, layout.insets.trailing + layout.headerMargin)
    }
}

/// The title and the lines under it. They scroll only when very large text leaves no other way.
struct PaintedWords<Detail: View>: View {
    @ScaledMetric(relativeTo: .largeTitle) private var baseSize: CGFloat = 34
    let title: String
    let layout: PaintedLayout
    /// The title of a book can have any character, and the title font has only a few Chinese ones.
    var isBook = false
    @ViewBuilder let detail: Detail

    var body: some View {
        let words = VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                // A slightly smaller title reads better than a second line.
                ForEach([1, 0.94, 0.88], id: \.self) { scale in
                    Text(title.kerningCommas(commaKern(scale))).font(titleFont(scale))
                }
                // Nobody chooses the length of a book title, so it takes less room than ours.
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

    /// The title is large already, so it stops growing before it pushes the other words away.
    private func titleSize(_ scale: CGFloat) -> CGFloat { min(baseSize, 40) * layout.titleScale * scale }
    private func titleFont(_ scale: CGFloat) -> Font {
        isBook ? .system(size: titleSize(scale), weight: .bold, design: .serif) : .serifTitle(size: titleSize(scale), weight: .black)
    }
    /// A full-width comma leaves a hole in a centered title, so the next word moves closer.
    private func commaKern(_ scale: CGFloat) -> CGFloat { -0.3 * titleSize(scale) }
}

struct PaintedText: View {
    let text: String
    let font: Font

    init(text: String, font: Font) {
        self.text = text
        self.font = font
    }

    init(_ key: String, font: Font) {
        self.init(text: NSLocalizedString(key, comment: ""), font: font)
    }

    var body: some View {
        EvenText(text: text)
            .font(font)
            .foregroundStyle(.primary.opacity(0.62))
            .lineSpacing(3)
    }
}

/// Wraps into lines of similar length, so no word is left alone on the last one.
private struct EvenText: View {
    let text: String
    var commaKern: CGFloat = 0

    var body: some View {
        // "Apple Watch" stays together.
        let words = text.replacingOccurrences(of: "Apple Watch", with: "Apple\u{A0}Watch")
        ViewThatFits(in: .horizontal) {
            if text.isChinese {
                ForEach(words.chineseLines, id: \.self) { Text($0.kerningCommas(commaKern)) }
                // Very large text can make one phrase wider than the screen. Then the system breaks that phrase.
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

/// Gives the first view the narrowest width that adds no line. The second view is the lower limit.
/// The third one is the whole text. When the first has to cut it, it gets all the width there is.
private struct EvenLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let full = subviews[0].sizeThatFits(proposal)
        let limit = subviews[1].sizeThatFits(.unspecified).width.rounded(.up)
        guard proposal.width != nil else { return CGSize(width: limit, height: full.height) }
        guard subviews[2].sizeThatFits(proposal).height <= full.height else { return full }
        var tooNarrow = min(limit, full.width), fits = full.width
        while fits - tooNarrow > 1 {
            let middle = (tooNarrow + fits) / 2
            if subviews[0].sizeThatFits(.init(width: middle, height: nil)).height > full.height {
                tooNarrow = middle
            } else {
                fits = middle
            }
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

    /// The text on one line, on two lines and so on. Lines end only after a punctuation mark, never inside "下一页".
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
    /// Spreads the phrases over `count` lines so that the longest line is as short as possible.
    func onEvenLines(_ count: Int) -> [String] {
        guard count > 1 else { return [joined()] }
        // A Latin letter takes about half the room of a Chinese character.
        func longest(_ lines: [String]) -> Int { lines.map { $0.reduce(0) { $0 + ($1.isASCII ? 1 : 2) } }.max() ?? 0 }
        return (1...(self.count - count + 1))
            .map { [prefix($0).joined()] + dropFirst($0).onEvenLines(count - 1) }
            .min { longest($0) < longest($1) } ?? []
    }
}

/// Keeps the clock and battery white over a painting.
/// Beside a painting half of the status bar lies on paper, so the system picks a color for each half.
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
        // Asking without a change would undo what the system picked.
        guard isTall != (view.bounds.width < view.bounds.height) else { return }
        isTall.toggle()
        setNeedsStatusBarAppearanceUpdate()
    }
}

extension PaintedHostingController where Content == AnyView {
    /// For a page that scrolls: the clock turns dark when the painting has left it.
    convenience init(page: some View) {
        self.init(rootView: AnyView(EmptyView()))
        rootView = AnyView(page.environment(\.paintingUnderClock) { [weak self] in self?.showsPainting = $0 })
    }
}

extension EnvironmentValues {
    private struct PaintingUnderClock: EnvironmentKey {
        static let defaultValue: (Bool) -> Void = { _ in }
    }

    /// Tells the controller whether the clock lies on a painting.
    var paintingUnderClock: (Bool) -> Void {
        get { self[PaintingUnderClock.self] }
        set { self[PaintingUnderClock.self] = newValue }
    }
}

/// The one dark button under a painting.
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
