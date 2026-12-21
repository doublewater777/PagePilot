//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Widget Bundle Entry Point

@main
struct PagePilotWidgetBundle: WidgetBundle {
    var body: some Widget {
        PagePilotTodayReadingWidget()
        PagePilotShelfContinueWidget()
        PagePilotQuoteWidget()
        PagePilotReadingLiveActivityWidget()
    }
}

// MARK: - Shared Timeline Provider

private struct PagePilotWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: PagePilotWidgetSnapshot
    let coverImage: UIImage?
    let quoteIndex: Int
}

private struct PagePilotWidgetTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> PagePilotWidgetEntry {
        PagePilotWidgetEntry(
            date: Date(),
            snapshot: .placeholder(),
            coverImage: nil,
            quoteIndex: 0
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (PagePilotWidgetEntry) -> Void) {
        if context.isPreview {
            let loaded = PagePilotWidgetSharedStore.load()
            if let loaded {
                completion(makeEntry(date: Date(), snapshot: loaded, quoteIndex: 0))
            } else {
                completion(placeholder(in: context))
            }
            return
        }
        let snapshot = PagePilotWidgetSharedStore.load() ?? emptyLiveSnapshot()
        completion(makeEntry(date: Date(), snapshot: snapshot, quoteIndex: 0))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PagePilotWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = PagePilotWidgetSharedStore.load() ?? emptyLiveSnapshot()
        let coverImage = snapshot.hasBookCover ? loadCoverImage() : nil
        let calendar = Calendar.current
        let nextMidnight = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: 0, minute: 0, second: 5),
            matchingPolicy: .nextTime
        ) ?? now.addingTimeInterval(6 * 3600)

        var entries: [PagePilotWidgetEntry] = []
        let quoteCount = max(snapshot.quotes.count, WidgetEditorialCopy.fallbackQuotes(for: snapshot.languageCode).count)
        let steps = min(max(quoteCount, 1), 6)
        for index in 0..<steps {
            let entryDate = now.addingTimeInterval(Double(index) * 3600)
            if entryDate < nextMidnight {
                entries.append(
                    PagePilotWidgetEntry(
                        date: entryDate,
                        snapshot: snapshot,
                        coverImage: coverImage,
                        quoteIndex: index
                    )
                )
            }
        }
        if entries.isEmpty {
            entries.append(PagePilotWidgetEntry(date: now, snapshot: snapshot, coverImage: coverImage, quoteIndex: 0))
        }
        // Add a clean midnight entry so "Today" automatically resets to 0 when the calendar day turns.
        entries.append(
            PagePilotWidgetEntry(
                date: nextMidnight,
                snapshot: snapshot,
                coverImage: coverImage,
                quoteIndex: steps % max(quoteCount, 1)
            )
        )
        completion(Timeline(entries: entries, policy: .after(nextMidnight)))
    }

    private func makeEntry(date: Date, snapshot: PagePilotWidgetSnapshot, quoteIndex: Int) -> PagePilotWidgetEntry {
        PagePilotWidgetEntry(
            date: date,
            snapshot: snapshot,
            coverImage: snapshot.hasBookCover ? loadCoverImage() : nil,
            quoteIndex: quoteIndex
        )
    }

    private func loadCoverImage() -> UIImage? {
        guard let data = PagePilotWidgetSharedStore.loadCoverData() else { return nil }
        return UIImage(data: data)
    }

    private func emptyLiveSnapshot() -> PagePilotWidgetSnapshot {
        PagePilotWidgetSnapshot(
            todayReadingSeconds: 0,
            dailyGoalMinutes: 30,
            streakDays: 0,
            bookTitle: nil,
            bookAuthor: nil,
            bookProgression: 0,
            hasBookCover: false,
            quotes: [],
            languageCode: Locale.preferredLanguages.first ?? "en",
            updatedAt: Date()
        )
    }
}

// MARK: - Editorial Paper Palette & Localized Copy (GPT Direction 1)

