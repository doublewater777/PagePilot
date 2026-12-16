//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import RevenueCat
import StoreKit

// MARK: - Subscription Status Snapshot

/// Snapshot of the user's current or historical Pro subscription state derived from RevenueCat `CustomerInfo`.
struct ProSubscriptionStatus: Equatable {
    let isActive: Bool
    let productID: String?
    let planKind: PaywallPlanKind?
    let willRenew: Bool
    let expirationDate: Date?
    let isInTrial: Bool
    let hasPriorSubscription: Bool
    /// When Pro was first bought
    var startDate: Date?
    /// The last payment did not go through.
    var hasBillingIssue = false

    static let empty = ProSubscriptionStatus(
        isActive: false,
        productID: nil,
        planKind: nil,
        willRenew: false,
        expirationDate: nil,
        isInTrial: false,
        hasPriorSubscription: false
    )

    var isLifetime: Bool {
        guard isActive else { return false }
        if planKind == .lifetime { return true }
        return expirationDate == nil
    }

    var isAutoRenewingSubscription: Bool {
        isActive && !isLifetime
    }

    /// Active subscriber who already disabled auto-renewal in Apple Settings and is approaching expiry.
    var isCancelledPendingExpiry: Bool {
        isAutoRenewingSubscription && !willRenew && expirationDate != nil
    }

    /// Former Pro subscriber whose entitlement has lapsed.
    var isLapsedSubscriber: Bool {
        !isActive && hasPriorSubscription
    }

    /// Resolves the start date from which `ProStatusView` counts reading time & books.
    /// Active Lifetime / StoreKit-fallback / offline-cached Pro users whose `startDate`
    /// is nil fall back to `.distantPast` so their reading stats are never wiped to zero.
    func effectiveReadingStartDate(hasProAccess: Bool) -> Date? {
        if let startDate {
            return startDate
        }
        if !isLapsedSubscriber && (isActive || hasProAccess) {
            return .distantPast
        }
        return nil
    }

    static func from(customerInfo: CustomerInfo) -> ProSubscriptionStatus {
        let proEntitlement = customerInfo.entitlements[RevenueCatEntitlementSource.entitlementID]
        let hasAnyPurchasedPro = customerInfo.allPurchasedProductIdentifiers.contains {
            ProPurchaseManager.isProProductID($0)
        }

        guard let entitlement = proEntitlement else {
            return ProSubscriptionStatus(
                isActive: false,
                productID: nil,
                planKind: nil,
                willRenew: false,
                expirationDate: nil,
                isInTrial: false,
                hasPriorSubscription: hasAnyPurchasedPro
            )
        }

        let productID = entitlement.productIdentifier
        let planKind = PaywallPlanKind(productID: productID)
        // Whoever goes from a subscription to lifetime does not start at zero.
        let earlierStarts = customerInfo.subscriptionsByProductIdentifier
            .filter { ProPurchaseManager.isProProductID($0.key) }
            .map(\.value.originalPurchaseDate)
        let nonSubscriptionStarts = customerInfo.nonSubscriptions
            .filter { ProPurchaseManager.isProProductID($0.productIdentifier) }
            .map(\.purchaseDate)
        return ProSubscriptionStatus(
            isActive: entitlement.isActive,
            productID: productID,
            planKind: planKind,
            willRenew: entitlement.willRenew,
            expirationDate: entitlement.expirationDate,
            isInTrial: entitlement.periodType == .trial,
            hasPriorSubscription: hasAnyPurchasedPro || !entitlement.productIdentifier.isEmpty,
            startDate: (earlierStarts + nonSubscriptionStarts + [entitlement.originalPurchaseDate, entitlement.latestPurchaseDate]).compactMap { $0 }.min(),
            hasBillingIssue: entitlement.billingIssueDetectedAt != nil
        )
    }
}

// MARK: - What the desk says about a subscription

/// The desk speaks up when Pro is about to change, and after it has ended. Once for every end.
enum ProDeskNotice: Equatable {
    /// The trial becomes a subscription in a few days, or Pro stops then.
    case endsSoon(Date)
    case ended
    /// Somebody has switched the renewal off. The lower price comes at once, while there is one.
    case leaving

    static let soon: TimeInterval = 3 * 86400

