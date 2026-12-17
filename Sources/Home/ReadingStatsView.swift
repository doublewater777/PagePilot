//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Charts
import SwiftUI

/// The days, hours and books of one day, week, month or year.
struct ReadingPeriod {
    struct Bar: Identifiable {
        let id: Int
        let interval: DateInterval
        let seconds: Int
    }

    let interval: DateInterval
    /// Hours of a day, days of a week or month, months of a year
    let bars: [Bar]
    let totalSeconds: Int
    let daysRead: Int
    /// The book that was read longest comes first.
    let books: [(id: String, seconds: Int)]
    /// The hour with the most reading, once a few days can show a habit
    let favoriteHour: Int?

    init(scope: ReadingStatsScope, date: Date, days: [DailyReadingStat], calendar: Calendar = .autoupdatingCurrent) {
        func entries(in interval: DateInterval) -> [DailyReadingStat] {
            let keys = Self.key(interval.start, calendar: calendar)...Self.key(interval.end.addingTimeInterval(-1), calendar: calendar)
            return days.filter { keys.contains($0.dateKey) && $0.seconds > 0 }
        }

        let whole = calendar.dateInterval(of: scope.unit, for: date) ?? DateInterval(start: date, duration: 86400)
        let stats = entries(in: whole)
        interval = whole
        totalSeconds = stats.reduce(0) { $0 + $1.seconds }
        daysRead = stats.count

        let hours = stats.reduce(into: [Int: Int]()) { $0.merge($1.hourlySeconds ?? [:], uniquingKeysWith: +) }
        favoriteHour = daysRead < 3 ? nil : hours.max { $0.value < $1.value }?.key

        let step: Calendar.Component = scope == .day ? .hour : scope == .year ? .month : .day
        var bars: [Bar] = []
        var start = whole.start
        while start < whole.end, let end = calendar.date(byAdding: step, value: 1, to: start) {
            let part = DateInterval(start: start, end: end)
            bars.append(Bar(id: bars.count, interval: part, seconds: scope == .day ? hours[calendar.component(.hour, from: start)] ?? 0
                : entries(in: part).reduce(0) { $0 + $1.seconds }))
            start = end
        }
        self.bars = bars

        books = Self.books(in: stats)
    }

    private static func books(in stats: [DailyReadingStat]) -> [(id: String, seconds: Int)] {
        stats.reduce(into: [String: Int]()) { totals, stat in
            // Days from before the time was kept for each book share it evenly.
            let shares = stat.bookSeconds ?? Dictionary(stat.bookIds.map { ($0, stat.seconds / stat.bookIds.count) }, uniquingKeysWith: +)
            totals.merge(shares, uniquingKeysWith: +)
        }
        .map { (id: $0.key, seconds: $0.value) }
        .sorted { ($0.seconds, $0.id) > ($1.seconds, $1.id) }
    }

    /// Everything read from that day on
    static func reading(
        since date: Date,
        in days: [DailyReadingStat],
        calendar: Calendar = .autoupdatingCurrent
    ) -> (seconds: Int, books: [(id: String, seconds: Int)]) {
        let startKey = key(date, calendar: calendar)
        let stats = days.filter { $0.dateKey >= startKey }
        return (stats.reduce(0) { $0 + $1.seconds }, books(in: stats))
    }

    /// The same key that the store uses for a day, honoring the supplied calendar & timezone.
    private static func key(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// What you read lies on the desk: how long, on which days and with which books.
struct ReadingStatsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReadingPreferences.Keys.dailyGoalMinutes) private var dailyGoalMinutes = ReadingPreferences.defaultDailyGoalMinutes
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 56
    @ScaledMetric(relativeTo: .title3) private var sentenceSize: CGFloat = 20
    @ScaledMetric(relativeTo: .subheadline) private var scopeSize: CGFloat = 15
    @ScaledMetric(relativeTo: .caption) private var barLabelRoom: CGFloat = 30
    @Namespace private var scopeNamespace

    @State private var scope: ReadingStatsScope = ProPurchaseManager.shared.hasProAccess ? .month : .day
    @State private var date = Date()
    @State private var days: [DailyReadingStat] = []
    @State private var books: [String: Book] = [:]
    @State private var showPaywall = false

