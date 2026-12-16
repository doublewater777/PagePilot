//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import StoreKit

enum PaywallPlanKind: Equatable {
    case monthly
    case yearly
    case lifetime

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
        case day
        case week
        case month
        case year

        init?(storeKitUnit: Product.SubscriptionPeriod.Unit) {
            switch storeKitUnit {
            case .day: self = .day
            case .week: self = .week
            case .month: self = .month
            case .year: self = .year
            @unknown default: return nil
            }
        }
    }

    let value: Int
    let unit: Unit
    let periodCount: Int

    var totalValue: Int {
        value * periodCount
    }
}

struct PaywallBillingPeriod: Equatable {
    let value: Int
    let unit: PaywallTrialPeriod.Unit

    init(value: Int, unit: PaywallTrialPeriod.Unit) {
        self.value = value
        self.unit = unit
    }

    init?(storeKitPeriod: Product.SubscriptionPeriod) {
        guard let unit = PaywallTrialPeriod.Unit(storeKitUnit: storeKitPeriod.unit) else {
            return nil
        }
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
            let billedPrice = subscriptionPricePhrase(
                displayPrice: displayPrice,
                billingPeriod: billingPeriod,
                bundle: bundle
            )

            if isTrialEligible, let trialPeriod {
                return String(
                    format: localized("paywall_purchase_disclosure_trial", bundle: bundle),
                    durationPhrase(trialPeriod, forCTA: false, bundle: bundle),
                    billedPrice
                )
            }

            return String(
                format: localized("paywall_purchase_disclosure_paid", bundle: bundle),
                billedPrice
            )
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

    /// Formats the lead-days reminder copy (e.g. "Remind me 2 days before billing").
    static func timelineReminderToggleTitle(
        trialPeriod: PaywallTrialPeriod,
        bundle: Bundle = .main
    ) -> String {
        let leadDays = TrialEndingReminderPolicy.leadDays(ofTrial: TrialEndingReminderPolicy.totalDays(for: trialPeriod))
        return String(
            format: localized("paywall_timeline_remind_toggle", bundle: bundle),
            leadDays
        )
    }

    /// On the card: the free days, or what twelve single months would cost more.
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
        return percent < ProOfferSelectionPolicy.minimumSavingsPercent ? nil
            : String(format: localized("rescue_offer_badge_format", bundle: bundle), percent)
    }

    static func subscriptionPricePhrase(
        displayPrice: String,
        billingPeriod: PaywallBillingPeriod,
        bundle: Bundle = .main
    ) -> String {
        if billingPeriod.value == 1 {
            return String(
                format: localized("paywall_subscription_price_per_period", bundle: bundle),
                displayPrice,
                billingUnitPhrase(billingPeriod.unit, plural: false, bundle: bundle)
            )
        }

        return String(
            format: localized("paywall_subscription_price_every_period", bundle: bundle),
            displayPrice,
            billingPeriod.value,
            billingUnitPhrase(billingPeriod.unit, plural: true, bundle: bundle)
        )
    }

    private static func durationPhrase(
        _ period: PaywallTrialPeriod,
        forCTA: Bool,
        bundle: Bundle
    ) -> String {
        let unit: String
        switch period.unit {
        case .day: unit = period.totalValue == 1 ? "day" : "days"
        case .week: unit = period.totalValue == 1 ? "week" : "weeks"
        case .month: unit = period.totalValue == 1 ? "month" : "months"
        case .year: unit = period.totalValue == 1 ? "year" : "years"
        }
        let key = forCTA
            ? "paywall_trial_duration_\(unit)_title"
            : "paywall_trial_duration_\(unit)"
        return String(format: localized(key, bundle: bundle), period.totalValue)
    }

    private static func billingUnitPhrase(
        _ unit: PaywallTrialPeriod.Unit,
        plural: Bool,
        bundle: Bundle
    ) -> String {
        let suffix: String
        switch unit {
        case .day: suffix = plural ? "days" : "day"
        case .week: suffix = plural ? "weeks" : "week"
        case .month: suffix = plural ? "months" : "month"
        case .year: suffix = plural ? "years" : "year"
        }
        return localized("paywall_billing_period_\(suffix)", bundle: bundle)
    }

    private static func localized(_ key: String, bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }
}

/// Personalizes the post-first-reading offer around the highest-value hands-free
/// moment the user has already experienced.
enum PostReadingOfferValueAnchor: String, Equatable {
    case watchActivated = "watch_activated"
    case firstReading = "first_reading"

    var subtitleKey: String {
        switch self {
        case .watchActivated:
            return "paywall_post_reading_subtitle_watch"
        case .firstReading:
            return "paywall_post_reading_subtitle"
        }
    }
}

/// Pure, testable policy deciding when the desk offers Pro on its own. It is always after some reading,
/// and every moment comes once.
enum PostReadingTrialOfferPolicy {
    enum Moment: Equatable {
        /// The first real reading session ("Aha moment")
        case firstReading
        /// The book on the desk has just been finished.
        case finishedBook
        /// So many days with some reading, all together
        case days(Int)
    }

    static let minimumReadingSeconds = 60
    static let milestones = [3, 10, 30, 100]
    /// The day after an offer, or after any other look at the paywall, stays quiet.
    static let daysBetween = 2

    static func valueAnchor(
        isWatchActivated: Bool
    ) -> PostReadingOfferValueAnchor {
        if isWatchActivated {
            return .watchActivated
        }
        return .firstReading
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
        // Only the latest milestone, so nobody gets an old one afterwards.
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
        // Until 2.0.3 there was only one offer, and no date for it.
        if defaults.bool(forKey: "pagepilot_post_reading_trial_offer_shown_v1"), shown[key(.firstReading)] == nil {
            shown[key(.firstReading)] = .distantPast
        }
        return shown
    }

    static func markShown(_ key: String, defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(shown(defaults: defaults).merging([key: now]) { $1 }, forKey: defaultsKey)
    }
}