    static func notice(for status: ProSubscriptionStatus, wantsTrialReminder: Bool, lastNoticed: [String: Date], now: Date = Date()) -> ProDeskNotice? {
        guard let end = status.expirationDate else { return nil }
        if status.isLapsedSubscriber {
            return lastNoticed[key(.ended)] == end ? nil : .ended
        }
        let notice = ProDeskNotice.endsSoon(end)
        guard status.isCancelledPendingExpiry || status.isInTrial && status.willRenew && wantsTrialReminder,
              end > now, end.timeIntervalSince(now) <= soon, lastNoticed[key(notice)] != end else { return nil }
        return notice
    }

    static func key(_ notice: ProDeskNotice) -> String {
        switch notice {
        case .endsSoon: return "ends_soon"
        case .ended: return "ended"
        case .leaving: return "leaving"
        }
    }

    private static let defaultsKey = "pagepilot_pro_notices"

    static func lastNoticed(defaults: UserDefaults = .standard) -> [String: Date] {
        defaults.dictionary(forKey: defaultsKey) as? [String: Date] ?? [:]
    }

    static func markNoticed(_ notice: ProDeskNotice, end: Date, defaults: UserDefaults = .standard) {
        defaults.set(lastNoticed(defaults: defaults).merging([key(notice): end]) { $1 }, forKey: defaultsKey)
    }
}

// MARK: - Purchasable Product Wrapper

/// Wraps either a RevenueCat `Package` (from a named Offering) or a direct StoreKit/RevenueCat `StoreProduct`
/// so rescue & retention flows can purchase approved lower-tier SKUs seamlessly even before dedicated
/// RevenueCat offerings are created.
struct ProPurchasableProduct: Identifiable {
    let storeProduct: StoreProduct
    let package: Package?
    let offeringIdentifier: String

    var id: String { storeProduct.productIdentifier }
    var displayPrice: String { storeProduct.localizedPriceString }
    var price: Decimal { storeProduct.price }
    var discounts: [StoreProductDiscount] { storeProduct.discounts }

    var planKind: PaywallPlanKind {
        if let package {
            switch package.packageType {
            case .annual: return .yearly
            case .monthly: return .monthly
            case .lifetime: return .lifetime
            default: break
            }
        }
        return PaywallPlanKind(productID: id)
    }

    var billingPeriod: PaywallBillingPeriod? {
        storeProduct.subscriptionPeriod.map {
            PaywallBillingPeriod(value: $0.value, unit: .init(revenueCatUnit: $0.unit))
        }
    }

    var trialPeriod: PaywallTrialPeriod? {
        guard let offer = storeProduct.introductoryDiscount,
              offer.paymentMode == .freeTrial else { return nil }
        return PaywallTrialPeriod(
            value: offer.subscriptionPeriod.value,
            unit: PaywallTrialPeriod.Unit(revenueCatUnit: offer.subscriptionPeriod.unit),
            periodCount: offer.numberOfPeriods
        )
    }

    init(package: Package) {
        self.storeProduct = package.storeProduct
        self.package = package
        self.offeringIdentifier = package.offeringIdentifier
    }

    init(storeProduct: StoreProduct, offeringIdentifier: String = "storekit_direct") {
        self.storeProduct = storeProduct
        self.package = nil
        self.offeringIdentifier = offeringIdentifier
    }

    init(proStoreProduct: ProStoreProduct) {
        self.storeProduct = proStoreProduct.package.storeProduct
        self.package = proStoreProduct.package
        self.offeringIdentifier = proStoreProduct.offeringIdentifier
    }
}

// MARK: - Resolved Real Offer

enum ProOfferKind: String, Equatable {
    case abandonedCheckoutRescue = "abandoned_checkout_rescue"
    case cancelRetention = "cancel_retention"
    case winBack = "win_back"
}

struct ProResolvedOffer: Identifiable {
    let id: String
    let kind: ProOfferKind
    let targetProduct: ProPurchasableProduct?
    let promotionalDiscount: StoreProductDiscount?
    let planKind: PaywallPlanKind
    let referenceDisplayPrice: String
    let offerDisplayPrice: String
    let savingsPercent: Int
    let renewalDisclosure: String
    /// Only the first year is cheaper.
    var isFirstYear = false
    /// Starts with the free trial
    var isTrial = false
    let isDebugPreview: Bool

