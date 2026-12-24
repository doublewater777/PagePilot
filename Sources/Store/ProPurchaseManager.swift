//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import UIKit

enum ProPurchaseError: Error, LocalizedError {
    case productNotFound, purchaseFailed, verificationFailed, userCancelled, pending, restoreFailed, noPurchasesToRestore

    var errorDescription: String? {
        let key: String
        switch self {
        case .productNotFound: key = "purchase_error_product_not_found"
        case .purchaseFailed: key = "purchase_error_failed"
        case .verificationFailed: key = "purchase_error_verification"
        case .userCancelled: key = "purchase_error_cancelled"
        case .pending: key = "purchase_error_pending"
        case .restoreFailed: key = "purchase_error_restore_failed"
        case .noPurchasesToRestore: key = "purchase_error_no_purchases_to_restore"
        }
        return NSLocalizedString(key, comment: "")
    }
}

enum ProAccessOverride: String, CaseIterable, Identifiable {
    case automatic = "auto"
    case forcedPro = "forced_pro"
    case forcedFree = "forced_free"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .automatic: return NSLocalizedString("pro_override_auto", comment: "")
        case .forcedPro: return NSLocalizedString("pro_override_forced_pro", comment: "")
        case .forcedFree: return NSLocalizedString("pro_override_forced_free", comment: "")
        }
    }
}

final class ProPurchaseManager: ObservableObject {
    static let shared = ProPurchaseManager(source: RevenueCatEntitlementSource())

    static let monthlyProductID = "com.panyang.PagePilot.pro.monthly"
    static let yearlyProductID = "com.panyang.PagePilot.pro.yearly"
    static let yearlyNoTrialProductID = "com.panyang.PagePilot.pro.yearly.notrial"
    static let yearlyTier2NoTrialProductID = "com.panyang.PagePilot.pro.yearly.tier2.notrial"
    static let yearlyTier3NoTrialProductID = "com.panyang.PagePilot.pro.yearly.tier3.notrial"
    static let lifetimeProductID = "com.panyang.PagePilot.pro.lifetime"
    static let migrationKey = "revenuecat_synced_v1"

    private let defaults: UserDefaults
    private let source: ProEntitlementSource
    private let accessDidChange: @MainActor (Bool) -> Void
    private let nowProvider: () -> Date
    let experimentStore: PaywallExperimentStore
    private let proKey = "entitlements_isPro"
    private let overrideKey = "pagepilot_pro_access_override"
    private let developerModeKey = "pagepilot_developer_mode_enabled"

    private var foregroundObserver: NSObjectProtocol?
    private(set) var products: [ProStoreProduct] = []
    private(set) var loadedProductsVariant: PaywallExperimentVariant?
    private(set) var offerProducts: [ProPurchasableProduct] = []
    @Published private(set) var subscriptionStatus: ProSubscriptionStatus = .empty
    @MainActor private var entitlementRefreshTask: Task<Bool, Never>?
    @MainActor private var welcomeOfferExpiryTask: Task<Void, Never>?
    @MainActor private var hasCompletedEntitlementSync = false
    @MainActor private var isProcessingPurchase = false

    // MARK: - Access & Developer Override

