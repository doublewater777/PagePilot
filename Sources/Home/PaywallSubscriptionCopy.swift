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

    static func planSubtitle(
        kind: PaywallPlanKind,
        displayPrice: String,
        isTrialEligible: Bool,
        trialPeriod: PaywallTrialPeriod?,
        billingPeriod: PaywallBillingPeriod?,
        fallback: String,
        bundle: Bundle = .main
    ) -> String {
        // Yearly keeps the savings comparison on the card; trial terms sit under the CTA.
        switch kind {
        case .monthly where isTrialEligible:
            guard let trialPeriod, let billingPeriod else { return fallback }
            return String(
                format: localized("paywall_trial_duration_eligible_monthly", bundle: bundle),
                durationPhrase(trialPeriod, forCTA: false, bundle: bundle),
                subscriptionPricePhrase(
                    displayPrice: displayPrice,
                    billingPeriod: billingPeriod,
                    bundle: bundle
                )
            )
        default:
            return fallback
        }
    }

    /// Returns a prominent badge string (e.g. "7-Day Free Trial" / "1-Week Free Trial")
    /// derived strictly from StoreKit's introductory offer period so plan cards immediately
    /// surface free-trial availability without hardcoding duration numbers.
    static func trialBadgeText(
        kind: PaywallPlanKind,
        isTrialEligible: Bool,
        trialPeriod: PaywallTrialPeriod?,
        bundle: Bundle = .main
    ) -> String? {
        guard kind != .lifetime, isTrialEligible, let trialPeriod else { return nil }
        return String(
            format: localized("paywall_trial_badge_format", bundle: bundle),
            durationPhrase(trialPeriod, forCTA: true, bundle: bundle)
        )
    }

    /// Formats the Day-N milestone label shown in the paywall trial timeline (e.g. "Day 5").
    static func timelineReminderDayTitle(
        trialPeriod: PaywallTrialPeriod,
        bundle: Bundle = .main
    ) -> String {
        let dayNumber = TrialEndingReminderPolicy.reminderDayNumber(for: trialPeriod)
        return String(
            format: localized("paywall_timeline_day_format", bundle: bundle),
            dayNumber
        )
    }

    /// Formats the billing milestone label shown at the end of the trial timeline (e.g. "Day 7").
    static func timelineEndDayTitle(
        trialPeriod: PaywallTrialPeriod,
        bundle: Bundle = .main
    ) -> String {
        let totalDays = TrialEndingReminderPolicy.totalDays(for: trialPeriod)
        return String(
            format: localized("paywall_timeline_day_format", bundle: bundle),
            totalDays
        )
    }

    /// Formats the lead-days reminder copy (e.g. "Remind me 2 days before billing").
    static func timelineReminderToggleTitle(
        trialPeriod: PaywallTrialPeriod,
        bundle: Bundle = .main
    ) -> String {
        let leadDays = TrialEndingReminderPolicy.leadDays(for: trialPeriod)
        return String(
            format: localized("paywall_timeline_remind_toggle", bundle: bundle),
            leadDays
        )
    }

    private static func subscriptionPricePhrase(
        displayPrice: String,
        billingPeriod: PaywallBillingPeriod,
        bundle: Bundle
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
    case remoteControlUsed = "remote_control_used"
    case firstReading = "first_reading"

    var subtitleKey: String {
        switch self {
        case .watchActivated:
            return "paywall_post_reading_subtitle_watch"
        case .remoteControlUsed:
            return "paywall_post_reading_subtitle_remote"
        case .firstReading:
            return "paywall_post_reading_subtitle"
        }
    }
}

/// Pure, testable policy deciding when to present the one-time soft trial invitation
/// after a free user experiences their first real reading session ("Aha moment").
enum PostReadingTrialOfferPolicy {
    static let minimumReadingSeconds = 60
    static let shownDefaultsKey = "pagepilot_post_reading_trial_offer_shown_v1"

    static func valueAnchor(
        isWatchActivated: Bool,
        remoteTurnsUsed: Int
    ) -> PostReadingOfferValueAnchor {
        if isWatchActivated {
            return .watchActivated
        }
        if remoteTurnsUsed > 0 {
            return .remoteControlUsed
        }
        return .firstReading
    }

    static func shouldPresent(
        hasProAccess: Bool,
        todayReadingSeconds: Int,
        hasAlreadyShown: Bool,
        suppressForAutomatedLaunch: Bool,
        hasActivatedCoreValue: Bool = true
    ) -> Bool {
        guard !hasProAccess, !hasAlreadyShown, !suppressForAutomatedLaunch, hasActivatedCoreValue else {
            return false
        }
        return todayReadingSeconds >= minimumReadingSeconds
    }

    static func markShown(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: shownDefaultsKey)
    }

    static func hasAlreadyShown(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: shownDefaultsKey)
    }
}
