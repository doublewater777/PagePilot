import UIKit
import UserNotifications

struct ReadingFacts {
    var hasRead = false
    var hasReadToday = false
    var streak = 0
    var weekSeconds = 0
    var weekDays = 0
    var title: String?
    var progress = 0.0
    var hasQuotes = false
}

struct ReadingReminder: Equatable {
    enum Kind: String { case streak, book, quote, desk, firstPage, recap, farewell }

    let date: Date
    let kind: Kind
}

enum ReadingReminderPolicy {
    static let identifier = "pagepilot.reading.reminder"
    static let lastDay = 14
    static let questionMinimumReadingSeconds = 5 * 60
    static let questionMostDays = 3

    static func plan(_ facts: ReadingFacts, hour: Int, minute: Int, isAgreed: Bool, now: Date, calendar: Calendar = .current) -> [ReadingReminder] {
        let today = calendar.startOfDay(for: now)
        let weekEnd = calendar.dateInterval(of: .weekOfYear, for: now)?.end
        let earliest = isAgreed ? now : now.addingTimeInterval(3 * 3600)
        return (isAgreed && facts.hasRead ? Array(0...7) + [10, lastDay] : [0, 1, 3, 7]).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), date > earliest else { return nil }
            let kind: ReadingReminder.Kind
            if facts.weekSeconds >= 600, calendar.date(byAdding: .day, value: 1, to: day) == weekEnd {
                kind = .recap
            } else if offset == 0, facts.hasReadToday {
                return nil
            } else if offset == lastDay {
                kind = .farewell
            } else if !facts.hasRead {
                kind = .firstPage
            } else if facts.streak >= 2, offset == (facts.hasReadToday ? 1 : 0) {
                kind = .streak
            } else {
                let own: [ReadingReminder.Kind] = (facts.title == nil ? [] : [.book]) + (facts.hasQuotes ? [.quote] : [])
                let kinds = own.count == 2 ? own : own + [.desk]
                kind = kinds[number(of: day, calendar) % kinds.count]
            }
            return ReadingReminder(date: date, kind: kind)
        }
    }

    static func number(of day: Date, _ calendar: Calendar = .current) -> Int {
        calendar.ordinality(of: .day, in: .era, for: day) ?? 0
    }

    static func words(for kind: ReadingReminder.Kind, _ facts: ReadingFacts, quote: String? = nil, bundle: Bundle = .main,
                      locale: Locale = AppAppearancePreferences.locale) -> (title: String, body: String) {
        func text(_ key: String) -> String { bundle.localizedString(forKey: key, value: nil, table: nil) }
        func percent(_ part: Double) -> String { max(0.01, part).formatted(.percent.precision(.fractionLength(0)).locale(locale)) }
        switch kind {
        case .streak:
            return (String(format: text("journal_streak_format"), facts.streak), String(format: text("reminder_streak_body"), facts.streak + 1))
        case .book:
            let body = facts.progress >= ContinueReadingSelector.finishedProgressThreshold ? text("reminder_finished_body")
                : facts.progress >= 0.85 ? String(format: text("reminder_near_end_body"), percent(1 - facts.progress))
                : String(format: text("reminder_book_body"), percent(facts.progress))
            return (facts.title ?? "", body)
        case .quote: return (text("reminder_quote_title"), quote ?? "")
        case .desk: return (text("reminder_desk_title"), text("reminder_desk_body"))
        case .firstPage: return (text("reminder_first_title"), text("reminder_first_body"))
        case .recap:
            return (String(format: text("reminder_recap_title"), ReadingStatsView.duration(facts.weekSeconds, bundle: bundle)),
                    facts.weekDays == 1 ? text("reminder_recap_one_day") : String(format: text("reminder_recap_days"), facts.weekDays))
        case .farewell: return (text("reminder_farewell_title"), text("reminder_farewell_body"))
        }
    }

    static func shouldAsk(isEnabled: Bool, isUndecided: Bool, todayReadingSeconds: Int, askedOn days: [Date], today: Date) -> Bool {
        isEnabled && isUndecided && todayReadingSeconds >= questionMinimumReadingSeconds
            && days.count < questionMostDays && !days.contains(today)
    }

    static func suggestedTime(_ now: Date, calendar: Calendar = .current) -> (hour: Int, minute: Int) {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let hour = parts.hour ?? ReadingPreferences.defaultReminderHour
        return hour < 5 || hour > 22 ? (22, 30) : hour < 7 ? (7, 0) : (hour, (parts.minute ?? 0) < 30 ? 0 : 30)
    }
}

