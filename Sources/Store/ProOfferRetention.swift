//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import RevenueCat
import StoreKit

// MARK: - Subscription Status Snapshot

struct ProSubscriptionStatus: Equatable {
    let isActive: Bool
    let productID: String?
    let planKind: PaywallPlanKind?
    let willRenew: Bool
    let expirationDate: Date?
    let isInTrial: Bool
    let hasPriorSubscription: Bool
    var startDate: Date?
    var hasBillingIssue = false

    static let empty = ProSubscriptionStatus(
        isActive: false, productID: nil, planKind: nil, willRenew: false,
        expirationDate: nil, isInTrial: false, hasPriorSubscription: false
    )

    var isLifetime: Bool { isActive && (planKind == .lifetime || expirationDate == nil) }
    var isAutoRenewingSubscription: Bool { isActive && !isLifetime }
    var isCancelledPendingExpiry: Bool { isAutoRenewingSubscription && !willRenew && expirationDate != nil }
    var isLapsedSubscriber: Bool { !isActive && hasPriorSubscription }

    /// Active Lifetime / StoreKit-fallback / offline-cached Pro users whose `startDate`
    /// is nil fall back to `.distantPast` so reading stats are never wiped to zero.
    func effectiveReadingStartDate(hasProAccess: Bool) -> Date? {
        if let startDate { return startDate }
        return !isLapsedSubscriber && (isActive || hasProAccess) ? .distantPast : nil
    }

    static func from(customerInfo: CustomerInfo) -> ProSubscriptionStatus {
        let hasAnyPurchasedPro = customerInfo.allPurchasedProductIdentifiers.contains(where: ProPurchaseManager.isProProductID)
        guard let entitlement = customerInfo.entitlements[RevenueCatEntitlementSource.entitlementID] else {
            return ProSubscriptionStatus(
                isActive: false, productID: nil, planKind: nil, willRenew: false,
                expirationDate: nil, isInTrial: false, hasPriorSubscription: hasAnyPurchasedPro
            )
        }

        let productID = entitlement.productIdentifier
        let earlierStarts = customerInfo.subscriptionsByProductIdentifier
            .filter { ProPurchaseManager.isProProductID($0.key) }
            .map(\.value.originalPurchaseDate)
        let nonSubscriptionStarts = customerInfo.nonSubscriptions
            .filter { ProPurchaseManager.isProProductID($0.productIdentifier) }
            .map(\.purchaseDate)
        return ProSubscriptionStatus(
            isActive: entitlement.isActive,
            productID: productID,
            planKind: PaywallPlanKind(productID: productID),
            willRenew: entitlement.willRenew,
            expirationDate: entitlement.expirationDate,
            isInTrial: entitlement.periodType == .trial,
            hasPriorSubscription: hasAnyPurchasedPro || !productID.isEmpty,
            startDate: (earlierStarts + nonSubscriptionStarts + [entitlement.originalPurchaseDate, entitlement.latestPurchaseDate]).compactMap { $0 }.min(),
            hasBillingIssue: entitlement.billingIssueDetectedAt != nil
        )
    }
}

// MARK: - Desk Subscription Notices

enum ProDeskNotice: Equatable {
    case endsSoon(Date)
    case ended
    case leaving

    static let soon: TimeInterval = 3 * 86400
    private static let defaultsKey = "pagepilot_pro_notices"

    static func notice(for status: ProSubscriptionStatus, wantsTrialReminder: Bool, lastNoticed: [String: Date], now: Date = Date()) -> ProDeskNotice? {
        guard let end = status.expirationDate else { return nil }
        if status.isLapsedSubscriber { return lastNoticed[key(.ended)] == end ? nil : .ended }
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

    static func lastNoticed(defaults: UserDefaults = .standard) -> [String: Date] {
        defaults.dictionary(forKey: defaultsKey) as? [String: Date] ?? [:]
    }

    static func markNoticed(_ notice: ProDeskNotice, end: Date, defaults: UserDefaults = .standard) {
        defaults.set(lastNoticed(defaults: defaults).merging([key(notice): end]) { $1 }, forKey: defaultsKey)
    }
}

// MARK: - Purchasable Product & Resolved Offer

struct ProPurchasableProduct: Identifiable {
    let storeProduct: StoreProduct
    let package: Package?
    let offeringIdentifier: String

