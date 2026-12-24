//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import StoreKit

enum PaywallPlanKind: Equatable {
    case monthly, yearly, lifetime

    init(productID: String) {
        let lower = productID.lowercased()
        if lower.contains("monthly") {
            self = .monthly
        } else if lower.contains("yearly") || lower.contains("annual") {
            self = .yearly
        } else {
            self = .lifetime
        }
    }

    /// Canonical paywall display priority: Annual (with free trial) -> Monthly -> Lifetime.
    var displayOrder: Int {
        switch self {
        case .yearly: return 0
        case .monthly: return 1
        case .lifetime: return 2
        }
    }
}

struct PaywallTrialPeriod: Equatable {
    enum Unit: Equatable {
        case day, week, month, year

        init?(storeKitUnit: Product.SubscriptionPeriod.Unit) {
            switch storeKitUnit {
            case .day: self = .day
            case .week: self = .week
            case .month: self = .month
            case .year: self = .year
            @unknown default: return nil
            }
        }

        func localizationSuffix(plural: Bool) -> String {
            switch self {
            case .day: return plural ? "days" : "day"
            case .week: return plural ? "weeks" : "week"
            case .month: return plural ? "months" : "month"
            case .year: return plural ? "years" : "year"
            }
        }
    }

    let value: Int
    let unit: Unit
    let periodCount: Int

    var totalValue: Int { value * periodCount }
}

struct PaywallBillingPeriod: Equatable {
    let value: Int
    let unit: PaywallTrialPeriod.Unit

    init(value: Int, unit: PaywallTrialPeriod.Unit) {
        self.value = value
        self.unit = unit
    }

    init?(storeKitPeriod: Product.SubscriptionPeriod) {
        guard let unit = PaywallTrialPeriod.Unit(storeKitUnit: storeKitPeriod.unit) else { return nil }
        self.init(value: storeKitPeriod.value, unit: unit)
    }
}

enum PaywallSubscriptionCopy {
    static func purchaseDisclosure(
        kind: PaywallPlanKind,
        displayPrice: String,
        isTrialEligible: Bool,
        trialPeriod: PaywallTrialPeriod?,
        billingPeriod: PaywallBillingPeriod?,
        bundle: Bundle = .main
    ) -> String {
        switch kind {
        case .lifetime:
            return localized("paywall_purchase_disclosure_lifetime", bundle: bundle)
        case .monthly, .yearly:
            guard let billingPeriod else { return displayPrice }
            let billedPrice = subscriptionPricePhrase(displayPrice: displayPrice, billingPeriod: billingPeriod, bundle: bundle)
            if isTrialEligible, let trialPeriod {
                return String(
                    format: localized("paywall_purchase_disclosure_trial", bundle: bundle),
                    durationPhrase(trialPeriod, forCTA: false, bundle: bundle),
                    billedPrice
                )
            }
            return String(format: localized("paywall_purchase_disclosure_paid", bundle: bundle), billedPrice)
        }
    }

    static func buyButtonText(
        kind: PaywallPlanKind,
        isTrialEligible: Bool,
        trialPeriod: PaywallTrialPeriod?,
        bundle: Bundle = .main
    ) -> String {
        switch kind {
        case .lifetime:
            return localized("paywall_buy_button_lifetime", bundle: bundle)
        case .monthly, .yearly:
            if isTrialEligible, let trialPeriod {
                return String(
                    format: localized("paywall_buy_button_eligible", bundle: bundle),
                    durationPhrase(trialPeriod, forCTA: true, bundle: bundle)
                )
            }
            return localized("paywall_buy_button_ineligible", bundle: bundle)
        }
    }

    static func timelineReminderToggleTitle(
        trialPeriod: PaywallTrialPeriod,
        preferredLeadDays: Int? = nil,
        bundle: Bundle = .main
    ) -> String {
        let leadDays = TrialEndingReminderPolicy.leadDays(
            ofTrial: TrialEndingReminderPolicy.totalDays(for: trialPeriod),
            preferred: preferredLeadDays
        )
        return String(format: localized("paywall_timeline_remind_toggle", bundle: bundle), leadDays)
    }