enum TrialEndingReminderPolicy {
    static let identifier = "pagepilot.trial.ending.reminder"
    static let cancelledOfferKind = "trial_cancelled_offer"
    static let leadDayOptions = [1, 2, 3]

    static func totalDays(for period: PaywallTrialPeriod) -> Int {
        switch period.unit {
        case .day: return period.totalValue
        case .week: return period.totalValue * 7
        case .month: return period.totalValue * 30
        case .year: return period.totalValue * 365
        }
    }

    static func leadDays(ofTrial days: Int, preferred: Int? = nil) -> Int {
        let defaultLead = days >= 4 ? 2 : 1
        guard let preferred, preferred >= 1 else { return defaultLead }
        let maxLead = max(1, days - 1)
        return min(preferred, maxLead)
    }

    static func fireDate(
        endingAt end: Date,
        totalDays: Int,
        preferredLeadDays: Int? = nil,
        calendar: Calendar = .current,
        now: Date? = nil
    ) -> Date? {
        guard totalDays >= 2 else { return nil }
        let lead = leadDays(ofTrial: totalDays, preferred: preferredLeadDays)
        if let day = calendar.date(byAdding: .day, value: -lead, to: end),
           let candidate = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) {
            if let now {
                if candidate > now { return candidate }
            } else {
                return candidate
            }
        }
        // If the preferred reminder window has already passed (e.g. user cancelled late in the trial),
        // fall back to 1 day before expiry at 10:00 if still in the future.
        guard let now, lead > 1,
              let fallbackDay = calendar.date(byAdding: .day, value: -1, to: end),
              let fallback = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: fallbackDay),
              fallback > now else {
            return nil
        }
        return fallback
    }
}

@MainActor
final class ReadingReminderScheduler {
    static let shared = ReadingReminderScheduler()
    static let wantsTrialReminderKey = "pagepilot_wants_trial_reminder"
    static let trialReminderLeadDaysKey = "pagepilot_trial_reminder_lead_days"
    private static let questionDaysKey = "reading_reminder_question_days"
    private static let identifiers = [ReadingReminderPolicy.identifier]
        + (0...ReadingReminderPolicy.lastDay).map { "\(ReadingReminderPolicy.identifier).\($0)" }