    var targetProductID: String {
        targetProduct?.id ?? id
    }

    var offeringIdentifier: String {
        targetProduct?.offeringIdentifier ?? "debug_preview"
    }
}

// MARK: - Pure Unit-Testable Offer Selection Policy

struct ProOfferCandidate: Equatable {
    struct PromotionalOfferCandidate: Equatable {
        let identifier: String
        let price: Decimal
        let displayPrice: String
        let numberOfPeriods: Int
    }

    let productID: String
    let planKind: PaywallPlanKind
    let price: Decimal
    let displayPrice: String
    let offeringIdentifier: String
    let promotionalOffers: [PromotionalOfferCandidate]

    init(
        productID: String,
        planKind: PaywallPlanKind,
        price: Decimal,
        displayPrice: String,
        offeringIdentifier: String,
        promotionalOffers: [PromotionalOfferCandidate] = []
    ) {
        self.productID = productID
        self.planKind = planKind
        self.price = price
        self.displayPrice = displayPrice
        self.offeringIdentifier = offeringIdentifier
        self.promotionalOffers = promotionalOffers
    }
}

struct ProOfferSelectionDecision: Equatable {
    let productID: String
    let planKind: PaywallPlanKind
    let offeringIdentifier: String
    let promotionalOfferID: String?
    let referencePrice: Decimal
    let referenceDisplayPrice: String
    let offerPrice: Decimal
    let offerDisplayPrice: String
    let savingsPercent: Int
}

enum ProOfferSelectionPolicy {
    static let rescueOfferingIDs: Set<String> = ["rescue_offer", "checkout_rescue", "exit_offer"]
    static let retentionOfferingIDs: Set<String> = ["retention_offer", "cancel_retention", "winback_offer"]
    static let minimumSavingsPercent = 10
    /// The lowest regular prices are no discount: nobody who saw a higher one is led down to them.
    static let neverOfferedIDs: Set<String> = [
        ProPurchaseManager.monthlyProductID, ProPurchaseManager.yearlyProductID, ProPurchaseManager.lifetimeProductID,
    ]

    /// Exact Decimal-based rounded discount percentage (e.g. 9.99 -> 2.99 = 70).
    static func savingsPercent(referencePrice: Decimal, offerPrice: Decimal) -> Int {
        guard referencePrice > 0, offerPrice >= 0, offerPrice < referencePrice else { return 0 }
        let ratio = ((referencePrice - offerPrice) / referencePrice) * Decimal(100)
        var rounded = Decimal()
        var mutable = ratio
        NSDecimalRound(&rounded, &mutable, 0, .plain)
        let pct = NSDecimalNumber(decimal: rounded).intValue
        return max(0, min(95, pct))
    }

    /// Selects a strictly cheaper real StoreKit/RevenueCat product when the user taps Purchase
    /// on `abandoned` and cancels the payment sheet.
    ///
    /// Never invents discounts; returns `nil` when no genuinely cheaper approved product exists.
    static func selectAbandonedCheckoutRescue(
        abandoned: ProOfferCandidate,
        candidates: [ProOfferCandidate]
    ) -> ProOfferSelectionDecision? {
        guard abandoned.price > 0 else { return nil }

        let cheaperCandidates = candidates.filter { candidate in
            candidate.productID != abandoned.productID
                && !neverOfferedIDs.contains(candidate.productID)
                && candidate.price > 0
                && candidate.price < abandoned.price
                && savingsPercent(referencePrice: abandoned.price, offerPrice: candidate.price) >= minimumSavingsPercent
        }
        guard !cheaperCandidates.isEmpty else { return nil }

        // 1. Dedicated RevenueCat rescue offering (same plan kind first, then yearly, then cheapest).
        let dedicated = cheaperCandidates.filter { rescueOfferingIDs.contains($0.offeringIdentifier.lowercased()) }
        if let picked = pickPreferredCandidate(from: dedicated, preferredKind: abandoned.planKind) {
            return makeDecision(candidate: picked, reference: abandoned)
        }

        // 2. Strictly cheaper approved SKU with the exact same billing cadence (e.g. yearly.tier3 -> yearly.tier2).
        let sameKind = cheaperCandidates.filter { $0.planKind == abandoned.planKind }
        if let cheapestSameKind = sameKind.min(by: { $0.price < $1.price }) {
            return makeDecision(candidate: cheapestSameKind, reference: abandoned)
        }

        return nil
    }