    var overrideMode: ProAccessOverride {
        get { defaults.string(forKey: overrideKey).flatMap(ProAccessOverride.init(rawValue:)) ?? .automatic }
        set {
            defaults.set(newValue.rawValue, forKey: overrideKey)
            if Thread.isMainThread {
                MainActor.assumeIsolated { notifyAccessChange() }
            } else {
                Task { @MainActor [weak self] in self?.notifyAccessChange() }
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

    func toggleDeveloperMode() { isDeveloperModeEnabled.toggle() }

    @MainActor
    func setOverrideMode(_ mode: ProAccessOverride) { overrideMode = mode }

    @MainActor
    func resetLocalPurchaseState() {
        [proKey, Self.migrationKey, overrideKey].forEach(defaults.removeObject(forKey:))
        cancelWelcomeOfferExpiryTask()
        hasCompletedEntitlementSync = false
        products = []
        loadedProductsVariant = nil
        offerProducts = []
        subscriptionStatus = .empty
        experimentStore.resetAllLocalState()
        notifyAccessChange()
    }

    @MainActor
    private func notifyAccessChange() {
        let currentAccess = hasProAccess
        objectWillChange.send()
        NotificationCenter.default.post(name: .proAccessDidChange, object: currentAccess)
        accessDidChange(currentAccess)
    }

    /// Paid or debug-forced Pro access.
    var hasPaidProAccess: Bool {
        switch overrideMode {
        case .forcedPro: return true
        case .forcedFree: return false
        case .automatic: return defaults.bool(forKey: proKey)
        }
    }

    var paywallExperimentVariant: PaywallExperimentVariant { experimentStore.currentVariant }
    var paywallExperimentOverride: PaywallExperimentOverride { experimentStore.overrideMode }
    var isWelcomeOfferActive: Bool { welcomeOfferState.isActive }

    var welcomeOfferState: WelcomeSpecialOfferState {
        guard overrideMode != .forcedPro else { return .notApplicable }
        return experimentStore.offerState(
            hasPaidPro: hasPaidProAccess,
            hasPriorSubscription: subscriptionStatus.hasPriorSubscription,
            now: nowProvider()
        )
    }

    var shouldShowWelcomeOfferDeskBar: Bool {
        PaywallExperimentPolicy.shouldShowActiveDeskBar(
            state: welcomeOfferState, dismissedAt: experimentStore.deskBarDismissedAt, now: nowProvider()
        )
    }

    var hasProAccess: Bool { hasPaidProAccess }

    // MARK: - Paywall A/B & 24h Welcome Special Offer Controls

    @MainActor
    func dismissWelcomeOfferDeskBar() {
        experimentStore.markDeskBarDismissed(now: nowProvider())
        objectWillChange.send()
    }

    @MainActor
    func setPaywallExperimentOverride(_ mode: PaywallExperimentOverride) {
        experimentStore.overrideMode = mode
        products = []
        loadedProductsVariant = nil
        scheduleWelcomeOfferExpiration(for: welcomeOfferState)
        syncExperimentAttributes()
        objectWillChange.send()
        Task { @MainActor [weak self] in await self?.loadProducts() }
    }

    @MainActor
    func expireWelcomeOfferNowForTesting() {
        cancelWelcomeOfferExpiryTask()
        experimentStore.expireOfferImmediatelyForTesting(now: nowProvider())
        if experimentStore.consumeExpiredAnalyticsEventIfNeeded(state: welcomeOfferState) {
            Analytics.shared.log(.welcomeSpecialOfferExpired)
        }
        syncExperimentAttributes()
        objectWillChange.send()
    }

    @MainActor
    func resetWelcomeOfferForTesting() {
        cancelWelcomeOfferExpiryTask()
        experimentStore.resetOfferForTesting()
        syncExperimentAttributes()
        objectWillChange.send()
    }

    @MainActor
    func checkWelcomeOfferExpiration() {
        let state = welcomeOfferState
        if !handleExpiredOfferIfNeeded(state: state) {
            scheduleWelcomeOfferExpiration(for: state)
        }
    }

    @MainActor
    private func handleExpiredOfferIfNeeded(state: WelcomeSpecialOfferState) -> Bool {
        guard experimentStore.consumeExpiredAnalyticsEventIfNeeded(state: state) else { return false }
        cancelWelcomeOfferExpiryTask()
        Analytics.shared.log(.welcomeSpecialOfferExpired)
        syncExperimentAttributes(state: state)
        objectWillChange.send()
        return true
    }

    @MainActor
    private func reconcilePaywallExperiment(hadPriorPaidPro: Bool) {
        if defaults.bool(forKey: proKey) || hadPriorPaidPro || subscriptionStatus.hasPriorSubscription {
            experimentStore.markIneligibleForWelcomeOffer()
            cancelWelcomeOfferExpiryTask()
            syncExperimentAttributes()
            return
        }
        let assignment = experimentStore.ensureAssignmentPersisted()
        if assignment.shouldLogAssignment {
            Analytics.shared.log(.paywallExperimentAssigned(variant: assignment.variant.rawValue))
        }
        let state = welcomeOfferState
        if handleExpiredOfferIfNeeded(state: state) { return }
        scheduleWelcomeOfferExpiration(for: state)
        syncExperimentAttributes(state: state)
    }

    /// Starts the real, Keychain-persisted 24-hour Welcome Special Offer countdown when Group B first exits/cancels checkout.
    @MainActor
    @discardableResult
    func activateWelcomeSpecialOfferIfEligible() -> WelcomeSpecialOfferState? {
        guard !hasPaidProAccess, !subscriptionStatus.hasPriorSubscription,
              let newlyActive = experimentStore.activateOfferIfEligible(
                  hasPaidPro: false, hasPriorSubscription: false, now: nowProvider()
              ) else { return nil }
        scheduleWelcomeOfferExpiration(for: newlyActive)
        Analytics.shared.log(.welcomeSpecialOfferStarted(
            durationHours: max(1, Int(round(experimentStore.effectiveOfferDuration / 3600)))
        ))
        syncExperimentAttributes(state: newlyActive)
        objectWillChange.send()
        return newlyActive
    }

    @MainActor
    private func syncExperimentAttributes(variant: PaywallExperimentVariant? = nil, state: WelcomeSpecialOfferState? = nil) {
        source.syncExperimentAttributes(variant: variant ?? paywallExperimentVariant, offerState: state ?? welcomeOfferState)
    }

    @MainActor
    private func cancelWelcomeOfferExpiryTask() {
        welcomeOfferExpiryTask?.cancel()
        welcomeOfferExpiryTask = nil
    }

    @MainActor
    private func scheduleWelcomeOfferExpiration(for state: WelcomeSpecialOfferState) {
        cancelWelcomeOfferExpiryTask()
        guard case .active(_, let expiresAt) = state else { return }
        let remaining = expiresAt.timeIntervalSince(nowProvider())
        guard remaining > 0 else { checkWelcomeOfferExpiration(); return }
        let delaySeconds = min(remaining + 0.5, 24 * 60 * 60 + 60)
        welcomeOfferExpiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            self?.checkWelcomeOfferExpiration()
        }
    }

    // MARK: - Init

    init(
        source: ProEntitlementSource,
        defaults: UserDefaults = .standard,
        automaticallyStart: Bool = true,
        experimentStore: PaywallExperimentStore? = nil,
        nowProvider: @escaping () -> Date = Date.init,
        accessDidChange: @escaping @MainActor (Bool) -> Void = { _ in
            WatchPageTurnService.shared.enableIPadRelay()
            WatchPageTurnService.shared.prepareIPadRelay()
        }
    ) {
        self.source = source
        self.defaults = defaults
        self.nowProvider = nowProvider
        self.experimentStore = experimentStore ?? PaywallExperimentStore(
            defaults: defaults, keychainEnabled: automaticallyStart, nowProvider: nowProvider
        )
        self.accessDidChange = accessDidChange

        if defaults.bool(forKey: proKey) {
            self.experimentStore.markIneligibleForWelcomeOffer()
        }

        guard automaticallyStart else { return }
        source.startObserving { [weak self] hasPro in
            guard let self, self.defaults.bool(forKey: Self.migrationKey) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if hasPro { await self.updateProAccess(true) } else { await self.verifyCurrentEntitlements() }
            }
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkWelcomeOfferExpiration()
                await self?.verifyCurrentEntitlements()
            }
        }

        if hasProAccess {
            Task { @MainActor in accessDidChange(true) }
        }
        Task { @MainActor in
            self.scheduleWelcomeOfferExpiration(for: self.welcomeOfferState)
            await self.loadProducts()
        }
    }