private enum EditorialPaperPalette {
    static func paperTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.115, green: 0.106, blue: 0.098)
            : Color(red: 0.980, green: 0.968, blue: 0.945)
    }

    static func paperBottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.082, green: 0.075, blue: 0.068)
            : Color(red: 0.948, green: 0.929, blue: 0.896)
    }

    static func inkPrimary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.955, green: 0.935, blue: 0.900)
            : Color(red: 0.108, green: 0.100, blue: 0.092)
    }

    static func inkSecondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.700, green: 0.672, blue: 0.630)
            : Color(red: 0.365, green: 0.340, blue: 0.312)
    }

    static func track(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color(red: 0.12, green: 0.10, blue: 0.08).opacity(0.10)
    }

    static func cobaltLeading(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.37, green: 0.59, blue: 0.96)
            : Color(red: 0.16, green: 0.36, blue: 0.84)
    }

    static func cobaltTrailing(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.53, green: 0.73, blue: 1.00)
            : Color(red: 0.25, green: 0.47, blue: 0.93)
    }

    static func ctaBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.945, green: 0.922, blue: 0.882)
            : Color(red: 0.125, green: 0.118, blue: 0.110)
    }

    static func ctaForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.10, green: 0.09, blue: 0.08)
            : Color(red: 0.975, green: 0.960, blue: 0.935)
    }

    static func shelfTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.36, green: 0.24, blue: 0.15)
            : Color(red: 0.56, green: 0.38, blue: 0.23)
    }

    static func shelfMid(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.26, green: 0.165, blue: 0.10)
            : Color(red: 0.43, green: 0.27, blue: 0.155)
    }

    static func shelfDeep(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.17, green: 0.105, blue: 0.06)
            : Color(red: 0.30, green: 0.18, blue: 0.095)
    }

    static func linenLight(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.30, green: 0.27, blue: 0.23)
            : Color(red: 0.915, green: 0.882, blue: 0.818)
    }

    static func linenShadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.21, green: 0.185, blue: 0.155)
            : Color(red: 0.805, green: 0.760, blue: 0.678)
    }
}

private enum WidgetEditorialCopy {
    enum Lang {
        case zh, es, fr, de, en

        init(code: String) {
            let lower = code.lowercased()
            if lower.hasPrefix("zh") { self = .zh }
            else if lower.hasPrefix("es") { self = .es }
            else if lower.hasPrefix("fr") { self = .fr }
            else if lower.hasPrefix("de") { self = .de }
            else { self = .en }
        }
    }

    private static func lang(_ code: String) -> Lang { Lang(code: code) }

