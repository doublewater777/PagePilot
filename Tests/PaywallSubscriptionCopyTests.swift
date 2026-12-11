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
            "7-day free trial, then $4.99/year. Automatically renews unless canceled in App Store subscription settings."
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
            "7 天免费试用，之后 ¥28/年，自动续订。可随时在 App Store 订阅设置中取消。"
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
            "1-month free trial, then $4.99/year. Automatically renews unless canceled in App Store subscription settings."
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
            "1-week free trial, then $4.99/year. Automatically renews unless canceled in App Store subscription settings."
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
            "开始 7 天免费试用"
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
            "1-month free trial, then $0.99/month. Automatically renews unless canceled in App Store subscription settings."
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

    func testMonthlyEligibleSubtitleUsesInjectedDuration() throws {
        let english = try localizedBundle("en")
        let subtitle = PaywallSubscriptionCopy.planSubtitle(
            kind: .monthly,
            displayPrice: "$0.99",
            isTrialEligible: true,
            trialPeriod: oneMonth,
            billingPeriod: monthlyBillingPeriod,
            fallback: "$0.99/month",
            bundle: english
        )
        XCTAssertEqual(subtitle, "1-month free, then $0.99/month")
    }

    func testYearlyPlanSubtitleKeepsDiscountComparisonWhenTrialEligible() throws {
        let english = try localizedBundle("en")
        let subtitle = PaywallSubscriptionCopy.planSubtitle(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            fallback: "Only $0.42/month, save 16%",
            bundle: english
        )
        XCTAssertEqual(subtitle, "Only $0.42/month, save 16%")
    }

    func testTrialDisclosureDoesNotRepeatPlanSubtitle() throws {
        let english = try localizedBundle("en")
        let chinese = try localizedBundle("zh-Hans")

        let enSubtitle = PaywallSubscriptionCopy.planSubtitle(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            fallback: "Only $0.42/month, save 16%",
            bundle: english
        )
        let enDisclosure = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "$4.99",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            bundle: english
        )
        XCTAssertEqual(enSubtitle, "Only $0.42/month, save 16%")
        XCTAssertFalse(enDisclosure.hasPrefix(enSubtitle), enDisclosure)

        let zhSubtitle = PaywallSubscriptionCopy.planSubtitle(
            kind: .yearly,
            displayPrice: "¥28",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            fallback: "仅 ¥2.3/月，省 16%",
            bundle: chinese
        )
        let zhDisclosure = PaywallSubscriptionCopy.purchaseDisclosure(
            kind: .yearly,
            displayPrice: "¥28",
            isTrialEligible: true,
            trialPeriod: sevenDays,
            billingPeriod: yearlyBillingPeriod,
            bundle: chinese
        )
        XCTAssertEqual(zhSubtitle, "仅 ¥2.3/月，省 16%")
        XCTAssertFalse(zhDisclosure.hasPrefix(zhSubtitle), zhDisclosure)
        XCTAssertNotEqual(zhSubtitle, zhDisclosure)
    }

    func testThreeDayTrialDisclosureAcrossLanguages() throws {
        let expected: [String: (trial: String, renew: String, cta: String)] = [
            "en": ("3-day free trial, then ¥28/year", "Automatically renews", "Start 3-Day Free Trial"),
            "zh-Hans": ("3 天免费试用，之后 ¥28/年", "自动续订", "开始 3 天免费试用"),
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
            "zh-Hans": ("7 天免费试用，之后 ¥28/年", "自动续订"),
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

    func testTrialBadgeTextReflectsStoreKitDurationAndSkipsIneligibleOrLifetime() throws {
        let english = try localizedBundle("en")
        let chinese = try localizedBundle("zh-Hans")

        XCTAssertEqual(
            PaywallSubscriptionCopy.trialBadgeText(
                kind: .yearly,
                isTrialEligible: true,
                trialPeriod: sevenDays,
                bundle: english
            ),
            "7-Day Free Trial"
        )
        XCTAssertEqual(
            PaywallSubscriptionCopy.trialBadgeText(
                kind: .yearly,
                isTrialEligible: true,
                trialPeriod: oneWeek,
                bundle: chinese
            ),
            "1 周免费试用"
        )
        XCTAssertNil(
            PaywallSubscriptionCopy.trialBadgeText(
                kind: .monthly,
                isTrialEligible: false,
                trialPeriod: sevenDays,
                bundle: english
            )
        )
        XCTAssertNil(
            PaywallSubscriptionCopy.trialBadgeText(
                kind: .lifetime,
                isTrialEligible: true,
                trialPeriod: sevenDays,
                bundle: english
            )
        )
    }

    func testTrialEndingReminderPolicyComputesLeadDaysAndFireDate() throws {
        XCTAssertEqual(TrialEndingReminderPolicy.totalDays(for: oneWeek), 7)
        XCTAssertEqual(TrialEndingReminderPolicy.leadDays(for: oneWeek), 2)
        XCTAssertEqual(TrialEndingReminderPolicy.reminderDayNumber(for: oneWeek), 5)

        XCTAssertEqual(TrialEndingReminderPolicy.totalDays(for: threeDays), 3)
        XCTAssertEqual(TrialEndingReminderPolicy.leadDays(for: threeDays), 1)
        XCTAssertEqual(TrialEndingReminderPolicy.reminderDayNumber(for: threeDays), 2)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 21, minute: 30)))
        let fireDate = try XCTUnwrap(TrialEndingReminderPolicy.fireDate(for: oneWeek, from: start, calendar: calendar))
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        XCTAssertEqual(components.day, 6)
        XCTAssertEqual(components.hour, 10)
        XCTAssertEqual(components.minute, 0)
    }

    func testPostReadingTrialOfferPolicyGatesOnFreeReadingAndOnceOnly() {
        XCTAssertFalse(PostReadingTrialOfferPolicy.shouldPresent(
            hasProAccess: true,
            todayReadingSeconds: 180,
            hasAlreadyShown: false,
            suppressForAutomatedLaunch: false
        ))
        XCTAssertFalse(PostReadingTrialOfferPolicy.shouldPresent(
            hasProAccess: false,
            todayReadingSeconds: 30,
            hasAlreadyShown: false,
            suppressForAutomatedLaunch: false
        ))
        XCTAssertFalse(PostReadingTrialOfferPolicy.shouldPresent(
            hasProAccess: false,
            todayReadingSeconds: 120,
            hasAlreadyShown: true,
            suppressForAutomatedLaunch: false
        ))
        XCTAssertFalse(PostReadingTrialOfferPolicy.shouldPresent(
            hasProAccess: false,
            todayReadingSeconds: 120,
            hasAlreadyShown: false,
            suppressForAutomatedLaunch: true
        ))
        XCTAssertFalse(PostReadingTrialOfferPolicy.shouldPresent(
            hasProAccess: false,
            todayReadingSeconds: 120,
            hasAlreadyShown: false,
            suppressForAutomatedLaunch: false,
            hasActivatedCoreValue: false
        ))
        XCTAssertTrue(PostReadingTrialOfferPolicy.shouldPresent(
            hasProAccess: false,
            todayReadingSeconds: 60,
            hasAlreadyShown: false,
            suppressForAutomatedLaunch: false,
            hasActivatedCoreValue: true
        ))
    }

    private func localizedBundle(_ language: String) throws -> Bundle {
        let bundleURL = try XCTUnwrap(
            Bundle.main.url(forResource: language, withExtension: "lproj"),
            "Missing localization bundle for \(language)"
        )
        return try XCTUnwrap(Bundle(url: bundleURL))
    }
}
