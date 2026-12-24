import XCTest
@testable import PagePilot

final class ReadingReminderPolicyTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        return calendar
    }()

    private let reader = ReadingFacts(hasRead: true, hasReadToday: true, streak: 5, weekSeconds: 5_000, weekDays: 3,
                                      title: "Walden", progress: 0.4, hasQuotes: true)

    /// Wednesday, December 16, 2026
    private func noon(_ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: hour))!
    }

    private func plan(_ facts: ReadingFacts, isAgreed: Bool = true, now: Date? = nil) -> [(day: Int, kind: ReadingReminder.Kind)] {
        ReadingReminderPolicy.plan(facts, hour: 21, minute: 0, isAgreed: isAgreed, now: now ?? noon(), calendar: calendar).map {
            XCTAssertEqual(calendar.component(.hour, from: $0.date), 21)
            return (calendar.component(.day, from: $0.date), $0.kind)
        }
    }

    func testPlanSaysSomethingElseEveryEveningAndStopsAfterTwoWeeks() {
        let evenings = plan(reader)
        XCTAssertEqual(evenings.map(\.day), [17, 18, 19, 20, 21, 22, 23, 26, 30], "Today is done already")
        XCTAssertEqual(evenings.first?.kind, .streak)
        XCTAssertEqual(evenings.first { $0.day == 20 }?.kind, .recap, "The last evening of the week")
        XCTAssertEqual(evenings.last?.kind, .farewell)
        let others = evenings.filter { ![17, 20, 30].contains($0.day) }.map(\.kind)
        XCTAssertEqual(Set(others.map(\.rawValue)), ["book", "quote"])
        XCTAssertNotEqual(others[0], others[1])
    }

    func testPlanRemindsTodayOnlyWhileNobodyHasRead() {
        var facts = reader
        facts.hasReadToday = false
        XCTAssertEqual(plan(facts).first?.day, 16)
        XCTAssertEqual(plan(facts).first?.kind, .streak)
        XCTAssertEqual(plan(facts)[1].kind == .streak, false, "Tomorrow there is no streak left")
        XCTAssertEqual(plan(facts, now: noon(22)).first?.day, 17)
        facts.streak = 1
        XCTAssertFalse(plan(facts).contains { $0.kind == .streak })
    }

    func testPlanStaysQuietWithoutPermission() {
        var facts = reader
        facts.hasReadToday = false
        XCTAssertEqual(plan(facts, isAgreed: false).map(\.day), [16, 17, 19, 23])
        XCTAssertEqual(plan(facts, isAgreed: false, now: noon(19)).map(\.day), [17, 19, 23], "Not so soon after a visit")
    }

    func testPlanForPeopleWithLittleToSay() {
        XCTAssertEqual(plan(ReadingFacts()).map(\.day), [16, 17, 19, 23], "Not the same words every evening")
        XCTAssertEqual(Set(plan(ReadingFacts()).map(\.kind.rawValue)), ["firstPage"])
        var facts = ReadingFacts(hasRead: true, weekSeconds: 599)
        XCTAssertEqual(Set(plan(facts).dropLast().map(\.kind.rawValue)), ["desk"], "A week of a few minutes is no recap")
        facts.title = "Walden"
        XCTAssertEqual(Set(plan(facts).dropLast().map(\.kind.rawValue)), ["book", "desk"])
    }

    func testReminderWordsInEveryLanguage() throws {
        for language in ["zh-Hans", "en", "de", "fr", "es"] {
            let bundle = try XCTUnwrap(Bundle.main.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:)))
            func words(_ kind: ReadingReminder.Kind, _ facts: ReadingFacts) -> (title: String, body: String) {
                ReadingReminderPolicy.words(for: kind, facts, quote: "A line", bundle: bundle, locale: Locale(identifier: language))
            }
            for kind in [ReadingReminder.Kind.streak, .book, .quote, .desk, .firstPage, .recap, .farewell] {
                let words = words(kind, reader)
                for text in [words.title, words.body] {
                    XCTAssertFalse(text.isEmpty || text.contains("_") || text.contains("%@") || text.contains("%d"), "\(language) \(kind): \(text)")
                }
            }
            XCTAssertTrue(words(.streak, reader).title.contains("5"))
            XCTAssertTrue(words(.streak, reader).body.contains("6"))
            XCTAssertTrue(words(.book, reader).body.contains("40"))
            var facts = reader
            facts.progress = 0.9
            XCTAssertTrue(words(.book, facts).body.contains("10"), "Near the end the rest counts")
            facts.progress = 1
            XCTAssertFalse(words(.book, facts).body.contains(where: ("0"..."9").contains))
        }
    }

    func testSuggestedTimeIsTheHalfHourAtWhichPeopleReadNow() {
        func suggested(_ hour: Int, _ minute: Int) -> [Int] {
            let time = ReadingReminderPolicy.suggestedTime(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: noon())!, calendar: calendar)
            return [time.hour, time.minute]
        }
        XCTAssertEqual(suggested(21, 12), [21, 0])
        XCTAssertEqual(suggested(21, 47), [21, 30])
        XCTAssertEqual(suggested(23, 5), [22, 30])
        XCTAssertEqual(suggested(1, 30), [22, 30])
        XCTAssertEqual(suggested(5, 40), [7, 0])
    }

    func testDeskAsksAboutTheReminderOnlyAfterReadingAndNeverTwiceOnOneDay() {
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        func day(_ ago: Int) -> Date { today.addingTimeInterval(TimeInterval(-86_400 * ago)) }
        func asks(enabled: Bool = true, undecided: Bool = true, seconds: Int = 300, on days: [Date] = []) -> Bool {
            ReadingReminderPolicy.shouldAsk(
                isEnabled: enabled, isUndecided: undecided, todayReadingSeconds: seconds, askedOn: days, today: today
            )
        }
        XCTAssertTrue(asks())
        XCTAssertTrue(asks(on: [day(4), day(1)]))
        XCTAssertFalse(asks(seconds: 299))
        XCTAssertFalse(asks(on: [today]))
        XCTAssertFalse(asks(on: [day(9), day(4), day(1)]))
        XCTAssertFalse(asks(enabled: false))
        XCTAssertFalse(asks(undecided: false))
    }

    func testIdentifierIsStable() {
        XCTAssertEqual(ReadingReminderPolicy.identifier, "pagepilot.reading.reminder")
    }

    func testTrialEndingReminderHonorsPreferredLeadDaysAndLateCancelFallback() {
        let end = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 15, minute: 0))!

        // User chose 3 days before a 7-day trial ends -> Dec 28 10:00
        let threeDaysBefore = TrialEndingReminderPolicy.fireDate(
            endingAt: end, totalDays: 7, preferredLeadDays: 3, calendar: calendar
        )
        XCTAssertEqual(calendar.component(.day, from: threeDaysBefore!), 28)
        XCTAssertEqual(calendar.component(.hour, from: threeDaysBefore!), 10)

        // User chose 1 day before -> Dec 30 10:00
        let oneDayBefore = TrialEndingReminderPolicy.fireDate(
            endingAt: end, totalDays: 7, preferredLeadDays: 1, calendar: calendar
        )
        XCTAssertEqual(calendar.component(.day, from: oneDayBefore!), 30)

        // Late cancel on Dec 29 (3-day window passed) -> falls back to 1 day before (Dec 30 10:00)
        let nowLateCancel = calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12, minute: 0))!
        let fallbackDate = TrialEndingReminderPolicy.fireDate(
            endingAt: end, totalDays: 7, preferredLeadDays: 3, calendar: calendar, now: nowLateCancel
        )
        XCTAssertEqual(calendar.component(.day, from: fallbackDate!), 30)
    }
}