    static func todayGalleryName(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "今日阅读"
        case .es: return "Lectura de hoy"
        case .fr: return "Lecture du jour"
        case .de: return "Heute gelesen"
        case .en: return "Today’s Reading"
        }
    }

    static func todayGalleryDescription(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "随时查看今日阅读时长、目标进度与连续阅读天数。"
        case .es: return "Consulta tus minutos leídos hoy, meta diaria y racha."
        case .fr: return "Suivez votre temps de lecture quotidien et votre série."
        case .de: return "Sieh deine heutige Lesezeit, dein Tagesziel und deine Serie."
        case .en: return "Track today’s reading minutes, daily goal progress, and streak."
        }
    }

    static func shelfGalleryName(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "书架继续阅读"
        case .es: return "Seguir leyendo"
        case .fr: return "Reprendre la lecture"
        case .de: return "Weiterlesen"
        case .en: return "Continue Reading"
        }
    }

    static func shelfGalleryDescription(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "在桌面书架展示最近在读的书，轻点一键继续阅读。"
        case .es: return "Muestra tu libro actual en un estante y vuelve con un toque."
        case .fr: return "Affiche votre livre en cours sur une étagère pour reprendre vite."
        case .de: return "Zeigt dein aktuelles Buch im Regal für schnelles Weiterlesen."
        case .en: return "Keep your current book on a wooden shelf and resume in one tap."
        }
    }

    static func quoteGalleryName(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "书摘灵感"
        case .es: return "Citas guardadas"
        case .fr: return "Citations"
        case .de: return "Buchzitate"
        case .en: return "Book Quotes"
        }
    }

    static func quoteGalleryDescription(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "轮播你收藏的书摘高亮，让好句子留在桌面。"
        case .es: return "Rota tus pasajes subrayados favoritos en la pantalla de inicio."
        case .fr: return "Fait défiler vos passages surlignés préférés sur l’écran d’accueil."
        case .de: return "Zeigt deine gespeicherten Buchzitate im Wechsel auf dem Homescreen."
        case .en: return "Rotate through your saved book highlights on your Home Screen."
        }
    }

    static func minutesUnit(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "分钟"
        case .es: return "min"
        case .fr: return "min"
        case .de: return "Min."
        case .en: return "min"
        }
    }

    static func minutesShortUnit(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "分"
        case .es, .fr, .de, .en: return "m"
        }
    }

    static func streakText(days: Int, goalMinutes: Int, code: String) -> String {
        if days > 0 {
            switch lang(code) {
            case .zh: return "连续 \(days) 天"
            case .es: return "Racha de \(days) d"
            case .fr: return "Série \(days) j"
            case .de: return "\(days) Tage Serie"
            case .en: return "\(days)-day streak"
            }
        }
        switch lang(code) {
        case .zh: return "每日目标 \(goalMinutes) 分钟"
        case .es: return "Meta: \(goalMinutes) min"
        case .fr: return "Objectif : \(goalMinutes) min"
        case .de: return "Ziel: \(goalMinutes) Min."
        case .en: return "Goal \(goalMinutes) min"
        }
    }

    static func shelfMeta(percent: Int, todayMinutes: Int, todayUnderMinute: Bool, code: String) -> String {
        let minPart: String = {
            if todayUnderMinute {
                switch lang(code) {
                case .zh: return "今日 <1 分钟"
                case .es: return "Hoy <1 min"
                case .fr: return "Auj. <1 min"
                case .de: return "Heute <1 Min."
                case .en: return "Today <1 min"
                }
            }
            switch lang(code) {
            case .zh: return "今日 \(todayMinutes) 分钟"
            case .es: return "Hoy \(todayMinutes) min"
            case .fr: return "Auj. \(todayMinutes) min"
            case .de: return "Heute \(todayMinutes) Min."
            case .en: return "Today \(todayMinutes) min"
            }
        }()
        switch lang(code) {
        case .zh: return "读到 \(percent)% · \(minPart)"
        case .es: return "\(percent)% leído · \(minPart)"
        case .fr: return "\(percent)% lu · \(minPart)"
        case .de: return "\(percent)% gelesen · \(minPart)"
        case .en: return "\(percent)% read · \(minPart)"
        }
    }

    static func continueReadingButton(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "继续阅读"
        case .es: return "Seguir leyendo"
        case .fr: return "Continuer"
        case .de: return "Weiterlesen"
        case .en: return "Continue"
        }
    }

    static func openLibraryTitle(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "开启今日阅读"
        case .es: return "Empieza a leer"
        case .fr: return "Ouvrir la bibliothèque"
        case .de: return "Lesezeit starten"
        case .en: return "Start Reading"
        }
    }

    static func openLibrarySubtitle(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "从书房挑选一本书"
        case .es: return "Elige un libro de tu estante"
        case .fr: return "Choisissez un livre"
        case .de: return "Wähle ein Buch aus dem Regal"
        case .en: return "Pick a book from your desk"
        }
    }

    static func openLibraryButton(_ code: String) -> String {
        switch lang(code) {
        case .zh: return "打开书房"
        case .es: return "Abrir libros"
        case .fr: return "Ouvrir"
        case .de: return "Bücher öffnen"
        case .en: return "Open Desk"
        }
    }

    static func quoted(_ text: String, code: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("“") || trimmed.hasPrefix("「") || trimmed.hasPrefix("\"") || trimmed.hasPrefix("«") {
            return trimmed
        }
        switch lang(code) {
        case .fr: return "« \(trimmed) »"
        case .de: return "„\(trimmed)“"
        default: return "“\(trimmed)”"
        }
    }

    static func fallbackQuotes(for code: String) -> [PagePilotWidgetQuote] {
        switch lang(code) {
        case .zh:
            return [
                PagePilotWidgetQuote(id: "curated-zh-1", text: "凡是过去，皆为序章。", bookTitle: "暴风雨", author: "莎士比亚"),
                PagePilotWidgetQuote(id: "curated-zh-2", text: "读书不是为了雄辩和驳斥，而是为了权衡和思考。", bookTitle: "论读书", author: "培根"),
                PagePilotWidgetQuote(id: "curated-zh-3", text: "真正重要的东西，用眼睛是看不见的。", bookTitle: "小王子", author: "圣埃克苏佩里"),
            ]
        case .es:
            return [
                PagePilotWidgetQuote(id: "curated-es-1", text: "Lo pasado es prólogo.", bookTitle: "La tempestad", author: "Shakespeare"),
                PagePilotWidgetQuote(id: "curated-es-2", text: "Lo esencial es invisible a los ojos.", bookTitle: "El principito", author: "Saint-Exupéry"),
            ]
        case .fr:
            return [
                PagePilotWidgetQuote(id: "curated-fr-1", text: "On ne voit bien qu’avec le cœur.", bookTitle: "Le Petit Prince", author: "Saint-Exupéry"),
                PagePilotWidgetQuote(id: "curated-fr-2", text: "Le passé n’est que le prologue.", bookTitle: "La Tempête", author: "Shakespeare"),
            ]
        case .de:
            return [
                PagePilotWidgetQuote(id: "curated-de-1", text: "Man sieht nur mit dem Herzen gut.", bookTitle: "Der kleine Prinz", author: "Saint-Exupéry"),
                PagePilotWidgetQuote(id: "curated-de-2", text: "Was vergangen ist, ist Prolog.", bookTitle: "Der Sturm", author: "Shakespeare"),
            ]
        case .en:
            return [
                PagePilotWidgetQuote(id: "curated-en-1", text: "What’s past is prologue.", bookTitle: "The Tempest", author: "Shakespeare"),
                PagePilotWidgetQuote(id: "curated-en-2", text: "A room without books is like a body without a soul.", bookTitle: "Letters", author: "Cicero"),
                PagePilotWidgetQuote(id: "curated-en-3", text: "It is only with the heart that one can see rightly.", bookTitle: "The Little Prince", author: "Saint-Exupéry"),
            ]
        }
    }
}