    var id: String { storeProduct.productIdentifier }
    var displayPrice: String { storeProduct.localizedPriceString }
    var price: Decimal { storeProduct.price }
    var discounts: [StoreProductDiscount] { storeProduct.discounts }
    var planKind: PaywallPlanKind { package?.paywallPlanKind ?? PaywallPlanKind(productID: id) }
    var billingPeriod: PaywallBillingPeriod? { storeProduct.paywallBillingPeriod }
    var trialPeriod: PaywallTrialPeriod? { storeProduct.paywallTrialPeriod }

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
        self.init(package: proStoreProduct.package)
    }
}

enum ProOfferKind: String, Equatable {
    case abandonedCheckoutRescue = "abandoned_checkout_rescue"
    case welcomeSpecialOffer = "welcome_special_offer"
    case cancelRetention = "cancel_retention"
    case trialCancelSpecialOffer = "trial_cancel_special_offer"
    case comebackSpecialOffer = "comeback_special_offer"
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
    var isFirstYear = false
    var isTrial = false
    var expiresAt: Date? = nil
    let isDebugPreview: Bool

    var targetProductID: String { targetProduct?.id ?? id }
    var offeringIdentifier: String { targetProduct?.offeringIdentifier ?? "debug_preview" }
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
    let hasFreeTrial: Bool

    init(
        productID: String,
        planKind: PaywallPlanKind,
        price: Decimal,
        displayPrice: String,
        offeringIdentifier: String,
        promotionalOffers: [PromotionalOfferCandidate] = [],
        hasFreeTrial: Bool = false
    ) {
        self.productID = productID
        self.planKind = planKind
        self.price = price
        self.displayPrice = displayPrice
        self.offeringIdentifier = offeringIdentifier
        self.promotionalOffers = promotionalOffers
        self.hasFreeTrial = hasFreeTrial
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
    static let rescueOfferingIDs: Set<String> = ["welcome_offer", "special_offer", "rescue_offer", "checkout_rescue", "exit_offer"]
    static let retentionOfferingIDs: Set<String> = ["retention_offer", "cancel_retention", "winback_offer"]
    static let minimumSavingsPercent = 10
    static let neverOfferedIDs: Set<String> = [
        ProPurchaseManager.monthlyProductID,
        ProPurchaseManager.yearlyProductID,
        ProPurchaseManager.yearlyNoTrialProductID,
        ProPurchaseManager.lifetimeProductID,
    ]

    static func savingsPercent(referencePrice: Decimal, offerPrice: Decimal) -> Int {
        guard referencePrice > 0, offerPrice >= 0, offerPrice < referencePrice else { return 0 }
        var mutable = ((referencePrice - offerPrice) / referencePrice) * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &mutable, 0, .plain)
        return max(0, min(95, NSDecimalNumber(decimal: rounded).intValue))
    }

    static func selectAbandonedCheckoutRescue(
        abandoned: ProOfferCandidate,
        candidates: [ProOfferCandidate],
        excludeTrialProducts: Bool = false
    ) -> ProOfferSelectionDecision? {
        guard abandoned.price > 0 else { return nil }
        let cheaper = cheaperCandidates(from: candidates, than: abandoned, subscriptionsOnly: false, excludeTrials: excludeTrialProducts)
        return selectBest(from: cheaper, dedicatedOfferings: rescueOfferingIDs, preferredKind: abandoned.planKind, reference: abandoned)
    }

    static func selectCancelRetention(
        status: ProSubscriptionStatus,
        candidates: [ProOfferCandidate]
    ) -> ProOfferSelectionDecision? {
        guard status.isAutoRenewingSubscription,
              let currentProductID = status.productID,
              let current = candidates.first(where: { $0.productID == currentProductID }),
              current.price > 0 else { return nil }

        if let promo = promoDecision(for: current) { return promo }

        let currentKind = status.planKind ?? PaywallPlanKind(productID: currentProductID)
        let isCancelledTrial = status.isInTrial && !status.willRenew
        let cheaper = cheaperCandidates(
            from: candidates,
            than: current,
            subscriptionsOnly: true,
            excludeTrials: isCancelledTrial
        )
        let offerings = isCancelledTrial ? retentionOfferingIDs.union(rescueOfferingIDs) : retentionOfferingIDs
        return selectBest(from: cheaper, dedicatedOfferings: offerings, preferredKind: currentKind, reference: current)
    }