    /// Selects a genuine retention offer (ASC Promotional Offer or strictly cheaper subscription tier
    /// in Subscription Group 22124504) for an active auto-renewing subscriber considering cancellation.
    ///
    /// Returns `nil` for Lifetime users or when no real lower-priced renewal path exists.
    static func selectCancelRetention(
        status: ProSubscriptionStatus,
        candidates: [ProOfferCandidate]
    ) -> ProOfferSelectionDecision? {
        guard status.isAutoRenewingSubscription else { return nil }
        guard let currentProductID = status.productID else { return nil }

        let currentKind = status.planKind ?? PaywallPlanKind(productID: currentProductID)
        let currentCandidate = candidates.first(where: { $0.productID == currentProductID })
        let referencePrice = currentCandidate?.price
        let referenceDisplayPrice = currentCandidate?.displayPrice

        // 1. Promotional Offer on the subscriber's current product (works even on the lowest base SKU!).
        if let currentCandidate,
           let promo = currentCandidate.promotionalOffers
               .filter({ $0.price >= 0 && $0.price < currentCandidate.price })
               .min(by: { $0.price < $1.price }) {
            let savings = savingsPercent(referencePrice: currentCandidate.price, offerPrice: promo.price)
            if savings >= minimumSavingsPercent {
                return ProOfferSelectionDecision(
                    productID: currentCandidate.productID,
                    planKind: currentCandidate.planKind,
                    offeringIdentifier: currentCandidate.offeringIdentifier,
                    promotionalOfferID: promo.identifier,
                    referencePrice: currentCandidate.price,
                    referenceDisplayPrice: currentCandidate.displayPrice,
                    offerPrice: promo.price,
                    offerDisplayPrice: promo.displayPrice,
                    savingsPercent: savings
                )
            }
        }

        // For SKU switch retention, we must know the user's current price so we strictly lower it.
        guard let refPrice = referencePrice, let refDisplay = referenceDisplayPrice, refPrice > 0 else {
            return nil
        }

        let subscriptionCandidates = candidates.filter { candidate in
            candidate.planKind != .lifetime
                && candidate.productID != currentProductID
                && !neverOfferedIDs.contains(candidate.productID)
                && candidate.price > 0
                && candidate.price < refPrice
                && savingsPercent(referencePrice: refPrice, offerPrice: candidate.price) >= minimumSavingsPercent
        }

        // 2. Dedicated RevenueCat retention offering (subscription only).
        let dedicated = subscriptionCandidates.filter { retentionOfferingIDs.contains($0.offeringIdentifier.lowercased()) }
        if let picked = pickPreferredCandidate(from: dedicated, preferredKind: currentKind) {
            return ProOfferSelectionDecision(
                productID: picked.productID,
                planKind: picked.planKind,
                offeringIdentifier: picked.offeringIdentifier,
                promotionalOfferID: nil,
                referencePrice: refPrice,
                referenceDisplayPrice: refDisplay,
                offerPrice: picked.price,
                offerDisplayPrice: picked.displayPrice,
                savingsPercent: savingsPercent(referencePrice: refPrice, offerPrice: picked.price)
            )
        }

        // 3. Strictly cheaper approved subscription SKU with the exact same cadence (e.g. yearly.tier3 -> yearly.tier2).
        let sameKind = subscriptionCandidates.filter { $0.planKind == currentKind }
        if let cheapestSameKind = sameKind.min(by: { $0.price < $1.price }) {
            return ProOfferSelectionDecision(
                productID: cheapestSameKind.productID,
                planKind: cheapestSameKind.planKind,
                offeringIdentifier: cheapestSameKind.offeringIdentifier,
                promotionalOfferID: nil,
                referencePrice: refPrice,
                referenceDisplayPrice: refDisplay,
                offerPrice: cheapestSameKind.price,
                offerDisplayPrice: cheapestSameKind.displayPrice,
                savingsPercent: savingsPercent(referencePrice: refPrice, offerPrice: cheapestSameKind.price)
            )
        }

        return nil
    }