    private var isLocked: Bool { scope.requiresPro && !proPurchase.hasProAccess }

    var body: some View {
        let period = ReadingPeriod(scope: scope, date: date, days: days)
        NavigationStack {
            PaintedReader { layout in
                PaintedTab(layout: layout, title: nil, artHeight: layout.paintingHeight(0.5, typeSize)) {
                    BooksOnDesk(books: period.books.compactMap { entry in books[entry.id].map { ($0, entry.seconds) } },
                                showsTimes: !isLocked, layout: layout)
                } actions: {
                    header(onPainting: !layout.isWide)
                } page: {
                    VStack(spacing: 0) {
                        periodPicker(period)
                        if isLocked {
                            lockedWords(layout)
                        } else if period.totalSeconds == 0 {
                            PaintedWords(title: NSLocalizedString("stats_empty_title", comment: ""), layout: layout) {}
                                .padding(.vertical, 24)
                        } else {
                            summary(period, layout)
                        }
                    }
                    .multilineTextAlignment(.center)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .readingStats, analyticsSource: "stats_locked_view")
        }
        .onAppear(perform: loadDays)
        .onReceive(NotificationCenter.default.publisher(for: .readingStatsDidChange)) { _ in loadDays() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            date = Date()
            loadDays()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            loadDays()
        }
        .task { await loadBooks() }
    }

    private func loadDays() {
        days = ReadingStatsStore.shared.snapshot(for: .summary).dailyStats
    }

    private func loadBooks() async {
        guard let app = (UIApplication.shared.delegate as? AppDelegate)?.app, let all = try? await app.books.allOnce() else { return }
        books = Dictionary(all.compactMap { book in book.id.map { ($0.string, book) } }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - On the desk

    private func header(onPainting: Bool) -> some View {
        HStack(spacing: 8) {
            NavigationLink { ReadingHistoryView() } label: { RoundIcon(name: "clock.arrow.circlepath", onPainting: onPainting) }
                .accessibilityLabel(Text("reading_history_title"))
            ViewThatFits(in: .horizontal) {
                // All four words get smaller together.
                ForEach([1, 0.88, 0.76, 0.64, 0.52, 0.4], id: \.self) { scopes(onPainting: onPainting, size: scopeSize * $0) }
            }
            .frame(maxWidth: 264)
            .frame(maxWidth: .infinity)
            Button { dismiss() } label: { RoundIcon(name: "xmark", onPainting: onPainting) }
                .accessibilityLabel(Text("close_button"))
        }
    }

    private func scopes(onPainting: Bool, size: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach([ReadingStatsScope.day, .week, .month, .year]) { option in
                let isSelected = option == scope
                Button { choose(option) } label: {
                    Text(option.title)
                        .font(.system(size: size, weight: .semibold))
                        .foregroundStyle(isSelected ? (onPainting ? .black : AppColors.primaryText) : onPainting ? .white : AppColors.secondaryText)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(onPainting ? .white : AppColors.cardBackground)
                                    .matchedGeometryEffect(id: "scope", in: scopeNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("stats.scope." + option.rawValue)
            }
        }
        .padding(3)
        .background(onPainting ? Color.paintedGlass : AppColors.progressTrack, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(onPainting ? 0.2 : 0), lineWidth: 0.75))
    }

    /// Choosing the same one again returns to now.
    private func choose(_ option: ReadingStatsScope) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84)) {
            scope = option
            date = Date()
        }
        if option.requiresPro {
            Analytics.shared.log(.statsScopeChanged(to: option.rawValue))
        }
    }

    // MARK: - On the paper

    private func periodPicker(_ period: ReadingPeriod) -> some View {
        let isCurrent = period.interval.contains(Date())
        return HStack(spacing: 6) {
            Button { move(by: -1) } label: { HeadingIcon(name: "chevron.left") }
                .accessibilityLabel(Text("stats_earlier"))
            Text(title(of: period, isCurrent: isCurrent))
                .font(.title3)
                .foregroundStyle(AppColors.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button { move(by: 1) } label: { HeadingIcon(name: "chevron.right") }
                .accessibilityLabel(Text("stats_later"))
                .disabled(isCurrent)
                .opacity(isCurrent ? 0.3 : 1)
        }
    }

    private func move(by value: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
            date = Calendar.current.date(byAdding: scope.unit, value: value, to: date) ?? date
        }
    }