    static func selectComebackSpecialOffer(
        standardProducts: [ProOfferCandidate],
        allCandidates: [ProOfferCandidate],
        excludeTrialProducts: Bool = false
    ) -> ProOfferSelectionDecision? {
        guard let anchor = standardProducts.first(where: { $0.planKind == .yearly })
            ?? standardProducts.first(where: { $0.planKind == .monthly }),
              anchor.price > 0 else { return nil }

        if let promo = promoDecision(for: anchor) { return promo }

        let cheaper = cheaperCandidates(
            from: allCandidates,
            than: anchor,
            subscriptionsOnly: false,
            excludeTrials: excludeTrialProducts
        )
        return selectBest(
            from: cheaper,
            dedicatedOfferings: rescueOfferingIDs.union(retentionOfferingIDs),
            preferredKind: anchor.planKind,
            reference: anchor
        )
    }

    static func selectWinBack(
        status: ProSubscriptionStatus,
        standardProducts: [ProOfferCandidate],
        allCandidates: [ProOfferCandidate]
    ) -> ProOfferSelectionDecision? {
        guard status.isLapsedSubscriber,
              let anchor = standardProducts.first(where: { $0.planKind == .yearly })
                  ?? standardProducts.first(where: { $0.planKind == .monthly }),
              anchor.price > 0 else { return nil }

        if let promo = promoDecision(for: anchor) { return promo }

        let cheaper = cheaperCandidates(from: allCandidates, than: anchor, subscriptionsOnly: true, excludeTrials: false)
        return selectBest(
            from: cheaper,
            dedicatedOfferings: retentionOfferingIDs.union(rescueOfferingIDs),
            preferredKind: anchor.planKind,
            reference: anchor
        )
    }

    private static func promoDecision(for reference: ProOfferCandidate) -> ProOfferSelectionDecision? {
        guard let promo = reference.promotionalOffers
            .filter({ $0.price >= 0 && $0.price < reference.price })
            .min(by: { $0.price < $1.price }) else { return nil }
        let savings = savingsPercent(referencePrice: reference.price, offerPrice: promo.price)
        guard savings >= minimumSavingsPercent else { return nil }
        return ProOfferSelectionDecision(
            productID: reference.productID, planKind: reference.planKind,
            offeringIdentifier: reference.offeringIdentifier, promotionalOfferID: promo.identifier,
            referencePrice: reference.price, referenceDisplayPrice: reference.displayPrice,
            offerPrice: promo.price, offerDisplayPrice: promo.displayPrice, savingsPercent: savings
        )
    }

    private static func cheaperCandidates(
        from candidates: [ProOfferCandidate],
        than reference: ProOfferCandidate,
        subscriptionsOnly: Bool,
        excludeTrials: Bool
    ) -> [ProOfferCandidate] {
        candidates.filter { candidate in
            (!subscriptionsOnly || candidate.planKind != .lifetime)
                && candidate.productID != reference.productID
                && !neverOfferedIDs.contains(candidate.productID)
                && (!excludeTrials || !candidate.hasFreeTrial)
                && candidate.price > 0
                && candidate.price < reference.price
                && savingsPercent(referencePrice: reference.price, offerPrice: candidate.price) >= minimumSavingsPercent
        }
    }

    private static func selectBest(
        from cheaper: [ProOfferCandidate],
        dedicatedOfferings: Set<String>,
        preferredKind: PaywallPlanKind,
        reference: ProOfferCandidate
    ) -> ProOfferSelectionDecision? {
        guard !cheaper.isEmpty else { return nil }
        let dedicated = cheaper.filter { dedicatedOfferings.contains($0.offeringIdentifier.lowercased()) }
        if let picked = pickPreferredCandidate(from: dedicated, preferredKind: preferredKind) {
            return makeDecision(candidate: picked, reference: reference)
        }
        if let cheapestSameKind = cheaper.filter({ $0.planKind == preferredKind }).min(by: { $0.price < $1.price }) {
            return makeDecision(candidate: cheapestSameKind, reference: reference)
        }
        return nil
    }

    private static func pickPreferredCandidate(from list: [ProOfferCandidate], preferredKind: PaywallPlanKind) -> ProOfferCandidate? {
        guard !list.isEmpty else { return nil }
        return list.filter { $0.planKind == preferredKind }.min { $0.price < $1.price }
            ?? list.filter { $0.planKind == .yearly }.min { $0.price < $1.price }
            ?? list.min { $0.price < $1.price }
    }