private struct EditorialPaperBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    EditorialPaperPalette.paperTop(colorScheme),
                    EditorialPaperPalette.paperBottom(colorScheme),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Subtle archival daylight sheen
            RadialGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.035 : 0.45),
                    .clear,
                ],
                center: .topLeading,
                startRadius: 6,
                endRadius: 220
            )
        }
    }
}

// MARK: - Widget 1: Today Reading (GPT Direction 1 — Editorial Paper)

struct PagePilotTodayReadingWidget: Widget {
    static let kind = "PagePilotTodayReadingWidget"

    private var galleryLanguage: String {
        PagePilotWidgetSharedStore.load()?.languageCode ?? Locale.preferredLanguages.first ?? "zh-Hans"
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PagePilotWidgetTimelineProvider()) { entry in
            TodayReadingWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    EditorialPaperBackground()
                }
        }
        .configurationDisplayName(WidgetEditorialCopy.todayGalleryName(galleryLanguage))
        .description(WidgetEditorialCopy.todayGalleryDescription(galleryLanguage))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

private struct TodayReadingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: PagePilotWidgetEntry

    private var lang: String { entry.snapshot.languageCode }
    private var todaySeconds: Int { entry.snapshot.effectiveTodayReadingSeconds(now: entry.date) }
    private var todayMinutes: Int { todaySeconds / 60 }
    private var isUnderMinute: Bool { todaySeconds > 0 && todaySeconds < 60 }
    private var goalProgress: Double { entry.snapshot.effectiveGoalProgress(now: entry.date) }
    private var minutesNumberText: String { isUnderMinute ? "<1" : "\(todayMinutes)" }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                accessoryCircularBody
            case .accessoryRectangular:
                accessoryRectangularBody
            default:
                systemSmallBody
            }
        }
        .widgetURL(URL(string: "pagepilot://journal"))
    }

    private var systemSmallBody: some View {
        let visualProgress = todaySeconds > 0 ? max(goalProgress, 0.06) : 0.0

        return VStack(alignment: .leading, spacing: 0) {
            Text(WidgetEditorialCopy.todayGalleryName(lang))
                .font(.system(size: 14, weight: .medium, design: .serif))
                .foregroundStyle(EditorialPaperPalette.inkPrimary(colorScheme).opacity(0.86))
                .lineLimit(1)

            Spacer(minLength: 6)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(minutesNumberText)
                    .font(.system(size: isUnderMinute ? 34 : 40, weight: .semibold, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(EditorialPaperPalette.inkPrimary(colorScheme))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Text(WidgetEditorialCopy.minutesUnit(lang))
                    .font(.system(size: 15, weight: .medium, design: .serif))
                    .foregroundStyle(EditorialPaperPalette.inkPrimary(colorScheme).opacity(0.85))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(EditorialPaperPalette.track(colorScheme))
                    if visualProgress > 0 {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        EditorialPaperPalette.cobaltLeading(colorScheme),
                                        EditorialPaperPalette.cobaltTrailing(colorScheme),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, proxy.size.width * visualProgress))
                            .widgetAccentable()
                    }
                }
            }
            .frame(height: 6)

            Spacer(minLength: 10)

            Text(WidgetEditorialCopy.streakText(
                days: entry.snapshot.streakDays,
                goalMinutes: entry.snapshot.dailyGoalMinutes,
                code: lang
            ))
            .font(.system(size: 13.5, weight: .medium, design: .serif))
            .monospacedDigit()
            .foregroundStyle(EditorialPaperPalette.inkPrimary(colorScheme).opacity(0.84))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var accessoryCircularBody: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .stroke(.primary.opacity(0.20), lineWidth: 4)
                .padding(3)
            Circle()
                .trim(from: 0, to: max(goalProgress, todaySeconds > 0 ? 0.05 : 0))
                .stroke(.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(3)
                .widgetAccentable()
            VStack(spacing: -1) {
                Text(minutesNumberText)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(WidgetEditorialCopy.minutesShortUnit(lang))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var accessoryRectangularBody: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(WidgetEditorialCopy.todayGalleryName(lang))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(minutesNumberText)/\(entry.snapshot.dailyGoalMinutes)\(WidgetEditorialCopy.minutesShortUnit(lang))")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22))
                    Capsule()
                        .fill(.primary)
                        .frame(width: proxy.size.width * goalProgress)
                        .widgetAccentable()
                }
            }
            .frame(height: 5)
            Text(WidgetEditorialCopy.streakText(
                days: entry.snapshot.streakDays,
                goalMinutes: entry.snapshot.dailyGoalMinutes,
                code: lang
            ))
            .font(.system(size: 11, weight: .regular, design: .rounded))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Widget 2: Wooden Shelf Continue Reading (GPT Direction 1 — Editorial Paper)