    nonisolated private init() {}

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }
    private let covers = CoverImageLoader()
    private var planning: Task<Void, Never>?

    var wantsTrialReminder: Bool {
        UserDefaults.standard.object(forKey: Self.wantsTrialReminderKey) as? Bool ?? true
    }

    var preferredTrialReminderLeadDays: Int {
        let stored = UserDefaults.standard.integer(forKey: Self.trialReminderLeadDaysKey)
        return stored >= 1 ? stored : 2
    }

    func setPreferredTrialReminderLeadDays(_ days: Int) {
        UserDefaults.standard.set(max(1, min(days, 3)), forKey: Self.trialReminderLeadDaysKey)
    }

    @discardableResult
    func requestAuthorization(source: String) async -> Bool {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        Analytics.shared.log(.notificationPermissionAnswered(granted: granted, source: source))
        return granted
    }

    func requestAuthorizationIfUndecided(source: String) async {
        if await isUndecided { await requestAuthorization(source: source) }
    }

    func shouldAskNow(todayReadingSeconds: Int) async -> Bool {
        let days = UserDefaults.standard.array(forKey: Self.questionDaysKey) as? [Date] ?? []
        let today = Calendar.current.startOfDay(for: Date())
        guard ReadingReminderPolicy.shouldAsk(
            isEnabled: ReadingPreferences.reminderEnabled, isUndecided: await isUndecided,
            todayReadingSeconds: todayReadingSeconds, askedOn: days, today: today
        ) else { return false }
        UserDefaults.standard.set(days + [today], forKey: Self.questionDaysKey)
        return true
    }

    private var isUndecided: Bool {
        get async { [.notDetermined, .provisional].contains(await center.notificationSettings().authorizationStatus) }
    }

    func answer(_ wantsReminder: Bool, hour: Int, minute: Int) async {
        var enabled = wantsReminder
        if wantsReminder {
            enabled = await requestAuthorization(source: "desk_question")
            ReadingPreferences.reminderHour = hour
            ReadingPreferences.reminderMinute = minute
        }
        ReadingPreferences.reminderEnabled = enabled
        await reschedule()
    }

    func reschedule() async {
        let earlier = planning
        let task = Task {
            await earlier?.value
            await plan()
        }
        planning = task
        await task.value
    }

    private func plan() async {
        let status = await center.notificationSettings().authorizationStatus
        guard ReadingPreferences.reminderEnabled, status != .denied else { return cancelAll() }
        if status == .notDetermined { _ = try? await center.requestAuthorization(options: [.alert, .sound, .provisional]) }

        let (facts, deskBook, quotes) = await facts()
        let reminders = ReadingReminderPolicy.plan(
            facts, hour: ReadingPreferences.reminderHour, minute: ReadingPreferences.reminderMinute,
            isAgreed: status == .authorized, now: Date()
        )
        var requests: [UNNotificationRequest] = []
        for (index, reminder) in reminders.enumerated() {
            let quote = reminder.kind == .quote ? quotes[ReadingReminderPolicy.number(of: reminder.date) / 2 % quotes.count] : nil
            let words = ReadingReminderPolicy.words(for: reminder.kind, facts, quote: quote?.line)
            let content = UNMutableNotificationContent()
            content.title = words.title
            content.body = words.body
            content.sound = .default
            content.threadIdentifier = ReadingReminderPolicy.identifier
            content.userInfo = ["kind": reminder.kind.rawValue]
            if [.streak, .book, .quote, .desk].contains(reminder.kind), let book = quote?.book ?? deskBook {
                if let cover = await cover(of: book) { content.attachments = [cover] }
                if book.progression < ContinueReadingSelector.finishedProgressThreshold { content.userInfo["book"] = book.id?.rawValue }
            }
            requests.append(request(content, at: reminder.date, identifier: "\(ReadingReminderPolicy.identifier).\(index)"))
        }
        cancelAll()
        for request in requests { try? await center.add(request) }
    }

    private func facts() async -> (ReadingFacts, deskBook: Book?, quotes: [(line: String, book: Book)]) {
        let store = ReadingStatsStore.shared
        let stats = store.snapshot(for: .summary)
        let week = ReadingPeriod(scope: .week, date: Date(), days: stats.dailyStats)
        var facts = ReadingFacts(
            hasRead: stats.totalSeconds >= ReadingStatsStore.minimumStreakDaySeconds,
            hasReadToday: store.todayReadingSeconds() >= ReadingStatsStore.minimumStreakDaySeconds,
            streak: stats.currentStreakDays, weekSeconds: week.totalSeconds, weekDays: week.daysRead
        )
        guard let app = AppModule.shared else { return (facts, nil, []) }
        let books = (try? await app.books.allOnce()) ?? []
        let book = ContinueReadingSelector.select(from: books, lastReadIds: LastReadBooks.orderedIds)
        if let book, book.progression > 0 {
            let format = book.title.contains("《") ? "%@" : NSLocalizedString("reminder_book_title", comment: "")
            facts.title = String(format: format, book.title)
            facts.progress = book.progression
        }
        let quotes = ((try? await app.highlightRepository.allOnce(for: nil)) ?? []).compactMap { highlight -> (line: String, book: Book)? in
            guard let line = highlight.locator.text.highlight?.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                  (8...140).contains(line.count), let book = books.first(where: { $0.id == highlight.bookId }) else { return nil }
            return (line, book)
        }
        facts.hasQuotes = !quotes.isEmpty
        return (facts, book, quotes)
    }

    private func cover(of book: Book) async -> UNNotificationAttachment? {
        guard let id = book.id?.rawValue, let cover = book.cover?.url,
              let picture = await covers.load(url: cover, bookId: id, maxPixelSize: 480)?.jpegData(compressionQuality: 0.8) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        guard (try? picture.write(to: url)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "cover", url: url)
    }

    private func request(_ content: UNNotificationContent, at date: Date, identifier: String) -> UNNotificationRequest {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    func cancelAll() { center.removePendingNotificationRequests(withIdentifiers: Self.identifiers) }
    func removeDelivered() { center.removeDeliveredNotifications(withIdentifiers: Self.identifiers) }

    @discardableResult
    func refreshTrialReminder(_ status: ProSubscriptionStatus) async -> Bool {
        guard status != .empty else { return false }
        let isCancelledTrial = status.isInTrial && !status.willRenew
        let shouldRemind = status.isInTrial && (wantsTrialReminder || isCancelledTrial)
        let now = Date()
        guard shouldRemind, let end = status.expirationDate, end > now else {
            center.removePendingNotificationRequests(withIdentifiers: [TrialEndingReminderPolicy.identifier])
            return false
        }
        let totalDays: Int = {
            if let start = status.startDate {
                return max(2, Int((end.timeIntervalSince(start) / 86400).rounded()))
            }
            return 7
        }()
        guard let date = TrialEndingReminderPolicy.fireDate(
            endingAt: end,
            totalDays: totalDays,
            preferredLeadDays: preferredTrialReminderLeadDays,
            now: now
        ) else {
            center.removePendingNotificationRequests(withIdentifiers: [TrialEndingReminderPolicy.identifier])
            return false
        }
        guard await center.notificationSettings().authorizationStatus != .denied else { return false }

        let content = UNMutableNotificationContent()
        if isCancelledTrial {
            content.title = String(format: NSLocalizedString("pro_trial_cancelled_notice_title", comment: ""), end.dayText)
            content.body = NSLocalizedString("pro_trial_cancelled_notice_body", comment: "")
            content.userInfo = ["kind": TrialEndingReminderPolicy.cancelledOfferKind]
        } else {
            guard let start = status.startDate,
                  let price = ProPurchaseManager.shared.pricePhrase(of: status.productID) else { return false }
            let seconds = ReadingPeriod.reading(since: start, in: ReadingStatsStore.shared.snapshot(for: .summary).dailyStats).seconds
            content.title = String(format: NSLocalizedString("pro_trial_until", comment: ""), end.dayText)
            content.body = seconds < 600
                ? String(format: NSLocalizedString("pro_trial_notice", comment: ""), price)
                : String(format: NSLocalizedString("pro_trial_notice_reading", comment: ""), price, ReadingStatsView.duration(seconds))
            content.userInfo = ["kind": "trial"]
        }
        content.sound = .default
        return (try? await center.add(request(content, at: date, identifier: TrialEndingReminderPolicy.identifier))) != nil
    }
}

extension Date {
    var dayText: String {
        ReadingStatsView.text(self, Calendar.current.isDate(self, equalTo: Date(), toGranularity: .year) ? "MMMMd" : "yMMMMd")
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }
}
