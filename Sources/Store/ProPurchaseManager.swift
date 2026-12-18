//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import UIKit

enum ProPurchaseError: Error, LocalizedError {
    case productNotFound
    case purchaseFailed
    case verificationFailed
    case userCancelled
    case pending
    case restoreFailed
    case noPurchasesToRestore

    var errorDescription: String? {
        switch self {
        case .productNotFound:
            return NSLocalizedString("purchase_error_product_not_found", comment: "")
        case .purchaseFailed:
            return NSLocalizedString("purchase_error_failed", comment: "")
        case .verificationFailed:
            return NSLocalizedString("purchase_error_verification", comment: "")
        case .userCancelled:
            return NSLocalizedString("purchase_error_cancelled", comment: "")
        case .pending:
            return NSLocalizedString("purchase_error_pending", comment: "")
        case .restoreFailed:
            return NSLocalizedString("purchase_error_restore_failed", comment: "")
        case .noPurchasesToRestore:
            return NSLocalizedString("purchase_error_no_purchases_to_restore", comment: "")
        }
    }
}

enum ProAccessOverride: String, CaseIterable, Identifiable {
    case automatic = "auto"
    case forcedPro = "forced_pro"
    case forcedFree = "forced_free"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .automatic:
            return NSLocalizedString("pro_override_auto", comment: "")
        case .forcedPro:
            return NSLocalizedString("pro_override_forced_pro", comment: "")
        case .forcedFree:
            return NSLocalizedString("pro_override_forced_free", comment: "")
        }
    }
}

final class ProPurchaseManager: ObservableObject {
    static let shared = ProPurchaseManager(source: RevenueCatEntitlementSource())

    static let monthlyProductID = "com.panyang.PagePilot.pro.monthly"
    static let yearlyProductID = "com.panyang.PagePilot.pro.yearly"
    static let lifetimeProductID = "com.panyang.PagePilot.pro.lifetime"

    private let defaults: UserDefaults
    private let source: ProEntitlementSource
    private let accessDidChange: @MainActor (Bool) -> Void
    private let proKey = "entitlements_isPro"
    private let overrideKey = "pagepilot_pro_access_override"
    private let developerModeKey = "pagepilot_developer_mode_enabled"
    static let migrationKey = "revenuecat_synced_v1"

    private var foregroundObserver: NSObjectProtocol?
    private(set) var products: [ProStoreProduct] = []
    private(set) var offerProducts: [ProPurchasableProduct] = []
    @Published private(set) var subscriptionStatus: ProSubscriptionStatus = .empty
    @MainActor private var entitlementRefreshTask: Task<Bool, Never>?

    // MARK: - Access & Developer Override