struct PagePilotShelfContinueWidget: Widget {
    static let kind = "PagePilotShelfContinueWidget"

    private var galleryLanguage: String {
        PagePilotWidgetSharedStore.load()?.languageCode ?? Locale.preferredLanguages.first ?? "zh-Hans"
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PagePilotWidgetTimelineProvider()) { entry in
            ShelfContinueWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    EditorialPaperBackground()
                }
        }
        .contentMarginsDisabled()
        .configurationDisplayName(WidgetEditorialCopy.shelfGalleryName(galleryLanguage))
        .description(WidgetEditorialCopy.shelfGalleryDescription(galleryLanguage))
        .supportedFamilies([.systemMedium])
    }
}

private struct ShelfContinueWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: PagePilotWidgetEntry

    private var lang: String { entry.snapshot.languageCode }
    private var hasBook: Bool {
        guard let title = entry.snapshot.bookTitle?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !title.isEmpty
    }
    private var displayTitle: String {
        hasBook ? (entry.snapshot.bookTitle ?? "") : WidgetEditorialCopy.openLibraryTitle(lang)
    }
    private var percent: Int { Int((entry.snapshot.clampedBookProgression * 100).rounded()) }
    private var todaySeconds: Int { entry.snapshot.effectiveTodayReadingSeconds(now: entry.date) }
    private var subtitleText: String {
        if hasBook {
            return WidgetEditorialCopy.shelfMeta(
                percent: percent,
                todayMinutes: todaySeconds / 60,
                todayUnderMinute: todaySeconds > 0 && todaySeconds < 60,
                code: lang
            )
        }
        return WidgetEditorialCopy.openLibrarySubtitle(lang)
    }
    private var ctaText: String {
        hasBook ? WidgetEditorialCopy.continueReadingButton(lang) : WidgetEditorialCopy.openLibraryButton(lang)
    }
    private var deepLinkURL: URL? {
        URL(string: hasBook ? "pagepilot://continue" : "pagepilot://desk")
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Edge-to-edge walnut shelf plank
            WalnutShelfPlank(colorScheme: colorScheme)
                .frame(height: 22)

            // Main editorial content resting cleanly on the shelf
            HStack(alignment: .bottom, spacing: 18) {
                TactileHardcoverBook(
                    title: displayTitle,
                    coverImage: entry.coverImage,
                    colorScheme: colorScheme
                )
                .frame(width: 72, height: 102)
                .padding(.bottom, 16)

                VStack(alignment: .leading, spacing: 7) {
                    Text(displayTitle)
                        .font(.system(size: 21, weight: .semibold, design: .serif))
                        .foregroundStyle(EditorialPaperPalette.inkPrimary(colorScheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)

                    Text(subtitleText)
                        .font(.system(size: 12.5, weight: .regular, design: .serif))
                        .monospacedDigit()
                        .foregroundStyle(EditorialPaperPalette.inkSecondary(colorScheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    HStack(spacing: 5) {
                        Text(ctaText)
                            .font(.system(size: 13, weight: .medium, design: .serif))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(EditorialPaperPalette.ctaForeground(colorScheme))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(EditorialPaperPalette.ctaBackground(colorScheme))
                    )
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 26)
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .widgetURL(deepLinkURL)
    }
}

private struct WalnutShelfPlank: View {
    let colorScheme: ColorScheme

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    EditorialPaperPalette.shelfTop(colorScheme),
                    EditorialPaperPalette.shelfMid(colorScheme),
                    EditorialPaperPalette.shelfDeep(colorScheme),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Subtle sunlit walnut top bevel
            Rectangle()
                .fill(Color(red: 0.80, green: 0.62, blue: 0.44).opacity(colorScheme == .dark ? 0.20 : 0.42))
                .frame(height: 1)
            // Delicate wood grain whisper
            VStack(spacing: 4) {
                Rectangle()
                    .fill(Color.black.opacity(0.08))
                    .frame(height: 0.7)
                    .padding(.top, 6)
                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(height: 0.6)
                Rectangle()
                    .fill(Color.black.opacity(0.11))
                    .frame(height: 0.8)
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.16), radius: 5, x: 0, y: -1)
    }
}

private struct TactileHardcoverBook: View {
    let title: String
    let coverImage: UIImage?
    let colorScheme: ColorScheme

    var body: some View {
        ZStack(alignment: .bottom) {
            // Contact shadow resting directly on the walnut plank
            Ellipse()
                .fill(Color.black.opacity(colorScheme == .dark ? 0.55 : 0.36))
                .frame(width: 78, height: 8)
                .blur(radius: 3)
                .offset(x: -2, y: 3)

            // Book block
            ZStack(alignment: .leading) {
                if let coverImage {
                    Image(uiImage: coverImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 102)
                        .clipped()
                } else {
                    // Authentic linen clothbound hardcover fallback
                    ZStack {
                        LinearGradient(
                            colors: [
                                EditorialPaperPalette.linenLight(colorScheme),
                                EditorialPaperPalette.linenShadow(colorScheme),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(title)
                            .font(.system(size: 12.5, weight: .medium, design: .serif))
                            .foregroundStyle(
                                colorScheme == .dark
                                    ? Color(red: 0.94, green: 0.91, blue: 0.85)
                                    : Color(red: 0.18, green: 0.15, blue: 0.12)
                            )
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .minimumScaleFactor(0.72)
                            .padding(.leading, 13)
                            .padding(.trailing, 7)
                    }
                }

                // Bookbinding spine crease & light catch
                HStack(spacing: 0) {
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.24),
                            Color.black.opacity(0.08),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 7)

                    Rectangle()
                        .fill(Color.black.opacity(0.18))
                        .frame(width: 1)

                    Rectangle()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 1)
                }
            }
            .frame(width: 72, height: 102)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 2,
                    bottomLeadingRadius: 2,
                    bottomTrailingRadius: 4,
                    topTrailingRadius: 4
                )
            )
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 2,
                    bottomLeadingRadius: 2,
                    bottomTrailingRadius: 4,
                    topTrailingRadius: 4
                )
                .strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), lineWidth: 0.6)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.48 : 0.24), radius: 7, x: -5, y: 4)
        }
    }
}