    private func title(of period: ReadingPeriod, isCurrent: Bool) -> String {
        switch scope {
        case .week where isCurrent: return NSLocalizedString("stats_summary_week", comment: "")
        case .week:
            let formatter = DateIntervalFormatter()
            formatter.locale = AppAppearancePreferences.locale
            formatter.dateTemplate = "MMMd"
            return formatter.string(from: period.interval.start, to: period.interval.end.addingTimeInterval(-1))
        case .year: return Self.text(period.interval.start, "y")
        case .month:
            let isThisYear = Calendar.current.isDate(period.interval.start, equalTo: Date(), toGranularity: .year)
            return Self.text(period.interval.start, isThisYear ? "LLLL" : "yLLLL")
        default: return isCurrent ? NSLocalizedString("stats_nav_today", comment: "") : Self.text(period.interval.start, "MMMMdEEEE")
        }
    }

    private func summary(_ period: ReadingPeriod, _ layout: PaintedLayout) -> some View {
        VStack(spacing: 0) {
            Text(Self.bigNumber(Self.duration(period.totalSeconds), size: min(digitSize, 76) * layout.titleScale))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let line = line(under: period) {
                Text(line)
                    .font(layout.textFont)
                    .foregroundStyle(.primary.opacity(0.62))
                    .padding(.top, 2)
            }
            ReadingBars(period: period, scope: scope)
                .frame(height: layout.size.height < 700 ? 110 : layout.size.width >= 600 ? 190 : 140)
                .padding(.top, barLabelRoom)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            if scope != .day, let hour = period.favoriteHour {
                Text(String(format: NSLocalizedString("stats_hour_sentence", comment: ""), Self.hourName(hour)))
                    .font(.serifTitle(size: sentenceSize))
                    .foregroundStyle(AppColors.primaryText)
                    .padding(.top, 24)
            }
        }
    }

    /// Large digits between small words
    static func bigNumber(_ text: String, size: CGFloat) -> AttributedString {
        text.reduce(into: AttributedString()) { result, character in
            var part = AttributedString(String(character))
            part.font = character.isNumber ? .system(size: size, weight: .black, design: .serif) : .serifTitle(size: size * 0.42, weight: .black)
            result += part
        }
    }

    private func line(under period: ReadingPeriod) -> String? {
        if scope != .day {
            return period.daysRead == 1 ? NSLocalizedString("stats_one_day_read", comment: "")
                : String(format: NSLocalizedString("stats_days_read_format", comment: ""), period.daysRead)
        }
        guard period.interval.contains(Date()), dailyGoalMinutes > 0 else { return nil }
        if ReadingGoalPolicy.goalReached(todaySeconds: period.totalSeconds, goalMinutes: dailyGoalMinutes) {
            return NSLocalizedString("stats_goal_complete_message", comment: "")
        }
        let remainingSeconds = max(0, dailyGoalMinutes * 60 - period.totalSeconds)
        let left = max(1, (remainingSeconds + 59) / 60)
        return String(format: NSLocalizedString("stats_goal_remaining_message", comment: ""), left)
    }

    private func lockedWords(_ layout: PaintedLayout) -> some View {
        VStack(spacing: 22) {
            PaintedWords(title: NSLocalizedString("stats_locked_title", comment: ""), layout: layout) {
                PaintedText("stats_locked_line", font: layout.textFont)
            }
            Button("stats_upgrade_pro") { showPaywall = true }
                .buttonStyle(PaintedButtonStyle())
        }
        .frame(maxWidth: 480)
        .padding(.top, 6)
    }

    // MARK: - Words for times

    static func duration(_ seconds: Int, bundle: Bundle = .main) -> String {
        func text(_ key: String) -> String { bundle.localizedString(forKey: key, value: nil, table: nil) }
        let minutes = seconds / 60
        return minutes == 0 ? text("journal_habit_under_minute")
            : minutes < 60 ? String(format: text("stats_minutes"), minutes)
            : minutes % 60 == 0 ? String(format: text("stats_hours"), minutes / 60)
            : String(format: text("stats_hours_minutes"), minutes / 60, minutes % 60)
    }