    deinit {
        if let observer = foregroundObserver { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: - Products & Purchase

    @discardableResult
    @MainActor
    func loadProducts() async -> [ProStoreProduct] {
        do {
            let previousVariant = paywallExperimentVariant
            let previousDuration = experimentStore.effectiveOfferDuration
            var resolvedVariant = previousVariant
            let fetchedProducts = try await source.loadProducts { [weak self] metadata in
                guard let self else { return .traditional }
                self.experimentStore.applyRemoteOfferingMetadata(metadata)
                let assignment = self.experimentStore.ensureAssignmentPersisted()
                if assignment.shouldLogAssignment {
                    Analytics.shared.log(.paywallExperimentAssigned(variant: assignment.variant.rawValue))
                }
                resolvedVariant = assignment.variant
                return resolvedVariant
            }
            products = fetchedProducts.sorted {
                $0.planKind.displayOrder != $1.planKind.displayOrder
                    ? $0.planKind.displayOrder < $1.planKind.displayOrder
                    : $0.id < $1.id
            }
            loadedProductsVariant = resolvedVariant
            if hasCompletedEntitlementSync,
               resolvedVariant != previousVariant || experimentStore.effectiveOfferDuration != previousDuration {
                reconcilePaywallExperiment(hadPriorPaidPro: false)
            } else {
                syncExperimentAttributes(variant: resolvedVariant)
            }
            print("ProPurchaseManager: loaded \(products.count) product(s) [variant=\(resolvedVariant.rawValue)]: \(products.map(\.id))")
        } catch {
            print("ProPurchaseManager: Failed to load products: \(error)")
        }
        return products
    }

    @MainActor
    func pricePhrase(of productID: String?) -> String? {
        guard let product = products.first(where: { $0.id == productID }), let period = product.billingPeriod else { return nil }
        return PaywallSubscriptionCopy.subscriptionPricePhrase(displayPrice: product.displayPrice, billingPeriod: period)
    }

    func trialEligibility(for products: [ProStoreProduct]) async -> [String: Bool] {
        await source.trialEligibility(for: products)
    }

    @MainActor
    func purchase(_ product: ProStoreProduct, source analyticsSource: String = "paywall_sheet", isTrialEligible: Bool = false) async throws {
        try await executePurchase(
            productID: product.id, offeringID: product.offeringIdentifier,
            analyticsSource: analyticsSource, isTrial: isTrialEligible,
            perform: { try await self.source.purchase(product) }
        )
    }

    // MARK: - Rescue & Cancel Retention Offers

    @discardableResult
    @MainActor
    func refreshSubscriptionStatus(forceRefresh: Bool = false) async -> ProSubscriptionStatus {
        let fetched = await source.fetchSubscriptionStatus(forceRefresh: forceRefresh)
        if fetched != subscriptionStatus { subscriptionStatus = fetched }
        return fetched
    }

    @discardableResult
    @MainActor
    func loadOfferProducts(forceReload: Bool = false) async -> [ProPurchasableProduct] {
        if !forceReload, !offerProducts.isEmpty { return offerProducts }
        let fetched = await source.loadOfferProducts()
        offerProducts = fetched
        return fetched
    }

    @MainActor
    func resolveAbandonedCheckoutRescue(for abandonedProduct: ProStoreProduct) async -> ProResolvedOffer? {
        let available = await loadOfferProducts()
        guard !available.isEmpty else { return nil }
        let abandonedCandidate = ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: abandonedProduct))
        let excludeTrials = paywallExperimentVariant.prefersNoTrialPaywall || abandonedProduct.trialPeriod == nil
        guard let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandonedCandidate, candidates: available.map(ProOfferBuilder.candidate(from:)), excludeTrialProducts: excludeTrials
        ) else { return nil }
        let isTrialEligible = excludeTrials ? false : (await trialEligibility(for: [abandonedProduct])[abandonedProduct.id] ?? false)
        return ProOfferBuilder.materialize(decision: decision, kind: .abandonedCheckoutRescue, products: available, isTrialEligible: isTrialEligible)
    }

    /// Resolves Group B's 24-hour limited-time Welcome Special Offer against the standard anchor product.
    /// Starts the real 24h Keychain-persisted clock on first eligible presentation (never burns eligibility if no offer exists).
    @MainActor
    func resolveWelcomeSpecialOffer(
        for referenceProduct: ProStoreProduct? = nil,
        activateIfEligible: Bool = true
    ) async -> ProResolvedOffer? {
        let currentState = welcomeOfferState
        guard currentState.isEligible || currentState.isActive else { return nil }
        if currentState.isEligible && !activateIfEligible { return nil }

        let standard = products.isEmpty ? await loadProducts() : products
        let anchor: ProStoreProduct? = {
            if let referenceProduct {
                if referenceProduct.planKind == .monthly {
                    return standard.first { $0.planKind == .yearly } ?? referenceProduct
                }
                return referenceProduct
            }
            return standard.first { $0.planKind == .yearly } ?? standard.first
        }()
        let available = await loadOfferProducts()
        guard let anchor, !available.isEmpty else {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-ForceShowWelcomeOffer") {
                let effectiveState = currentState.isEligible ? (activateWelcomeSpecialOfferIfEligible() ?? welcomeOfferState) : currentState
                guard case .active(_, let expiresAt) = effectiveState else { return nil }
                return ProOfferBuilder.debugPreviewOffer(kind: .welcomeSpecialOffer, expiresAt: expiresAt)
            }
            #endif
            return nil
        }

        let anchorCandidate = ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: anchor))
        guard let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: anchorCandidate,
            candidates: available.map(ProOfferBuilder.candidate(from:)),
            excludeTrialProducts: true
        ) else {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-ForceShowWelcomeOffer") {
                let effectiveState = currentState.isEligible ? (activateWelcomeSpecialOfferIfEligible() ?? welcomeOfferState) : currentState
                guard case .active(_, let expiresAt) = effectiveState else { return nil }
                return ProOfferBuilder.debugPreviewOffer(kind: .welcomeSpecialOffer, expiresAt: expiresAt)
            }
            #endif
            return nil
        }

        let effectiveState = currentState.isEligible ? (activateWelcomeSpecialOfferIfEligible() ?? welcomeOfferState) : currentState
        guard case .active(_, let expiresAt) = effectiveState else { return nil }
        return ProOfferBuilder.materialize(
            decision: decision,
            kind: .welcomeSpecialOffer,
            products: available,
            isTrialEligible: false,
            expiresAt: expiresAt
        )
    }

    @MainActor
    func resolveCancelRetentionOffer(forceRefresh: Bool = false) async -> ProResolvedOffer? {
        let status = await refreshSubscriptionStatus(forceRefresh: forceRefresh)
        let isCancelledTrial = status.isInTrial && !status.willRenew
        let offerKind: ProOfferKind = isCancelledTrial ? .trialCancelSpecialOffer : .cancelRetention
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ForceShowTrialCancelOffer") {
            return ProOfferBuilder.debugPreviewOffer(kind: .trialCancelSpecialOffer)
        }
        #endif
        guard status.isAutoRenewingSubscription else { return nil }
        let standard = products.isEmpty ? await loadProducts() : products
        let available = await loadOfferProducts(forceReload: forceRefresh)
        let mergedProducts = Self.mergePurchasableProducts(
            primary: available,
            fallback: standard.map(ProPurchasableProduct.init(proStoreProduct:))
        )
        guard !mergedProducts.isEmpty,
              let decision = ProOfferSelectionPolicy.selectCancelRetention(
                  status: status, candidates: mergedProducts.map(ProOfferBuilder.candidate(from:))
              ) else { return nil }
        return ProOfferBuilder.materialize(
            decision: decision,
            kind: offerKind,
            products: mergedProducts,
            isTrialEligible: false
        )
    }

    @MainActor
    func resolveComebackSpecialOffer() async -> ProResolvedOffer? {
        guard !hasProAccess else { return nil }
        if paywallExperimentVariant.supportsWelcomeSpecialOffer,
           let welcome = await resolveWelcomeSpecialOffer(activateIfEligible: true) {
            return welcome
        }
        let standard = products.isEmpty ? await loadProducts() : products
        let available = await loadOfferProducts()
        let mergedProducts = Self.mergePurchasableProducts(
            primary: available,
            fallback: standard.map(ProPurchasableProduct.init(proStoreProduct:))
        )
        guard !standard.isEmpty, !mergedProducts.isEmpty,
              let decision = ProOfferSelectionPolicy.selectComebackSpecialOffer(
                  standardProducts: standard.map { ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: $0)) },
                  allCandidates: mergedProducts.map(ProOfferBuilder.candidate(from:)),
                  excludeTrialProducts: paywallExperimentVariant.prefersNoTrialPaywall || subscriptionStatus.hasPriorSubscription
              ) else {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-ForceShowComebackOffer") {
                return ProOfferBuilder.debugPreviewOffer(kind: .comebackSpecialOffer)
            }
            #endif
            return nil
        }
        let isTrialEligible: Bool = {
            guard !paywallExperimentVariant.prefersNoTrialPaywall, !subscriptionStatus.hasPriorSubscription else { return false }
            return false
        }()
        return ProOfferBuilder.materialize(
            decision: decision,
            kind: .comebackSpecialOffer,
            products: mergedProducts,
            isTrialEligible: isTrialEligible
        )
    }

    private static func mergePurchasableProducts(
        primary: [ProPurchasableProduct],
        fallback: [ProPurchasableProduct]
    ) -> [ProPurchasableProduct] {
        var result = primary
        var seen = Set(primary.map { "\($0.id)|\($0.offeringIdentifier)" })
        for item in fallback {
            let key = "\(item.id)|\(item.offeringIdentifier)"
            if seen.insert(key).inserted {
                result.append(item)
            }
        }
        return result
    }

    @MainActor
    func resolveWinBackOffer() async -> ProResolvedOffer? {
        let status = await refreshSubscriptionStatus(forceRefresh: false)
        guard status.isLapsedSubscriber else { return nil }
        let standard = products.isEmpty ? await loadProducts() : products
        let available = await loadOfferProducts()
        guard !standard.isEmpty, !available.isEmpty,
              let decision = ProOfferSelectionPolicy.selectWinBack(
                  status: status,
                  standardProducts: standard.map { ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: $0)) },
                  allCandidates: available.map(ProOfferBuilder.candidate(from:))
              ) else { return nil }
        return ProOfferBuilder.materialize(decision: decision, kind: .winBack, products: available)
    }

    @MainActor
    func purchaseOffer(_ offer: ProResolvedOffer, source analyticsSource: String) async throws {
        try await executePurchase(
            productID: offer.targetProductID, offeringID: offer.offeringIdentifier,
            analyticsSource: analyticsSource, isTrial: offer.isTrial,
            perform: { try await self.source.purchaseOffer(offer) },
            afterUnlock: { _ = await self.refreshSubscriptionStatus(forceRefresh: true) }
        )
        switch offer.kind {
        case .abandonedCheckoutRescue:
            Analytics.shared.log(.rescueOfferAccepted(productID: offer.targetProductID, savingsPercent: offer.savingsPercent, source: analyticsSource))
        case .welcomeSpecialOffer:
            Analytics.shared.log(.welcomeSpecialOfferAccepted(productID: offer.targetProductID, savingsPercent: offer.savingsPercent, source: analyticsSource))
        case .cancelRetention, .trialCancelSpecialOffer, .comebackSpecialOffer, .winBack:
            Analytics.shared.log(.retentionOfferAccepted(productID: offer.targetProductID, kind: offer.kind.rawValue, savingsPercent: offer.savingsPercent))
        }
    }

    // MARK: - Restore & Verification

    @discardableResult
    @MainActor
    func restorePurchases() async throws -> Bool {
        try await withPurchaseLock {
            do {
                let hasPro = try await source.restorePurchases()
                defaults.set(true, forKey: Self.migrationKey)
                if hasPro && overrideMode == .forcedFree { defaults.removeObject(forKey: overrideKey) }
                await updateProAccess(hasPro)
                if hasPro { Analytics.shared.log(.purchaseRestored) }
                return hasPro
            } catch {
                print("Restore failed: \(error)")
                throw ProPurchaseError.restoreFailed
            }
        }
    }

    @MainActor
    func verifyCurrentEntitlements() async {
        await syncCurrentEntitlements()
    }

    // MARK: - Private Helpers

    @MainActor
    private func withPurchaseLock<T>(_ body: () async throws -> T) async throws -> T {
        guard !isProcessingPurchase else { throw ProPurchaseError.pending }
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }
        return try await body()
    }

    @MainActor
    private func executePurchase(
        productID: String,
        offeringID: String,
        analyticsSource: String,
        isTrial: Bool,
        perform: () async throws -> Bool,
        afterUnlock: () async -> Void = {}
    ) async throws {
        try await withPurchaseLock {
            Analytics.shared.log(.purchaseStarted(productID: productID, source: analyticsSource, isTrial: isTrial, offeringID: offeringID))
            do {
                let hasPro = try await perform()
                guard hasPro else { throw ProPurchaseError.verificationFailed }
                defaults.set(true, forKey: Self.migrationKey)
                if overrideMode == .forcedFree { defaults.removeObject(forKey: overrideKey) }
                await updateProAccess(hasPro)
                await afterUnlock()
                Analytics.shared.log(.purchaseSucceeded(productID: productID, source: analyticsSource, isTrial: isTrial, offeringID: offeringID))
            } catch ProPurchaseError.userCancelled {
                Analytics.shared.log(.purchaseCancelled(productID: productID, source: analyticsSource, offeringID: offeringID))
                throw ProPurchaseError.userCancelled
            } catch ProPurchaseError.pending {
                Analytics.shared.log(.purchasePending)
                throw ProPurchaseError.pending
            }
        }
    }

    @discardableResult
    @MainActor
    private func syncCurrentEntitlements() async -> Bool {
        if let entitlementRefreshTask { return await entitlementRefreshTask.value }
        let task = Task { @MainActor in
            let hadCachedPaidPro = defaults.bool(forKey: proKey)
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
                hasCompletedEntitlementSync = true
                reconcilePaywallExperiment(hadPriorPaidPro: hadCachedPaidPro)
                return hasProAccess
            } catch {
                print("Entitlement sync failed (keeping current Pro state \(hasProAccess)): \(error)")
                if debugProEnabled { await updateProAccess(true) }
                checkWelcomeOfferExpiration()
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
        let previousPaid = hasPaidProAccess
        let previous = hasProAccess
        let actualAccess = hasAccess || debugProEnabled
        if actualAccess {
            experimentStore.markIneligibleForWelcomeOffer()
            cancelWelcomeOfferExpiryTask()
        }
        defaults.set(actualAccess, forKey: proKey)
        let currentPaid = hasPaidProAccess
        let current = hasProAccess
        objectWillChange.send()
        if previous != current { NotificationCenter.default.post(name: .proAccessDidChange, object: current) }
        if !previousPaid && currentPaid { Analytics.shared.log(.proAccessGranted) }
        syncExperimentAttributes()
        accessDidChange(current)
    }
}

extension ProPurchaseManager {
    static let freeBookLimit = 5
    static let freeHighlightLimit = 10
    static let proProductIDPrefix = "com.panyang.PagePilot.pro."

    static var proProductIDs: Set<String> { [monthlyProductID, yearlyProductID, lifetimeProductID] }

    static let allKnownProProductIDs: [String] = [
        monthlyProductID,
        "\(proProductIDPrefix)monthly.tier2",
        "\(proProductIDPrefix)monthly.tier3",
        yearlyProductID,
        yearlyNoTrialProductID,
        "\(proProductIDPrefix)yearly.tier2",
        yearlyTier2NoTrialProductID,
        "\(proProductIDPrefix)yearly.tier3",
        yearlyTier3NoTrialProductID,
        lifetimeProductID,
        "\(proProductIDPrefix)lifetime.tier2",
        "\(proProductIDPrefix)lifetime.tier3",
    ]

    static func isProProductID(_ productID: String) -> Bool {
        proProductIDs.contains(productID) || productID.hasPrefix(proProductIDPrefix)
    }
}