// MARK: - Widget 3: Editorial Quote Card (GPT Direction 1 — Editorial Paper)

struct PagePilotQuoteWidget: Widget {
    static let kind = "PagePilotQuoteWidget"

    private var galleryLanguage: String {
        PagePilotWidgetSharedStore.load()?.languageCode ?? Locale.preferredLanguages.first ?? "zh-Hans"
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PagePilotWidgetTimelineProvider()) { entry in
            QuoteWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    EditorialPaperBackground()
                }
        }
        .configurationDisplayName(WidgetEditorialCopy.quoteGalleryName(galleryLanguage))
        .description(WidgetEditorialCopy.quoteGalleryDescription(galleryLanguage))
        .supportedFamilies([.systemMedium, .systemSmall])
    }
}

private struct QuoteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: PagePilotWidgetEntry

    private var lang: String { entry.snapshot.languageCode }

    private var quote: PagePilotWidgetQuote {
        let pool = entry.snapshot.quotes.isEmpty
            ? WidgetEditorialCopy.fallbackQuotes(for: lang)
            : entry.snapshot.quotes
        guard !pool.isEmpty else {
            return PagePilotWidgetQuote(id: "empty", text: "What’s past is prologue.", bookTitle: "The Tempest", author: "Shakespeare")
        }
        return pool[entry.quoteIndex % pool.count]
    }

    private var attribution: String {
        if let author = quote.author, !author.isEmpty {
            return "— \(author) · \(quote.bookTitle)"
        }
        return "— \(quote.bookTitle)"
    }

    var body: some View {
        let isSmall = family == .systemSmall

        HStack(alignment: .center, spacing: isSmall ? 10 : 16) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            EditorialPaperPalette.cobaltLeading(colorScheme),
                            EditorialPaperPalette.cobaltTrailing(colorScheme),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3)
                .padding(.vertical, isSmall ? 8 : 14)
                .widgetAccentable()

            VStack(alignment: isSmall ? .leading : .center, spacing: isSmall ? 8 : 10) {
                Text(WidgetEditorialCopy.quoted(quote.text, code: lang))
                    .font(.system(size: isSmall ? 14.5 : 19, weight: .medium, design: .serif))
                    .foregroundStyle(EditorialPaperPalette.inkPrimary(colorScheme))
                    .multilineTextAlignment(isSmall ? .leading : .center)
                    .lineSpacing(isSmall ? 3 : 4)
                    .lineLimit(isSmall ? 4 : 3)
                    .minimumScaleFactor(0.72)

                Text(attribution)
                    .font(.system(size: isSmall ? 11 : 12.5, weight: .regular, design: .serif))
                    .foregroundStyle(EditorialPaperPalette.inkSecondary(colorScheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: isSmall ? .leading : .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(URL(string: "pagepilot://journal"))
    }
}

// MARK: - Live Activity (Direction 2 — Quiet Progress Ring · Liquid Glass)

struct PagePilotReadingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingLiveActivityAttributes.self) { context in
            ReadingLiveActivityContent(context: context)
                .activityBackgroundTint(ReadingLiveActivityPalette.surface)
                .activitySystemActionForegroundColor(.white.opacity(0.88))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    QuietGlowProgressRing(
                        progression: context.state.progression,
                        size: 44,
                        lineWidth: 3.6,
                        fontSize: 11.5,
                        dimmed: false
                    )
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(context.state.title)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundStyle(.white.opacity(0.96))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 3) {
                            Text(ReadingLiveActivityCopy.tapToTurnPages)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(ReadingLiveActivityPalette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "book")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.94))
            } compactTrailing: {
                Text(percentText(context.state.progression))
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.95))
            } minimal: {
                QuietGlowProgressRing(
                    progression: context.state.progression,
                    size: 20,
                    lineWidth: 2.2,
                    fontSize: 0,
                    dimmed: false
                )
            }
            .keylineTint(ReadingLiveActivityPalette.arcBright)
        }
        .pagePilotSupplementalActivityFamilies()
    }
}