    static func text(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    /// "9 in the evening", in the way each language says it
    static func hourName(_ hour: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.dateFormat = NSLocalizedString("stats_hour_format", comment: "")
        return formatter.string(from: Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date())
    }
}

/// The books that were read lie on each other. The longest one comes first.
struct BooksOnDesk: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let books: [(book: Book, seconds: Int)]
    var showsTimes = true
    let layout: PaintedLayout

    var body: some View {
        // Where the books stand in the painting, and how far down the frame that is
        let table = 0.768, spot = layout.isWide ? 0.78 : 0.735
        let height = layout.isWide ? layout.size.height : layout.paintingHeight(0.5, typeSize).upperBound
        // Beside the words the painting fades on the right, so the pile lies further left.
        let width = layout.isWide ? layout.paintingWidth * 0.78 - 40 : layout.size.width - 60
        let isNarrow = width < 240 || typeSize.isAccessibilitySize
        let limit = min(5, max(1, Int((height * spot - layout.headerBottom - 10) / (isNarrow ? 62 : 42))))
        let pile = books.prefix(limit)
        PaintedScene(name: "StatsDesk", scale: layout.isWide ? 1 : 1.16, point: UnitPoint(x: 0.5, y: table),
                     spot: UnitPoint(x: layout.isWide ? 0.42 : 0.5, y: spot)) { side in
            VStack(spacing: 1) {
                // The thickest lies at the bottom.
                ForEach(Array(pile.enumerated().reversed()), id: \.element.book.syncID) { index, entry in
                    BookSpine(book: entry.book, time: showsTimes ? ReadingStatsView.duration(entry.seconds) : nil, isNarrow: isNarrow,
                              thickness: (isNarrow ? 40 : 28) + 18 * CGFloat(entry.seconds) / CGFloat(max(1, pile.first?.seconds ?? 1)))
                        .frame(width: min(width, layout.size.width >= 600 ? 360 : 274) * [1, 0.9, 0.94, 0.84, 0.88][index])
                        .offset(x: [-4, 8, -12, 10, -6][index])
                        .transition(.asymmetric(insertion: .offset(y: -50).combined(with: .opacity), removal: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8), value: pile.map(\.book.syncID))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .shadow(color: Color(red: 0.16, green: 0.07, blue: 0.02).opacity(0.42), radius: 8, y: 9)
            .frame(width: side, height: side * table, alignment: .bottom)
            .accessibilityElement(children: .combine)
        }
        // The letters on the books stay in the light at night.
        .paintedEdges(layout, dusk: layout.isWide ? (0.68, 0.82, 0.94) : (0.72, 0.85, 0.96))
    }
}

/// A book lying on the desk, bound in the color of its cover
private struct BookSpine: View {
    let book: Book
    let time: String?
    /// The time stands under the title.
    let isNarrow: Bool
    let thickness: CGFloat
    @State private var cloth: Color

    init(book: Book, time: String?, isNarrow: Bool, thickness: CGFloat) {
        self.book = book
        self.time = time
        self.isNarrow = isNarrow
        self.thickness = thickness
        _cloth = State(initialValue: Self.cloth(GeneratedBookCover.palette(for: book.title).top))
    }

    var body: some View {
        let stack = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 10))
        stack {
            Text(book.title)
                .font(.system(.subheadline, design: .serif, weight: .bold))
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let time {
                Text(time)
                    .font(isNarrow ? .caption2 : .footnote)
                    .monospacedDigit()
                    .opacity(0.92)
                    .layoutPriority(1)
            }
        }
        .lineLimit(1)
        .foregroundStyle(Color(red: 0.97, green: 0.92, blue: 0.82))
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        .padding(.horizontal, 22)
        .padding(.vertical, 2)
        .frame(minHeight: thickness)
        .background {
            let gold = Color(red: 1, green: 0.9, blue: 0.67).opacity(0.5)
            ZStack {
                cloth
                LinearGradient(stops: [.init(color: .white.opacity(0.2), location: 0), .init(color: .clear, location: 0.26),
                                       .init(color: .black.opacity(0.24), location: 1)], startPoint: .top, endPoint: .bottom)
                HStack {
                    gold.frame(width: 1.5)
                    Spacer()
                    gold.frame(width: 1.5)
                }
                .padding(.horizontal, 11)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 2, topTrailingRadius: 2))
        .task(id: book.coverPath) {
            guard let id = book.id, let url = book.cover?.url,
                  let cover = await CoverImageLoader().load(url: url, bookId: id.rawValue, maxPixelSize: 64) else { return }
            cloth = Self.cloth(cover.mainColor)
        }
    }