    /// Override mode for development and testing.
    var overrideMode: ProAccessOverride {
        get {
            guard let raw = defaults.string(forKey: overrideKey),
                  let mode = ProAccessOverride(rawValue: raw) else {
                return .automatic
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: overrideKey)
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    notifyAccessChange()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.notifyAccessChange()
                }
            }
        }
    }

    var isDeveloperModeEnabled: Bool {
        get {
            #if DEBUG
            return true
            #else
            return defaults.bool(forKey: developerModeKey)
            #endif
        }
        set {
            defaults.set(newValue, forKey: developerModeKey)
            objectWillChange.send()
        }
    }

    func toggleDeveloperMode() {
        isDeveloperModeEnabled.toggle()
    }

    @MainActor
    func setOverrideMode(_ mode: ProAccessOverride) {
        overrideMode = mode
    }

    @MainActor
    func resetLocalPurchaseState() {
        defaults.removeObject(forKey: proKey)
        defaults.removeObject(forKey: Self.migrationKey)
        defaults.removeObject(forKey: overrideKey)
        notifyAccessChange()
    }

    @MainActor
    private func notifyAccessChange() {
        let currentAccess = hasProAccess
        objectWillChange.send()
        NotificationCenter.default.post(name: .proAccessDidChange, object: currentAccess)
        accessDidChange(currentAccess)
    }

    /// Whether the user has full Pro access.
    var hasProAccess: Bool {
        switch overrideMode {
        case .forcedPro:
            return true
        case .forcedFree:
            return false
        case .automatic:
            return defaults.bool(forKey: proKey)
        }
    }

    // MARK: - Init

    init(
        source: ProEntitlementSource,
        defaults: UserDefaults = .standard,
        automaticallyStart: Bool = true,
        accessDidChange: @escaping @MainActor (Bool) -> Void = { _ in
            // Keep discovery available to everyone. Remote commands require Pro.
            WatchPageTurnService.shared.enableIPadRelay()
            WatchPageTurnService.shared.prepareIPadRelay()
        }
    ) {
        self.source = source
        self.defaults = defaults
        self.accessDidChange = accessDidChange
        guard automaticallyStart else { return }
        source.startObserving { [weak self] hasPro in
            guard let self, self.defaults.bool(forKey: Self.migrationKey) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if hasPro {
                    await self.updateProAccess(true)
                } else {
                    // An empty delegate update is not proof that a valid Apple
                    // purchase has expired. Reconfirm through the guarded source.
                    await self.verifyCurrentEntitlements()
                }
            }
        }
        setupForegroundObservation()

        // Cached access keeps Pro available while RevenueCat refreshes or offline.
        if hasProAccess {
            Task { @MainActor in
                accessDidChange(true)
            }
        }

        Task { @MainActor in await loadProducts() }
    }

    deinit {
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Products Loading

    @discardableResult
    @MainActor
    func loadProducts() async -> [ProStoreProduct] {
        do {
            let fetchedProducts = try await source.loadProducts()
            self.products = fetchedProducts.sorted { p1, p2 in
                if p1.planKind.displayOrder != p2.planKind.displayOrder {
                    return p1.planKind.displayOrder < p2.planKind.displayOrder
                }
                return p1.id < p2.id
            }
            print("ProPurchaseManager: loaded \(products.count) product(s): \(products.map { $0.id })")
        } catch {
            print("ProPurchaseManager: Failed to load products: \(error)")
        }
        return products
    }

    /// "$4.99/year", while the store has told us
    @MainActor
    func pricePhrase(of productID: String?) -> String? {
        guard let product = products.first(where: { $0.id == productID }), let period = product.billingPeriod else { return nil }
        return PaywallSubscriptionCopy.subscriptionPricePhrase(displayPrice: product.displayPrice, billingPeriod: period)
    }

    // MARK: - Purchase

    func trialEligibility(for products: [ProStoreProduct]) async -> [String: Bool] {
        await source.trialEligibility(for: products)
    }

    @MainActor
    func purchase(
        _ product: ProStoreProduct,
        source analyticsSource: String = "paywall_sheet",
        isTrialEligible: Bool = false
    ) async throws {
        guard !isProcessingPurchase else { throw ProPurchaseError.pending }
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }
        Analytics.shared.log(.purchaseStarted(
            productID: product.id,
            source: analyticsSource,
            isTrial: isTrialEligible,
            offeringID: product.offeringIdentifier
        ))
        do {
            let hasPro = try await source.purchase(product)
            guard hasPro else { throw ProPurchaseError.verificationFailed }
            defaults.set(true, forKey: Self.migrationKey)
            if overrideMode == .forcedFree {
                defaults.removeObject(forKey: overrideKey)
            }
            await updateProAccess(hasPro)
            Analytics.shared.log(.purchaseSucceeded(
                productID: product.id,
                source: analyticsSource,
                isTrial: isTrialEligible,
                offeringID: product.offeringIdentifier
            ))
        } catch ProPurchaseError.userCancelled {
            Analytics.shared.log(.purchaseCancelled(
                productID: product.id,
                source: analyticsSource,
                offeringID: product.offeringIdentifier
            ))
            throw ProPurchaseError.userCancelled
        } catch ProPurchaseError.pending {
            Analytics.shared.log(.purchasePending)
            throw ProPurchaseError.pending
        }
    }

    @MainActor private var isProcessingPurchase = false

    // MARK: - Rescue & Cancel Retention Offers

    @discardableResult
    @MainActor
    func refreshSubscriptionStatus(forceRefresh: Bool = false) async -> ProSubscriptionStatus {
        let fetched = await source.fetchSubscriptionStatus(forceRefresh: forceRefresh)
        if fetched != subscriptionStatus {
            subscriptionStatus = fetched
        }
        return fetched
    }

    @discardableResult
    @MainActor
    func loadOfferProducts(forceReload: Bool = false) async -> [ProPurchasableProduct] {
        if !forceReload, !offerProducts.isEmpty {
            return offerProducts
        }
        let fetched = await source.loadOfferProducts()
        offerProducts = fetched
        return fetched
    }

    @MainActor
    func resolveAbandonedCheckoutRescue(for abandonedProduct: ProStoreProduct) async -> ProResolvedOffer? {
        let available = await loadOfferProducts()
        guard !available.isEmpty else { return nil }

        let abandonedCandidate = ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: abandonedProduct))
        let candidates = available.map(ProOfferBuilder.candidate(from:))
        guard let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandonedCandidate,
            candidates: candidates
        ) else {
            return nil
        }
        // The free trial belongs to the subscription group, so the cheaper plan starts with it, too.
        let isTrialEligible = await trialEligibility(for: [abandonedProduct])[abandonedProduct.id] ?? false

        return ProOfferBuilder.materialize(
            decision: decision,
            kind: .abandonedCheckoutRescue,
            products: available,
            isTrialEligible: isTrialEligible
        )
    }

    @MainActor
    func resolveCancelRetentionOffer(forceRefresh: Bool = false) async -> ProResolvedOffer? {
        let status = await refreshSubscriptionStatus(forceRefresh: forceRefresh)
        guard status.isAutoRenewingSubscription else { return nil }

        let available = await loadOfferProducts(forceReload: forceRefresh)
        guard !available.isEmpty else { return nil }

        let candidates = available.map(ProOfferBuilder.candidate(from:))
        guard let decision = ProOfferSelectionPolicy.selectCancelRetention(
            status: status,
            candidates: candidates
        ) else {
            return nil
        }

        return ProOfferBuilder.materialize(
            decision: decision,
            kind: .cancelRetention,
            products: available
        )
    }

    @MainActor
    func resolveWinBackOffer() async -> ProResolvedOffer? {
        let status = await refreshSubscriptionStatus(forceRefresh: false)
        guard status.isLapsedSubscriber else { return nil }

        let standard = products.isEmpty ? await loadProducts() : products
        let available = await loadOfferProducts()
        guard !standard.isEmpty, !available.isEmpty else { return nil }

        let standardCandidates = standard.map { ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: $0)) }
        let allCandidates = available.map(ProOfferBuilder.candidate(from:))
        guard let decision = ProOfferSelectionPolicy.selectWinBack(
            status: status,
            standardProducts: standardCandidates,
            allCandidates: allCandidates
        ) else {
            return nil
        }

        return ProOfferBuilder.materialize(
            decision: decision,
            kind: .winBack,
            products: available
        )
    }

    @MainActor
    func purchaseOffer(
        _ offer: ProResolvedOffer,
        source analyticsSource: String
    ) async throws {
        guard !isProcessingPurchase else { throw ProPurchaseError.pending }
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }

        Analytics.shared.log(.purchaseStarted(
            productID: offer.targetProductID,
            source: analyticsSource,
            isTrial: offer.isTrial,
            offeringID: offer.offeringIdentifier
        ))
        do {
            let hasPro = try await source.purchaseOffer(offer)
            guard hasPro else { throw ProPurchaseError.verificationFailed }
            defaults.set(true, forKey: Self.migrationKey)
            if overrideMode == .forcedFree {
                defaults.removeObject(forKey: overrideKey)
            }
            await updateProAccess(hasPro)
            _ = await refreshSubscriptionStatus(forceRefresh: true)
            Analytics.shared.log(.purchaseSucceeded(
                productID: offer.targetProductID,
                source: analyticsSource,
                isTrial: offer.isTrial,
                offeringID: offer.offeringIdentifier
            ))
            switch offer.kind {
            case .abandonedCheckoutRescue:
                Analytics.shared.log(.rescueOfferAccepted(
                    productID: offer.targetProductID,
                    savingsPercent: offer.savingsPercent,
                    source: analyticsSource
                ))
            case .cancelRetention, .winBack:
                Analytics.shared.log(.retentionOfferAccepted(
                    productID: offer.targetProductID,
                    kind: offer.kind.rawValue,
                    savingsPercent: offer.savingsPercent
                ))
            }
        } catch ProPurchaseError.userCancelled {
            Analytics.shared.log(.purchaseCancelled(
                productID: offer.targetProductID,
                source: analyticsSource,
                offeringID: offer.offeringIdentifier
            ))
            throw ProPurchaseError.userCancelled
        } catch ProPurchaseError.pending {
            Analytics.shared.log(.purchasePending)
            throw ProPurchaseError.pending
        }
    }

    // MARK: - Restore

    @discardableResult
    @MainActor
    func restorePurchases() async throws -> Bool {
        guard !isProcessingPurchase else { throw ProPurchaseError.pending }
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }
        do {
            let hasPro = try await source.restorePurchases()
            defaults.set(true, forKey: Self.migrationKey)
            if hasPro && overrideMode == .forcedFree {
                defaults.removeObject(forKey: overrideKey)
            }
            await updateProAccess(hasPro)
            if hasPro {
                Analytics.shared.log(.purchaseRestored)
            }
            return hasPro
        } catch {
            print("Restore failed: \(error)")
            throw ProPurchaseError.restoreFailed
        }
    }

    // MARK: - Verification

    @MainActor
    func verifyCurrentEntitlements() async {
        await syncCurrentEntitlements()
    }

    // MARK: - Foreground Re-verification

    private func setupForegroundObservation() {
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { [weak self] in
                await self?.verifyCurrentEntitlements()
            }
        }
    }

    // MARK: - Helpers

    @discardableResult
    @MainActor
    private func syncCurrentEntitlements() async -> Bool {
        if let entitlementRefreshTask { return await entitlementRefreshTask.value }
        let task = Task { @MainActor in
            do {
                let hasPro: Bool
                if defaults.bool(forKey: Self.migrationKey) {
                    hasPro = try await source.currentEntitlement()
                } else {
                    hasPro = try await source.syncPurchases()
                    defaults.set(true, forKey: Self.migrationKey)
                }
                await updateProAccess(hasPro)
                _ = await refreshSubscriptionStatus(forceRefresh: false)
                return hasProAccess
            } catch {
                print("Entitlement sync failed (keeping current Pro state \(hasProAccess)): \(error)")
                // DEBUG override must work even when the backend is unreachable.
                if debugProEnabled { await updateProAccess(true) }
                return hasProAccess
            }
        }
        entitlementRefreshTask = task
        let result = await task.value
        entitlementRefreshTask = nil
        return result
    }

    private var debugProEnabled: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-PagePilotDebugPro")
            || defaults.bool(forKey: "PagePilotDebugPro")
        #else
        return false
        #endif
    }

    @MainActor
    private func updateProAccess(_ hasAccess: Bool) async {
        let previous = hasProAccess
        let actualAccess = hasAccess || debugProEnabled
        defaults.set(actualAccess, forKey: proKey)
        let current = hasProAccess
        objectWillChange.send()
        if previous != current {
            NotificationCenter.default.post(name: .proAccessDidChange, object: current)
            if current { Analytics.shared.log(.proAccessGranted) }
        }

        // Re-assert relay readiness when RevenueCat confirms Pro.
        accessDidChange(current)
    }
}