private extension ActivityConfiguration {
    func pagePilotSupplementalActivityFamilies() -> some WidgetConfiguration {
        if #available(iOSApplicationExtension 18.0, *) { return supplementalActivityFamilies([.small]) }
        return self
    }
}

private enum ReadingLiveActivityPalette {
    static let surface = Color(red: 0.055, green: 0.075, blue: 0.118).opacity(0.90)
    static let arcStart = Color(red: 0.30, green: 0.49, blue: 0.85)
    static let arcBright = Color(red: 0.53, green: 0.72, blue: 1.00)
    static let endpointCore = Color(red: 0.88, green: 0.94, blue: 1.00)
    static let secondaryText = Color(red: 0.62, green: 0.67, blue: 0.76)
}

private enum ReadingLiveActivityCopy {
    private static var languageCode: String {
        PagePilotWidgetSharedStore.load()?.languageCode.lowercased()
            ?? Locale.preferredLanguages.first?.lowercased()
            ?? "en"
    }

    static var tapToTurnPages: String {
        let lang = languageCode
        if lang.hasPrefix("zh") { return "轻点打开翻页" }
        if lang.hasPrefix("es") { return "Toca para pasar página" }
        if lang.hasPrefix("fr") { return "Toucher pour tourner" }
        if lang.hasPrefix("de") { return "Tippen zum Blättern" }
        return "Tap to turn pages"
    }