    /// Deep enough for light letters, and never grey
    private static func cloth(_ color: UIColor) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return Color(hue: hue, saturation: min(max(saturation, 0.42), 0.72), brightness: min(max(brightness, 0.34), 0.52))
    }
}

private extension UIImage {
    /// The strongest color of a picture. Similar hues count together, so blue water and a yellow sky do not mix to grey.
    var mainColor: UIColor {
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cgImage, let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return .brown }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var hues: [Int: (weight: Double, sum: SIMD3<Double>)] = [:]
        for start in stride(from: 0, to: pixels.count, by: 4) {
            let red = Double(pixels[start]) / 255, green = Double(pixels[start + 1]) / 255, blue = Double(pixels[start + 2]) / 255
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            UIColor(red: red, green: green, blue: blue, alpha: 1).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            let weight = Double(saturation * brightness) + 0.001
            var group = hues[Int(hue * 9)] ?? (0, .zero)
            group.weight += weight
            group.sum += SIMD3(red, green, blue) * weight
            hues[Int(hue * 9)] = group
        }
        guard let main = hues.values.max(by: { $0.weight < $1.weight }) else { return .brown }
        let color = main.sum / main.weight
        return UIColor(red: color.x, green: color.y, blue: color.z, alpha: 1)
    }
}

/// One bar for every hour, day or month. A finger on them shows the time of each.
private struct ReadingBars: View {
    let period: ReadingPeriod
    let scope: ReadingStatsScope
    @State private var selection: String?

    var body: some View {
        let best = period.bars.max { $0.seconds < $1.seconds }
        let touched = period.bars.first { String($0.id) == selection && $0.interval.start <= Date() }
        let marked = touched ?? best
        let top = Double(max(best?.seconds ?? 0, 60))
        Chart {
            ForEach(period.bars) { bar in
                BarMark(x: .value("", String(bar.id)), y: .value("", bar.seconds == 0 ? top * 0.014 : max(Double(bar.seconds), top * 0.03)),
                        width: .ratio(scope == .week ? 0.5 : 0.72))
                    .foregroundStyle(bar.seconds == 0 ? Color.primary.opacity(0.14)
                        : AppColors.accentBlue.opacity(bar.id == marked?.id || bar.interval.contains(Date()) ? 1 : 0.72))
                    .cornerRadius(scope == .week ? 5 : 2.5)
                    .accessibilityLabel(name(of: bar))
                    .accessibilityValue(time(of: bar))
                    .accessibilityHidden(bar.interval.start > Date())
            }
            // The words stay above the highest bar, so a finger never pushes them over its neighbours.
            if let marked, marked.seconds > 0 || touched != nil {
                RuleMark(x: .value("", String(marked.id)))
                    .lineStyle(StrokeStyle(lineWidth: touched == nil ? 0 : 1))
                    .foregroundStyle(Color.primary.opacity(0.15))
                    .zIndex(-1)
                    .annotation(position: .top, spacing: 5, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text((touched.map { name(of: $0) + " · " } ?? "") + time(of: marked))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize()
                    }
                    .accessibilityLabel(name(of: marked))
                    .accessibilityValue(time(of: marked))
            }
        }
        .chartYScale(domain: 0...top)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { mark in
                AxisValueLabel {
                    // Every label has the width of its bar, so only a few can be written.
                    if mark.index % labelStep == 0 {
                        Text(axisName(of: period.bars[mark.index])).font(.caption).fixedSize()
                    }
                }
            }
        }
        .chartXSelection(value: $selection)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private var labelStep: Int {
        switch scope {
        case .week: return 1
        case .month: return 7
        case .year: return 3
        default: return 6
        }
    }