    /// Selects a win-back offer for a lapsed previous Pro subscriber by comparing available lower-priced
    /// subscription SKUs / Promotional Offers against the current standard paywall product.
    static func selectWinBack(
        status: ProSubscriptionStatus,
        standardProducts: [ProOfferCandidate],
        allCandidates: [ProOfferCandidate]
    ) -> ProOfferSelectionDecision? {
        guard status.isLapsedSubscriber else { return nil }

        let anchor = standardProducts.first(where: { $0.planKind == .yearly })
            ?? standardProducts.first(where: { $0.planKind == .monthly })
        guard let anchor, anchor.price > 0 else { return nil }

        // Check promotional offer on the anchor or previously owned product first.
        if let promo = anchor.promotionalOffers
            .filter({ $0.price >= 0 && $0.price < anchor.price })
            .min(by: { $0.price < $1.price }) {
            let savings = savingsPercent(referencePrice: anchor.price, offerPrice: promo.price)
            if savings >= minimumSavingsPercent {
                return ProOfferSelectionDecision(
                    productID: anchor.productID,
                    planKind: anchor.planKind,
                    offeringIdentifier: anchor.offeringIdentifier,
                    promotionalOfferID: promo.identifier,
                    referencePrice: anchor.price,
                    referenceDisplayPrice: anchor.displayPrice,
                    offerPrice: promo.price,
                    offerDisplayPrice: promo.displayPrice,
                    savingsPercent: savings
                )
            }
        }

        let subscriptionCandidates = allCandidates.filter { candidate in
            candidate.planKind != .lifetime
                && candidate.productID != anchor.productID
                && !neverOfferedIDs.contains(candidate.productID)
                && candidate.price > 0
                && candidate.price < anchor.price
                && savingsPercent(referencePrice: anchor.price, offerPrice: candidate.price) >= minimumSavingsPercent
        }

        let dedicated = subscriptionCandidates.filter {
            retentionOfferingIDs.contains($0.offeringIdentifier.lowercased())
                || rescueOfferingIDs.contains($0.offeringIdentifier.lowercased())
        }
        if let picked = pickPreferredCandidate(from: dedicated, preferredKind: anchor.planKind) {
            return makeDecision(candidate: picked, reference: anchor)
        }

        let sameKind = subscriptionCandidates.filter { $0.planKind == anchor.planKind }
        if let cheapest = sameKind.min(by: { $0.price < $1.price }) {
            return makeDecision(candidate: cheapest, reference: anchor)
        }

        return nil
    }

    private static func pickPreferredCandidate(
        from list: [ProOfferCandidate],
        preferredKind: PaywallPlanKind
    ) -> ProOfferCandidate? {
        guard !list.isEmpty else { return nil }
        if let sameKind = list.filter({ $0.planKind == preferredKind }).min(by: { $0.price < $1.price }) {
            return sameKind
        }
        if let yearly = list.filter({ $0.planKind == .yearly }).min(by: { $0.price < $1.price }) {
            return yearly
        }
        return list.min(by: { $0.price < $1.price })
    }

    private static func makeDecision(
        candidate: ProOfferCandidate,
        reference: ProOfferCandidate
    ) -> ProOfferSelectionDecision {
        ProOfferSelectionDecision(
            productID: candidate.productID,
            planKind: candidate.planKind,
            offeringIdentifier: candidate.offeringIdentifier,
            promotionalOfferID: nil,
            referencePrice: reference.price,
            referenceDisplayPrice: reference.displayPrice,
            offerPrice: candidate.price,
            offerDisplayPrice: candidate.displayPrice,
            savingsPercent: savingsPercent(referencePrice: reference.price, offerPrice: candidate.price)
        )
    }
}

// MARK: - Cooldown Guard (Never Nags or Traps Users)

enum ProRescueCooldownPolicy {
    static let lastShownKey = "pagepilot_rescue_offer_last_shown_at"
    static let cooldownInterval: TimeInterval = 7 * 24 * 60 * 60
    /// How often somebody has closed the paywall without buying
    static let closedCountKey = "pagepilot_paywall_closed_count"

    static func canPresentRescueOffer(
        alreadyShownInSession: Bool,
        lastShownDate: Date?,
        now: Date = Date(),
        forceShow: Bool = false
    ) -> Bool {
        if forceShow { return true }
        guard !alreadyShownInSession else { return false }
        guard let lastShownDate else { return true }
        return now.timeIntervalSince(lastShownDate) >= cooldownInterval
    }