    static var resumeReading: String {
        let lang = languageCode
        if lang.hasPrefix("zh") { return "轻点回到阅读" }
        if lang.hasPrefix("es") { return "Toca para volver" }
        if lang.hasPrefix("fr") { return "Toucher pour lire" }
        if lang.hasPrefix("de") { return "Tippen zum Lesen" }
        return "Tap to resume"
    }
}

private struct ReadingLiveActivityContent: View {
    let context: ActivityViewContext<ReadingLiveActivityAttributes>

    var body: some View {
        if #available(iOSApplicationExtension 18.0, *) {
            ReadingLiveActivityAdaptiveContent(context: context)
        } else {
            ReadingLiveActivityMediumView(context: context)
        }
    }
}

@available(iOSApplicationExtension 18.0, *)
private struct ReadingLiveActivityAdaptiveContent: View {
    @Environment(\.activityFamily) private var activityFamily
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    let context: ActivityViewContext<ReadingLiveActivityAttributes>

    var body: some View {
        switch activityFamily {
        case .small:
            // Apple Watch Smart Stack — Direction 2: Quiet Progress Ring · Liquid Glass
            HStack(alignment: .center, spacing: 11) {
                QuietGlowProgressRing(
                    progression: context.state.progression,
                    size: 42,
                    lineWidth: 3.4,
                    fontSize: 11.5,
                    dimmed: isLuminanceReduced
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(context.state.title)
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.52 : 0.96))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 3) {
                        Text(ReadingLiveActivityCopy.tapToTurnPages)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(ReadingLiveActivityPalette.secondaryText.opacity(isLuminanceReduced ? 0.50 : 0.92))
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        case .medium:
            ReadingLiveActivityMediumView(context: context)
        @unknown default:
            ReadingLiveActivityMediumView(context: context)
        }
    }
}

private struct ReadingLiveActivityMediumView: View {
    let context: ActivityViewContext<ReadingLiveActivityAttributes>

    var body: some View {
        HStack(alignment: .center, spacing: 15) {
            QuietGlowProgressRing(
                progression: context.state.progression,
                size: 48,
                lineWidth: 3.8,
                fontSize: 12.5,
                dimmed: false
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(context.state.title)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 4) {
                    Text(ReadingLiveActivityCopy.resumeReading)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 13.5, weight: .regular, design: .rounded))
                .foregroundStyle(ReadingLiveActivityPalette.secondaryText)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.16), .white.opacity(0.03)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        )
    }
}

/// Direction 2 signature ice-blue progress ring with luminous endpoint dot.
private struct QuietGlowProgressRing: View {
    let progression: Double
    let size: CGFloat
    let lineWidth: CGFloat
    let fontSize: CGFloat
    let dimmed: Bool

    private var value: Double { clamped(progression) }
    private var visibleArc: Double { max(value, 0.02) }
    private var radius: CGFloat { (size - lineWidth) / 2 }
    private var endAngleRadians: Double { (-90.0 + visibleArc * 360.0) * .pi / 180.0 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(dimmed ? 0.09 : 0.14), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: visibleArc)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            ReadingLiveActivityPalette.arcStart.opacity(dimmed ? 0.42 : 0.92),
                            ReadingLiveActivityPalette.arcBright.opacity(dimmed ? 0.52 : 1.0),
                        ]),
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(max(visibleArc * 360, 12))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            // Luminous arc tip dot
            if !dimmed {
                Circle()
                    .fill(ReadingLiveActivityPalette.endpointCore)
                    .frame(width: lineWidth * 1.15, height: lineWidth * 1.15)
                    .shadow(color: ReadingLiveActivityPalette.arcBright.opacity(0.85), radius: lineWidth * 0.9)
                    .offset(
                        x: CGFloat(cos(endAngleRadians)) * radius,
                        y: CGFloat(sin(endAngleRadians)) * radius
                    )
            }

            if fontSize > 0 {
                Text(percentText(value))
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(dimmed ? 0.52 : 0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .padding(.horizontal, 3)
            }
        }
        .frame(width: size, height: size)
    }
}

private func clamped(_ value: Double) -> Double { min(max(value, 0.0), 1.0) }
private func percentText(_ value: Double) -> String { String(format: "%.0f%%", clamped(value) * 100) }