    private static func makeDecision(candidate: ProOfferCandidate, reference: ProOfferCandidate) -> ProOfferSelectionDecision {
        ProOfferSelectionDecision(
            productID: candidate.productID, planKind: candidate.planKind,
            offeringIdentifier: candidate.offeringIdentifier, promotionalOfferID: nil,
            referencePrice: reference.price, referenceDisplayPrice: reference.displayPrice,
            offerPrice: candidate.price, offerDisplayPrice: candidate.displayPrice,
            savingsPercent: savingsPercent(referencePrice: reference.price, offerPrice: candidate.price)
        )
    }
}

// MARK: - Cooldown Guard

enum ProRescueCooldownPolicy {
    static let lastShownKey = "pagepilot_rescue_offer_last_shown_at"
    static let cooldownInterval: TimeInterval = 7 * 24 * 60 * 60
    static let closedCountKey = "pagepilot_paywall_closed_count"

    static func canPresentRescueOffer(
        alreadyShownInSession: Bool,
        lastShownDate: Date?,
        now: Date = Date(),
        forceShow: Bool = false
    ) -> Bool {
        if forceShow { return true }
        guard !alreadyShownInSession else { return false }
        return lastShownDate.map { now.timeIntervalSince($0) >= cooldownInterval } ?? true
    }

    static func canPresent(alreadyShownInSession: Bool, defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        #if DEBUG
        let forceShow = ProcessInfo.processInfo.arguments.contains("-ForceShowRescueOffer")
        #else
        let forceShow = false
        #endif
        return canPresentRescueOffer(
            alreadyShownInSession: alreadyShownInSession,
            lastShownDate: defaults.object(forKey: lastShownKey) as? Date,
            now: now,
            forceShow: forceShow
        )
    }

    static func markPresented(defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(now, forKey: lastShownKey)
    }
}

// MARK: - Long-Inactivity Comeback Special Offer Policy

enum InactivitySpecialOfferPolicy {
    static let lastActiveKey = "pagepilot_last_app_active_at"
    static let lastShownKey = "pagepilot_comeback_offer_last_shown_at"
    static let minimumInactivityInterval: TimeInterval = 7 * 24 * 60 * 60
    static let cooldownInterval: TimeInterval = 14 * 24 * 60 * 60

    @MainActor
    private(set) static var pendingInactivityGap: TimeInterval = 0

    /// Captures the gap since the previous foreground session and updates `lastActiveKey`.
    @MainActor
    @discardableResult
    static func recordAppActive(defaults: UserDefaults = .standard, now: Date = Date()) -> TimeInterval {
        let previous = defaults.object(forKey: lastActiveKey) as? Date
        defaults.set(now, forKey: lastActiveKey)
        guard let previous else { return 0 }
        let gap = max(0, now.timeIntervalSince(previous))
        if gap >= minimumInactivityInterval {
            pendingInactivityGap = max(pendingInactivityGap, gap)
        }
        return gap
    }

    static func shouldPresentOffer(
        hasProAccess: Bool,
        hasSeenOnboarding: Bool,
        inactivityGap: TimeInterval,
        lastShownDate: Date?,
        alreadyShownInSession: Bool,
        now: Date = Date(),
        forceShow: Bool = false
    ) -> Bool {
        if forceShow { return !hasProAccess && !alreadyShownInSession }
        guard !hasProAccess, hasSeenOnboarding, !alreadyShownInSession else { return false }
        guard inactivityGap >= minimumInactivityInterval else { return false }
        return lastShownDate.map { now.timeIntervalSince($0) >= cooldownInterval } ?? true
    }