extension ProPurchaseManager {
    static let freeBookLimit = 5
    /// Free tier may keep this many highlights globally; Pro is unlimited.
    static let freeHighlightLimit = 10

    static let proProductIDPrefix = "com.panyang.PagePilot.pro."

    static var proProductIDs: Set<String> {
        [monthlyProductID, yearlyProductID, lifetimeProductID]
    }

    /// Full approved App Store Connect Pro product catalog (base + pricing tiers) queried by
    /// rescue and cancel-retention flows to locate strictly lower-priced real plans.
    static let allKnownProProductIDs: [String] = [
        monthlyProductID,
        "com.panyang.PagePilot.pro.monthly.tier2",
        "com.panyang.PagePilot.pro.monthly.tier3",
        yearlyProductID,
        "com.panyang.PagePilot.pro.yearly.tier2",
        "com.panyang.PagePilot.pro.yearly.tier3",
        lifetimeProductID,
        "com.panyang.PagePilot.pro.lifetime.tier2",
        "com.panyang.PagePilot.pro.lifetime.tier3",
    ]

    /// Matches canonical Pro products as well as RevenueCat A/B experiment tier IDs
    /// (e.g. `com.panyang.PagePilot.pro.yearly.tier2`, `.lifetime.tier2`).
    static func isProProductID(_ productID: String) -> Bool {
        proProductIDs.contains(productID) || productID.hasPrefix(proProductIDPrefix)
    }
}
