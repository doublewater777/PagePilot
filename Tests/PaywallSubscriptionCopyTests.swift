import Foundation
import StoreKit
import XCTest
@testable import PagePilot

final class PaywallSubscriptionCopyTests: XCTestCase {
    private let threeDays = PaywallTrialPeriod(value: 3, unit: .day, periodCount: 1)
    private let sevenDays = PaywallTrialPeriod(value: 7, unit: .day, periodCount: 1)
    private let oneWeek = PaywallTrialPeriod(value: 1, unit: .week, periodCount: 1)
    private let oneMonth = PaywallTrialPeriod(value: 1, unit: .month, periodCount: 1)
    private let monthlyBillingPeriod = PaywallBillingPeriod(value: 1, unit: .month)
    private let yearlyBillingPeriod = PaywallBillingPeriod(value: 1, unit: .year)

    func testYearlyTrialDisclosureIncludesDurationPriceAndAutoRenew() throws {
        let english = try localizedBundle("en")
        let chinese = try localizedBundle("zh-Hans")

        let enText = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            bundle: english
        )
        XCTAssertEqual(
            enText,
            "Nothing to pay today. 7-day free trial, then $4.99/year. Automatically renews unless canceled in App Store subscription settings."
        )

        let zhText = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "¥28",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            bundle: chinese
        )
        XCTAssertEqual(
            zhText,
            "今天不扣费，7 天后 ¥28/年，自动续订，随时可取消"
        )
    }

    func testYearlyTrialDisclosureUsesStoreKitMonthInsteadOfSevenDays() throws {
        let english = try localizedBundle("en")
        let text = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: oneMonth,
            billingPeriod: yearlyBillingPeriod,
            bundle: english
        )
        XCTAssertEqual(
            text,
            "Nothing to pay today. 1-month free trial, then $4.99/year. Automatically renews unless canceled in App Store subscription settings."
        )
        XCTAssertFalse(text.contains("7-day"))
    }

    func testYearlyTrialDisclosureUsesOneWeekPeriod() throws {
        let english = try localizedBundle("en")
        let german = try localizedBundle("de")
        let spanish = try localizedBundle("es")
        let french = try localizedBundle("fr")

        XCTAssertEqual(
            PaywallSubscriptionCopy.purchaseDisclosure(
                kind: .yearly,
                displayPrice: "$4.99",
                isTrialEligible: true,
                trialPeriod: oneWeek,
                billingPeriod: yearlyBillingPeriod,
                bundle: english
            ),
            "Nothing to pay today. 1-week free trial, then $4.99/year. Automatically renews unless canceled in App Store subscription settings."
        )
        XCTAssertTrue(
            PaywallSubscriptionCopy.purchaseDisclosure(
                kind: .yearly,
                displayPrice: "¥28",
                isTrialEligible: true,
                trialPeriod: oneWeek,
                billingPeriod: yearlyBillingPeriod,
                bundle: german
            ).contains("1 Woche kostenlos, danach ¥28/Jahr")
        )
        XCTAssertTrue(
            PaywallSubscriptionCopy.purchaseDisclosure(
                kind: .yearly,
                displayPrice: "¥28",
                isTrialEligible: true,
                trialPeriod: oneWeek,
                billingPeriod: yearlyBillingPeriod,
                bundle: spanish
            ).contains("Prueba gratuita de 1 semana, luego ¥28/año")
        )
        XCTAssertTrue(
            PaywallSubscriptionCopy.purchaseDisclosure(
                kind: .yearly,
                displayPrice: "¥28",
                isTrialEligible: true,
                trialPeriod: oneWeek,
                billingPeriod: yearlyBillingPeriod,
                bundle: french
            ).contains("Essai gratuit de 1 semaine, puis ¥28/an")
        )
    }

    func testTwoWeekFreeTrialUsesStoreKitValueWithSinglePeriod() throws {
        let english = try localizedBundle("en")
        let twoWeeks = PaywallTrialPeriod(value: 2, unit: .week, periodCount: 1)
        let text = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: twoWeeks,
            billingPeriod: yearlyBillingPeriod,
            bundle: english
        )
        XCTAssertTrue(text.contains("2-week free trial"), text)
        XCTAssertFalse(text.contains("1-week free trial"))
    }

    func testStoreKitBillingPeriodAdapterPreservesValueAndUnit() throws {
        let threeMonths = try XCTUnwrap(
            PaywallBillingPeriod(storeKitPeriod: .everyThreeMonths)
        )
        XCTAssertEqual(threeMonths.value, 3)
        XCTAssertEqual(threeMonths.unit, .month)

        let yearly = try XCTUnwrap(
            PaywallBillingPeriod(storeKitPeriod: .yearly)
        )
        XCTAssertEqual(yearly.value, 1)
        XCTAssertEqual(yearly.unit, .year)
    }

    func testBillingDisclosureUsesMultiUnitStoreKitPeriod() throws {
        let english = try localizedBundle("en")
        let threeMonths = try XCTUnwrap(
            PaywallBillingPeriod(storeKitPeriod: .everyThreeMonths)
        )
        let text = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .monthly,
            displayPrice: "$9.99",
            isTrialEligible: false,
            trialPeriod: nil,
            billingPeriod: threeMonths,
            bundle: english
        )
        XCTAssertEqual(
            text,
            "$9.99 every 3 months. Automatically renews unless canceled in App Store subscription settings."
        )
    }

    func testEligibleWithoutTrialPeriodDoesNotInventSevenDays() throws {
        let english = try localizedBundle("en")
        let text = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: nil,
            billingPeriod: yearlyBillingPeriod,
            bundle: english
        )
        XCTAssertEqual(
            text,
            "$4.99/year. Automatically renews unless canceled in App Store subscription settings."
        )
        XCTAssertFalse(text.contains("7-day"))
    }

    func testPaidAndLifetimeDisclosuresStayExplicit() throws {
        let english = try localizedBundle("en")

        let monthly = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .monthly,
            displayPrice: "$0.99",
            isTrialEligible: false,
            trialPeriod: sevenDays,
            billingPeriod: monthlyBillingPeriod,
            bundle: english
        )
        XCTAssertEqual(
            monthly,
            "$0.99/month. Automatically renews unless canceled in App Store subscription settings."
        )

        let lifetime = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .lifetime,
            displayPrice: "$29.99",
            isTrialEligible: false,
            trialPeriod: nil,
            billingPeriod: nil,
            bundle: english
        )
        XCTAssertTrue(lifetime.lowercased().contains("one-time"))
        XCTAssertFalse(lifetime.lowercased().contains("automatically renews"))
    }

    func testBuyButtonUsesStoreKitDuration() throws {
        let english = try localizedBundle("en")
        let chinese = try localizedBundle("zh-Hans")

        XCTAssertEqual(
            PaywallSubscriptionCopy.buyButtonText(
                kind: .yearly,
                isTrialEligible: true,
                trialPeriod: sevenDays,
                bundle: english
            ),
            "Start 7-Day Free Trial"
        )
        XCTAssertEqual(
            PaywallSubscriptionCopy.buyButtonText(
                kind: .yearly,
                isTrialEligible: true,
                trialPeriod: oneMonth,
                bundle: english
            ),
            "Start 1-Month Free Trial"
        )
        XCTAssertEqual(
            PaywallSubscriptionCopy.buyButtonText(
                kind: .yearly,
                isTrialEligible: true,
                trialPeriod: sevenDays,
                bundle: chinese
            ),
            "免费试 7 天"
        )
        XCTAssertEqual(
            PaywallSubscriptionCopy.buyButtonText(
                kind: .yearly,
                isTrialEligible: false,
                trialPeriod: sevenDays,
                bundle: english
            ),
            "Continue"
        )
        XCTAssertEqual(
            PaywallSubscriptionCopy.buyButtonText(
                kind: .lifetime,
                isTrialEligible: false,
                trialPeriod: nil,
                bundle: english
            ),
            "Unlock Lifetime"
        )
    }

    func testMonthlyEligibleDisclosureAndCTAUseInjectedDuration() throws {
        let english = try localizedBundle("en")
        let disclosure = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .monthly,
            displayPrice: "$0.99",
            isTrialEligible: true,
            trialPeriod: oneMonth,
            billingPeriod: monthlyBillingPeriod,
            bundle: english
        )
        XCTAssertEqual(
            disclosure,
            "Nothing to pay today. 1-month free trial, then $0.99/month. Automatically renews unless canceled in App Store subscription settings."
        )
        XCTAssertEqual(
            PaywallSubscriptionCopy.buyButtonText(
                kind: .monthly,
                isTrialEligible: true,
                trialPeriod: oneMonth,
                bundle: english
            ),
            "Start 1-Month Free Trial"
        )
    }

    func testThreeDayTrialDisclosureAcrossLanguages() throws {
        let expected: [String: (trial: String, renew: String, cta: String)] = [
            "en": ("3-day free trial, then ¥28/year", "Automatically renews", "Start 3-Day Free Trial"),
            "zh-Hans": ("3 天后 ¥28/年", "自动续订", "免费试 3 天"),
            "de": ("3 Tage kostenlos, danach ¥28/Jahr", "Verlängert sich automatisch", "3-tägige kostenlose Testphase starten"),
            "es": ("Prueba gratuita de 3 días, luego ¥28/año", "Se renueva automáticamente", "Empieza la prueba gratuita de 3 días"),
            "fr": ("Essai gratuit de 3 jours, puis ¥28/an", "Renouvellement automatique", "Commencer l’essai gratuit de 3 jours"),
        ]

        for (language, strings) in expected {
            let bundle = try localizedBundle(language)
            let disclosure = PaywallSubscriptionCopy.purchaseDisclosure(
                kind: .yearly,
                displayPrice: "¥28",
                isTrialEligible: true,
                trialPeriod: threeDays,
                billingPeriod: yearlyBillingPeriod,
                bundle: bundle
            )
            XCTAssertTrue(disclosure.contains(strings.trial), "\(language) missing trial+price: \(disclosure)")
            XCTAssertTrue(disclosure.contains(strings.renew), "\(language) missing auto-renew: \(disclosure)")

            let cta = PaywallSubscriptionCopy.buyButtonText(
                kind: .yearly,
                isTrialEligible: true,
                trialPeriod: threeDays,
                bundle: bundle
            )
            XCTAssertEqual(cta, strings.cta, "\(language) buy button text mismatch")
        }
    }

    func testSupportedLanguagesKeepTrialPriceAndRenewalTogether() throws {
        let expected: [String: (trial: String, renew: String)] = [
            "en": ("7-day free trial, then ¥28/year", "Automatically renews"),
            "zh-Hans": ("7 天后 ¥28/年", "自动续订"),
            "de": ("7 Tage kostenlos, danach ¥28/Jahr", "Verlängert sich automatisch"),
            "es": ("Prueba gratuita de 7 días, luego ¥28/año", "Se renueva automáticamente"),
            "fr": ("Essai gratuit de 7 jours, puis ¥28/an", "Renouvellement automatique"),
        ]

        for (language, strings) in expected {
            let bundle = try localizedBundle(language)
            let text = PaywallSubscriptionCopy.purchaseDisclosure(
                kind: .yearly,
                displayPrice: "¥28",
                isTrialEligible: true,
                trialPeriod: sevenDays,
                billingPeriod: yearlyBillingPeriod,
                bundle: bundle
            )
            XCTAssertTrue(text.contains(strings.trial), "\(language) missing trial+price: \(text)")
            XCTAssertTrue(text.contains(strings.renew), "\(language) missing auto-renew: \(text)")
        }
    }

    func testTrialEndingReminderPolicyComputesLeadDaysAndFireDate() throws {
        XCTAssertEqual(TrialEndingReminderPolicy.totalDays(for: oneWeek), 7)
        XCTAssertEqual(TrialEndingReminderPolicy.leadDays(ofTrial: 7), 2)

        XCTAssertEqual(TrialEndingReminderPolicy.totalDays(for: threeDays), 3)
        XCTAssertEqual(TrialEndingReminderPolicy.leadDays(ofTrial: 3), 1)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 21, minute: 30)))
        let fireDate = try XCTUnwrap(TrialEndingReminderPolicy.fireDate(endingAt: end, totalDays: 7, calendar: calendar))
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        XCTAssertEqual(components.day, 6)
        XCTAssertEqual(components.hour, 10)
        XCTAssertEqual(components.minute, 0)
        XCTAssertNil(TrialEndingReminderPolicy.fireDate(endingAt: end, totalDays: 0, calendar: calendar), "The store's test trials last minutes")
    }

    func testTagNamesTheFreeDaysOrTheRealSaving() throws {
        let english = try localizedBundle("en")
        func tag(_ kind: PaywallPlanKind, trial: PaywallTrialPeriod? = nil, price: String, monthly: String? = "0.99") -> String? {
            PaywallSubscriptionCopy.tag(for: kind, trialPeriod: trial, price: Decimal(string: price)!,
                                        monthlyPrice: monthly.flatMap { Decimal(string: $0) }, bundle: english)
        }
        XCTAssertEqual(tag(.yearly, trial: oneWeek, price: "4.99"), "7 days free")
        XCTAssertEqual(tag(.yearly, price: "4.99"), "Save 58%")
        XCTAssertNil(tag(.yearly, price: "11.49"), "Too little to boast about")
        XCTAssertNil(tag(.yearly, price: "4.99", monthly: nil))
        XCTAssertNil(tag(.monthly, price: "0.99"))
        XCTAssertNil(tag(.lifetime, price: "9.99"))
    }

    func testDeskOffersProOnceForEveryMomentAndOnlyAfterReading() {
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        func day(_ ago: Int) -> Date { today.addingTimeInterval(TimeInterval(-86_400 * ago)) }
        func moment(pro: Bool = false, seconds: Int = 60, days: Int = 1, finished: Bool = false, activated: Bool = true,
                    shown: [String: Date] = [:]) -> PostReadingTrialOfferPolicy.Moment? {
            PostReadingTrialOfferPolicy.moment(hasProAccess: pro, todayReadingSeconds: seconds, daysRead: days, hasFinishedBook: finished,
                                               hasActivatedCoreValue: activated, shown: shown, today: today)
        }
        XCTAssertEqual(moment(), .firstReading)
        XCTAssertNil(moment(pro: true))
        XCTAssertNil(moment(seconds: 59))
        XCTAssertNil(moment(activated: false), "The sample alone is no reason")
        XCTAssertNil(moment(shown: ["first_reading": day(9)]))

        XCTAssertEqual(moment(days: 3, shown: ["first_reading": day(2)]), .days(3))
        XCTAssertNil(moment(days: 3, shown: ["first_reading": day(1)]), "Quiet on the day after an offer")
        XCTAssertNil(moment(days: 3, shown: ["first_reading": day(9), "paywall": day(0)]), "Quiet after any look at the paywall")
        XCTAssertNil(moment(days: 9, shown: ["first_reading": day(9), "days_3": day(6)]))
        XCTAssertEqual(moment(days: 12, shown: ["first_reading": day(9), "days_3": day(6)]), .days(12))
        XCTAssertNil(moment(days: 45, shown: ["first_reading": day(60), "days_30": day(15)]), "Old milestones do not come back")

        XCTAssertEqual(moment(days: 3, finished: true), .finishedBook)
        XCTAssertNil(moment(finished: true, shown: ["finished_book": day(30), "first_reading": day(40)]))
        XCTAssertEqual(PostReadingTrialOfferPolicy.key(.days(45)), "days_30")
    }

    func testOfferFromEarlierVersionsCountsAsShown() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defer { defaults.removePersistentDomain(forName: #function) }
        XCTAssertTrue(PostReadingTrialOfferPolicy.shown(defaults: defaults).isEmpty)
        defaults.set(true, forKey: "pagepilot_post_reading_trial_offer_shown_v1")
        XCTAssertEqual(PostReadingTrialOfferPolicy.shown(defaults: defaults), ["first_reading": .distantPast])
        PostReadingTrialOfferPolicy.markShown("days_3", defaults: defaults, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(PostReadingTrialOfferPolicy.shown(defaults: defaults).keys.sorted(), ["days_3", "first_reading"])
    }

    private func localizedBundle(_ language: String) throws -> Bundle {
        let bundleURL = try XCTUnwrap(
            Bundle.main.url(forResource: language, withExtension: "lproj"),
            "Missing localization bundle for \(language)"
        )
        return try XCTUnwrap(Bundle(url: bundleURL))
    }
}