    static func canPresent(
        alreadyShownInSession: Bool,
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> Bool {
        #if DEBUG
        let forceShow = ProcessInfo.processInfo.arguments.contains("-ForceShowRescueOffer")
        #else
        let forceShow = false
        #endif
        let lastDate = defaults.object(forKey: lastShownKey) as? Date
        return canPresentRescueOffer(
            alreadyShownInSession: alreadyShownInSession,
            lastShownDate: lastDate,
            now: now,
            forceShow: forceShow
        )
    }

    static func markPresented(defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(now, forKey: lastShownKey)
    }
}

// MARK: - Offer Materialization Helper

enum ProOfferBuilder {
    static func candidate(from product: ProPurchasableProduct) -> ProOfferCandidate {
        let promos: [ProOfferCandidate.PromotionalOfferCandidate] = product.discounts.compactMap { discount in
            guard let id = discount.offerIdentifier, !id.isEmpty else { return nil }
            return ProOfferCandidate.PromotionalOfferCandidate(
                identifier: id,
                price: discount.price,
                displayPrice: discount.localizedPriceString,
                numberOfPeriods: discount.numberOfPeriods
            )
        }
        return ProOfferCandidate(
            productID: product.id,
            planKind: product.planKind,
            price: product.price,
            displayPrice: product.displayPrice,
            offeringIdentifier: product.offeringIdentifier,
            promotionalOffers: promos
        )
    }

    static func materialize(
        decision: ProOfferSelectionDecision,
        kind: ProOfferKind,
        products: [ProPurchasableProduct],
        isTrialEligible: Bool = false,
        bundle: Bundle = .main
    ) -> ProResolvedOffer? {
        guard let target = products.first(where: {
            $0.id == decision.productID && $0.offeringIdentifier == decision.offeringIdentifier
        }) ?? products.first(where: { $0.id == decision.productID }) else {
            return nil
        }

        let promoDiscount: StoreProductDiscount? = decision.promotionalOfferID.flatMap { promoID in
            target.discounts.first(where: { $0.offerIdentifier == promoID })
        }

        let isTrial = isTrialEligible && promoDiscount == nil && target.trialPeriod != nil

        let disclosure: String
        if let promoDiscount {
            disclosure = String(
                format: NSLocalizedString("retention_offer_promo_disclosure", bundle: bundle, comment: ""),
                promoDiscount.localizedPriceString,
                target.displayPrice
            )
        } else {
            disclosure = PaywallSubscriptionCopy.purchaseDisclosure(
                kind: target.planKind,
                displayPrice: target.displayPrice,
                isTrialEligible: isTrial,
                trialPeriod: isTrial ? target.trialPeriod : nil,
                billingPeriod: target.billingPeriod,
                bundle: bundle
            )
        }

        return ProResolvedOffer(
            id: "\(kind.rawValue):\(target.id):\(decision.promotionalOfferID ?? "base")",
            kind: kind,
            targetProduct: target,
            promotionalDiscount: promoDiscount,
            planKind: target.planKind,
            referenceDisplayPrice: decision.referenceDisplayPrice,
            offerDisplayPrice: decision.offerDisplayPrice,
            savingsPercent: decision.savingsPercent,
            renewalDisclosure: disclosure,
            isFirstYear: promoDiscount != nil,
            isTrial: isTrial,
            isDebugPreview: false
        )
    }

    #if DEBUG
    static func debugPreviewOffer(kind: ProOfferKind) -> ProResolvedOffer {
        let isChinese = AppAppearancePreferences.language == .simplifiedChinese
        let reference = isChinese ? "¥88" : "$12.99"
        let discounted = isChinese ? "¥68" : "$9.99"
        let savings = 23
        let disclosure = String(
            format: NSLocalizedString("paywall_purchase_disclosure_paid", comment: ""),
            isChinese ? "¥68 / 年" : "$9.99 / year"
        )
        return ProResolvedOffer(
            id: "debug:\(kind.rawValue)",
            kind: kind,
            targetProduct: nil,
            promotionalDiscount: nil,
            planKind: .yearly,
            referenceDisplayPrice: reference,
            offerDisplayPrice: discounted,
            savingsPercent: savings,
            renewalDisclosure: disclosure,
            isDebugPreview: true
        )
    }
    #endif
}