    @MainActor
    static func canPresentNow(
        hasProAccess: Bool,
        hasSeenOnboarding: Bool,
        alreadyShownInSession: Bool,
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> Bool {
        #if DEBUG
        let forceShow = ProcessInfo.processInfo.arguments.contains("-ForceShowComebackOffer")
        #else
        let forceShow = false
        #endif
        return shouldPresentOffer(
            hasProAccess: hasProAccess,
            hasSeenOnboarding: hasSeenOnboarding,
            inactivityGap: pendingInactivityGap,
            lastShownDate: defaults.object(forKey: lastShownKey) as? Date,
            alreadyShownInSession: alreadyShownInSession,
            now: now,
            forceShow: forceShow
        )
    }

    @MainActor
    static func markPresented(defaults: UserDefaults = .standard, now: Date = Date()) {
        pendingInactivityGap = 0
        defaults.set(now, forKey: lastShownKey)
    }
}

// MARK: - Offer Materialization Helper

enum ProOfferBuilder {
    static func candidate(from product: ProPurchasableProduct) -> ProOfferCandidate {
        let promos = product.discounts.compactMap { discount -> ProOfferCandidate.PromotionalOfferCandidate? in
            guard let id = discount.offerIdentifier, !id.isEmpty else { return nil }
            return .init(identifier: id, price: discount.price, displayPrice: discount.localizedPriceString, numberOfPeriods: discount.numberOfPeriods)
        }
        return ProOfferCandidate(
            productID: product.id, planKind: product.planKind, price: product.price,
            displayPrice: product.displayPrice, offeringIdentifier: product.offeringIdentifier,
            promotionalOffers: promos, hasFreeTrial: product.trialPeriod != nil
        )
    }

    static func materialize(
        decision: ProOfferSelectionDecision,
        kind: ProOfferKind,
        products: [ProPurchasableProduct],
        isTrialEligible: Bool = false,
        expiresAt: Date? = nil,
        bundle: Bundle = .main
    ) -> ProResolvedOffer? {
        guard let target = products.first(where: { $0.id == decision.productID && $0.offeringIdentifier == decision.offeringIdentifier })
            ?? products.first(where: { $0.id == decision.productID }) else { return nil }

        let promoDiscount = decision.promotionalOfferID.flatMap { promoID in
            target.discounts.first { $0.offerIdentifier == promoID }
        }
        let isTrial = isTrialEligible && promoDiscount == nil && target.trialPeriod != nil
        let disclosure = promoDiscount.map {
            String(
                format: NSLocalizedString("retention_offer_promo_disclosure", bundle: bundle, comment: ""),
                $0.localizedPriceString, target.displayPrice
            )
        } ?? PaywallSubscriptionCopy.purchaseDisclosure(
            kind: target.planKind, displayPrice: target.displayPrice, isTrialEligible: isTrial,
            trialPeriod: isTrial ? target.trialPeriod : nil, billingPeriod: target.billingPeriod, bundle: bundle
        )

        return ProResolvedOffer(
            id: "\(kind.rawValue):\(target.id):\(decision.promotionalOfferID ?? "base")",
            kind: kind, targetProduct: target, promotionalDiscount: promoDiscount, planKind: target.planKind,
            referenceDisplayPrice: decision.referenceDisplayPrice, offerDisplayPrice: decision.offerDisplayPrice,
            savingsPercent: decision.savingsPercent, renewalDisclosure: disclosure,
            isFirstYear: promoDiscount != nil, isTrial: isTrial, expiresAt: expiresAt, isDebugPreview: false
        )
    }

    #if DEBUG
    static func debugPreviewOffer(kind: ProOfferKind, expiresAt: Date? = nil) -> ProResolvedOffer {
        let isChinese = AppAppearancePreferences.language == .simplifiedChinese
        let isSpecial = kind == .welcomeSpecialOffer || kind == .comebackSpecialOffer || kind == .trialCancelSpecialOffer
        let offerPrice = isSpecial ? (isChinese ? "¥58" : "$8.99") : (isChinese ? "¥68" : "$9.99")
        let referencePrice = isChinese ? "¥88" : "$12.99"
        let savings = isSpecial ? (isChinese ? 34 : 31) : 23
        let disclosure = String(
            format: NSLocalizedString("paywall_purchase_disclosure_paid", comment: ""),
            isChinese ? "\(offerPrice) / 年" : "\(offerPrice) / year"
        )
        let resolvedExpiry = kind == .welcomeSpecialOffer ? (expiresAt ?? Date().addingTimeInterval(PaywallExperimentPolicy.defaultSpecialOfferDuration)) : expiresAt
        return ProResolvedOffer(
            id: "debug:\(kind.rawValue)", kind: kind, targetProduct: nil, promotionalDiscount: nil, planKind: .yearly,
            referenceDisplayPrice: referencePrice, offerDisplayPrice: offerPrice,
            savingsPercent: savings, renewalDisclosure: disclosure,
            isFirstYear: kind == .trialCancelSpecialOffer,
            expiresAt: resolvedExpiry, isDebugPreview: true
        )
    }
    #endif
}