    static func tag(
        for kind: PaywallPlanKind,
        trialPeriod: PaywallTrialPeriod?,
        price: Decimal,
        monthlyPrice: Decimal?,
        bundle: Bundle = .main
    ) -> String? {
        if let trialPeriod {
            return String(format: localized("paywall_tag_trial", bundle: bundle), TrialEndingReminderPolicy.totalDays(for: trialPeriod))
        }
        guard kind == .yearly, let monthlyPrice else { return nil }
        let percent = ProOfferSelectionPolicy.savingsPercent(referencePrice: monthlyPrice * 12, offerPrice: price)
        return percent < ProOfferSelectionPolicy.minimumSavingsPercent
            ? nil
            : String(format: localized("rescue_offer_badge_format", bundle: bundle), percent)
    }

    static func subscriptionPricePhrase(
        displayPrice: String,
        billingPeriod: PaywallBillingPeriod,
        bundle: Bundle = .main
    ) -> String {
        let isSingle = billingPeriod.value == 1
        let unit = localized("paywall_billing_period_\(billingPeriod.unit.localizationSuffix(plural: !isSingle))", bundle: bundle)
        return isSingle
            ? String(format: localized("paywall_subscription_price_per_period", bundle: bundle), displayPrice, unit)
            : String(format: localized("paywall_subscription_price_every_period", bundle: bundle), displayPrice, billingPeriod.value, unit)
    }

    private static func durationPhrase(_ period: PaywallTrialPeriod, forCTA: Bool, bundle: Bundle) -> String {
        let unit = period.unit.localizationSuffix(plural: period.totalValue != 1)
        let key = "paywall_trial_duration_\(unit)\(forCTA ? "_title" : "")"
        return String(format: localized(key, bundle: bundle), period.totalValue)
    }

    private static func localized(_ key: String, bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }
}

enum PostReadingOfferValueAnchor: String, Equatable {
    case watchActivated = "watch_activated"
    case firstReading = "first_reading"

    var subtitleKey: String {
        self == .watchActivated ? "paywall_post_reading_subtitle_watch" : "paywall_post_reading_subtitle"
    }
}

enum PostReadingTrialOfferPolicy {
    enum Moment: Equatable {
        case firstReading
        case finishedBook
        case days(Int)
    }

    static let minimumReadingSeconds = 60
    static let milestones = [3, 10, 30, 100]
    static let daysBetween = 2

    static func valueAnchor(isWatchActivated: Bool) -> PostReadingOfferValueAnchor {
        isWatchActivated ? .watchActivated : .firstReading
    }

    static func moment(
        hasProAccess: Bool,
        todayReadingSeconds: Int,
        daysRead: Int,
        hasFinishedBook: Bool,
        hasActivatedCoreValue: Bool,
        shown: [String: Date],
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> Moment? {
        guard !hasProAccess, todayReadingSeconds >= minimumReadingSeconds else { return nil }
        if let last = shown.values.max(),
           let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: today)).day,
           days < daysBetween { return nil }
        if hasFinishedBook, shown[key(.finishedBook)] == nil { return .finishedBook }
        if let milestone = milestones.last(where: { $0 <= daysRead }), shown[key(.days(milestone))] == nil { return .days(daysRead) }
        if hasActivatedCoreValue, shown[key(.firstReading)] == nil { return .firstReading }
        return nil
    }

    static func key(_ moment: Moment) -> String {
        switch moment {
        case .firstReading: return "first_reading"
        case .finishedBook: return "finished_book"
        case let .days(days): return "days_\(milestones.last { $0 <= days } ?? 0)"
        }
    }

    private static let defaultsKey = "pagepilot_pro_offers_shown"

    static func shown(defaults: UserDefaults = .standard) -> [String: Date] {
        var shown = defaults.dictionary(forKey: defaultsKey) as? [String: Date] ?? [:]
        if defaults.bool(forKey: "pagepilot_post_reading_trial_offer_shown_v1"), shown[key(.firstReading)] == nil {
            shown[key(.firstReading)] = .distantPast
        }
        return shown
    }

    static func markShown(_ key: String, defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(shown(defaults: defaults).merging([key: now]) { $1 }, forKey: defaultsKey)
    }
}