    private func axisName(of bar: ReadingPeriod.Bar) -> String {
        switch scope {
        case .week: return ReadingStatsView.text(bar.interval.start, "EEEEE")
        case .month: return String(bar.id + 1)
        case .year: return ReadingStatsView.text(bar.interval.start, "LLL")
        default: return ReadingStatsView.text(bar.interval.start, "j")
        }
    }

    private func time(of bar: ReadingPeriod.Bar) -> String {
        bar.seconds == 0 ? String(format: NSLocalizedString("stats_minutes", comment: ""), 0) : ReadingStatsView.duration(bar.seconds)
    }

    private func name(of bar: ReadingPeriod.Bar) -> String {
        ReadingStatsView.text(bar.interval.start, scope == .day ? "j" : scope == .year ? "LLLL" : "MMMd")
    }
}

private struct ReadingHistoryItem: Identifiable {
    let session: ReadingSession
    let book: Book

    var id: String { session.sessionID }
}

private enum ReadingHistoryLoadState {
    case loading
    case empty
    case loaded([ReadingHistoryItem])
    case failed
}

@ViewBuilder
func readingHistoryDestination(book: Book?) -> some View {
    ReadingHistoryView(book: book)
}


private struct ReadingHistoryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @State private var state: ReadingHistoryLoadState = .loading
    @State private var showPaywall = false
    @State private var paywallSource = ReadingSessionAnalytics.Source.readingHistoryPreview
    @State private var paceResult: ReadingPaceEstimateResult?

    private let book: Book?

    init(book: Book? = nil) {
        self.book = book
    }

    private var canAccessHistory: Bool {
        ReadingHistoryAccess.canAccess(hasProAccess: proPurchase.hasProAccess)
    }

    var body: some View {
        Group {
            if canAccessHistory {
                historyContent
            } else {
                lockedContent
            }
        }
        .background(AppColors.background.ignoresSafeArea())
        .toolbar(.visible, for: .navigationBar)
        .navigationTitle(book?.title ?? NSLocalizedString("reading_history_title", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.locale, AppAppearancePreferences.locale)
        .sheet(isPresented: $showPaywall) {
            PaywallView(analyticsSource: paywallSource.rawValue)
        }
        .task(id: proPurchase.hasProAccess) {
            guard canAccessHistory else { return }
            await loadHistory()
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        switch state {
        case .loading:
            historyStateView(
                icon: nil,
                title: NSLocalizedString("reading_history_loading", comment: ""),
                message: nil,
                showsProgress: true
            )

        case .empty:
            if book != nil {
                ScrollView {
                    VStack(spacing: 16) {
                        if let paceResult {
                            ReadingPaceEstimateCard(result: paceResult)
                        }
                        historyStateViewContent(
                            icon: "clock.badge.questionmark",
                            title: NSLocalizedString("reading_history_empty_title", comment: ""),
                            message: NSLocalizedString("reading_history_empty_body", comment: ""),
                            showsProgress: false
                        )
                    }
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 32)
                }
            } else {
                historyStateView(
                    icon: "clock.badge.questionmark",
                    title: NSLocalizedString("reading_history_empty_title", comment: ""),
                    message: NSLocalizedString("reading_history_empty_body", comment: ""),
                    showsProgress: false
                )
            }

        case .failed:
            ScrollView {
                VStack(spacing: 16) {
                    historyStateViewContent(
                        icon: "exclamationmark.triangle",
                        title: NSLocalizedString("reading_history_error_title", comment: ""),
                        message: NSLocalizedString("reading_history_error_body", comment: ""),
                        showsProgress: false
                    )

                    Button(NSLocalizedString("reading_history_retry", comment: "")) {
                        Task { await loadHistory() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.vertical, 32)
            }

        case let .loaded(items):
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 12) {
                    if let paceResult {
                        ReadingPaceEstimateCard(result: paceResult)
                    }
                    ForEach(items) { item in
                        historyRow(item)
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
        }
    }

    private var lockedContent: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(
                            colors: [
                                AppColors.accentBlue.opacity(colorScheme == .dark ? 0.28 : 0.14),
                                AppColors.accentTeal.opacity(colorScheme == .dark ? 0.24 : 0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(AppColors.accentBlue)
                }
                .frame(width: 64, height: 64)

                Text(NSLocalizedString(
                    book == nil ? "reading_history_locked_title" : "reading_prediction_locked_title",
                    comment: ""
                ))
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(AppColors.primaryText)
                .multilineTextAlignment(.center)

                Text(NSLocalizedString(
                    book == nil ? "reading_history_locked_body" : "reading_prediction_locked_body",
                    comment: ""
                ))
                .font(.system(size: 14))
                .foregroundColor(AppColors.secondaryText)
                .multilineTextAlignment(.center)
                .lineSpacing(3)

                VStack(spacing: 12) {
                    if book != nil {
                        predictionPreview
                        historyPreview
                    } else {
                        historyPreview
                        predictionPreview
                    }
                }

                Button {
                    let source = upgradeSource
                    paywallSource = source
                    Analytics.shared.log(.proUpgradeIntent(source: source))
                    showPaywall = true
                } label: {
                    Text(NSLocalizedString("stats_upgrade_pro", comment: ""))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(LinearGradient(
                            colors: [AppColors.accentBlue, AppColors.accentTeal],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
    }

    private var upgradeSource: ReadingSessionAnalytics.Source {
        book == nil ? .readingHistoryPreview : .readingPredictionPreview
    }

    private var historyPreview: some View {
        ReadingPremiumPreviewCard(
            icon: "clock.arrow.circlepath",
            title: NSLocalizedString("reading_history_preview_title", comment: ""),
            bodyText: NSLocalizedString("reading_history_preview_body", comment: "")
        )
    }

    private var predictionPreview: some View {
        ReadingPremiumPreviewCard(
            icon: "speedometer",
            title: NSLocalizedString("reading_prediction_preview_title", comment: ""),
            bodyText: NSLocalizedString("reading_prediction_preview_body", comment: "")
        )
    }

    private func historyStateView(
        icon: String?,
        title: String,
        message: String?,
        showsProgress: Bool
    ) -> some View {
        ScrollView {
            historyStateViewContent(
                icon: icon,
                title: title,
                message: message,
                showsProgress: showsProgress
            )
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 48)
        }
    }

    private func historyStateViewContent(
        icon: String?,
        title: String,
        message: String?,
        showsProgress: Bool
    ) -> some View {
        VStack(spacing: 12) {
            if showsProgress {
                ProgressView()
                    .controlSize(.large)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundColor(AppColors.tertiaryText)
            }

            Text(title)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(AppColors.primaryText)
                .multilineTextAlignment(.center)

            if let message {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundColor(AppColors.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func historyRow(_ item: ReadingHistoryItem) -> some View {
        if book == nil {
            NavigationLink {
                ReadingHistoryView(book: item.book)
            } label: {
                ReadingHistorySessionCard(item: item, showsDisclosure: true)
            }
            .buttonStyle(.plain)
        } else {
            ReadingHistorySessionCard(item: item, showsDisclosure: false)
        }
    }

    @MainActor
    private func loadHistory() async {
        state = .loading
        paceResult = nil

        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else {
            state = .failed
            return
        }

        do {
            let sessions: [ReadingSession]
            if let book {
                guard let bookId = book.id else {
                    state = .empty
                    return
                }
                sessions = try await appDelegate.app.readingSessions.recent(for: bookId, limit: 100)
            } else {
                sessions = try await appDelegate.app.readingSessions.recent(limit: 100)
            }

            let books = try await appDelegate.app.books.allOnce()
            var booksByID: [Book.Id: Book] = [:]
            for book in books {
                if let id = book.id {
                    booksByID[id] = book
                }
            }

            if let bookId = book?.id, let currentBook = booksByID[bookId] {
                paceResult = ReadingPaceCalculator.estimate(
                    sessions: sessions,
                    currentProgression: currentBook.progression
                )
            }

            let items = sessions.compactMap { session -> ReadingHistoryItem? in
                guard let book = booksByID[session.bookId] else { return nil }
                return ReadingHistoryItem(session: session, book: book)
            }

            state = items.isEmpty ? .empty : .loaded(items)
        } catch {
            state = .failed
        }
    }
}


private struct ReadingPremiumPreviewCard: View {
    let icon: String
    let title: String
    let bodyText: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(AppColors.accentBlue)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(AppColors.primaryText)

                Text(bodyText)
                    .font(.system(size: 13))
                    .foregroundColor(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
    }
}


private struct ReadingPaceEstimateCard: View {
    let result: ReadingPaceEstimateResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                NSLocalizedString("reading_pace_estimate_title", comment: ""),
                systemImage: "speedometer"
            )
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(AppColors.primaryText)

            switch result {
            case .insufficientData:
                Text(NSLocalizedString("reading_pace_insufficient_body", comment: ""))
                    .font(.system(size: 14))
                    .foregroundColor(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

            case let .estimate(estimate):
                Text(String(
                    format: NSLocalizedString("reading_pace_remaining_format", comment: ""),
                    Self.durationText(minutes: estimate.remainingActiveMinutes)
                ))
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(AppColors.primaryText)

                Text(String(
                    format: NSLocalizedString("reading_pace_velocity_format", comment: ""),
                    Self.formatPercent(estimate.progressPerActiveMinute)
                ))
                .font(.system(size: 13))
                .foregroundColor(AppColors.secondaryText)

                if let finishDate = estimate.approximateFinishDate {
                    Text(String(
                        format: NSLocalizedString("reading_pace_finish_format", comment: ""),
                        Self.formatFinishDate(finishDate)
                    ))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppColors.primaryText)
                }

                Text(NSLocalizedString("reading_pace_estimate_basis", comment: ""))
                    .font(.system(size: 12))
                    .foregroundColor(AppColors.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private static func durationText(minutes: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = minutes >= 60 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        var calendar = Calendar.current
        calendar.locale = AppAppearancePreferences.locale
        formatter.calendar = calendar
        return formatter.string(from: max(0, minutes) * 60) ?? "—"
    }

    private static func formatPercent(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? "0%"
    }

    private static func formatFinishDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

private struct ReadingHistorySessionCard: View {
    let item: ReadingHistoryItem
    let showsDisclosure: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            cover

            VStack(alignment: .leading, spacing: 7) {
                Text(item.book.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(AppColors.primaryText)
                    .lineLimit(2)

                Text(Self.formatDateTime(item.session.startedAt))
                    .font(.system(size: 12))
                    .foregroundColor(AppColors.secondaryText)

                Label(durationText, systemImage: "clock")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppColors.primaryText)

                Label(progressText, systemImage: "arrow.right.circle")
                    .font(.system(size: 13))
                    .foregroundColor(AppColors.secondaryText)

                Label(watchText, systemImage: "applewatch.watchface")
                    .font(.system(size: 13))
                    .foregroundColor(AppColors.secondaryText)
            }

            Spacer(minLength: 8)

            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(AppColors.tertiaryText)
                    .padding(.top, 4)
            }
        }
        .padding(14)
        .background(AppColors.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cover: some View {
        if let coverURL = item.book.cover?.url {
            AsyncImage(url: coverURL) { image in
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } placeholder: {
                coverPlaceholder
            }
            .frame(width: 44, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .clipped()
        } else {
            coverPlaceholder
                .frame(width: 44, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    private var coverPlaceholder: some View {
        GeneratedBookCoverView(title: item.book.title, author: item.book.authors)
    }

    private var durationText: String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = item.session.durationSeconds >= 3600
            ? [.hour, .minute]
            : (item.session.durationSeconds >= 60 ? [.minute, .second] : [.second])
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        var calendar = Calendar.current
        calendar.locale = AppAppearancePreferences.locale
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(item.session.durationSeconds))
            ?? ReadingStatsView.duration(item.session.durationSeconds)
    }

    private var progressText: String {
        let start = Self.formatPercent(item.session.startProgression)
        let end = Self.formatPercent(item.session.endProgression)
        let range = "\(start) → \(end)"

        guard item.session.progressDelta > 0.0001 else {
            return range
        }

        let delta = Self.formatPercent(item.session.progressDelta)
        return "\(range) · +\(delta)"
    }

    private var watchText: String {
        guard item.session.watchPageTurns > 0 else {
            return NSLocalizedString("reading_history_watch_none", comment: "")
        }
        return String(
            format: NSLocalizedString("reading_history_watch_turns", comment: ""),
            item.session.watchPageTurns
        )
    }

    private static func formatDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func formatPercent(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "0%"
    }
}

#Preview {
    ReadingStatsView()
}
