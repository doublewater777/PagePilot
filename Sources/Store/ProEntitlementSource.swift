import Foundation
import RevenueCat
import StoreKit

protocol ProEntitlementSource: AnyObject {
    func startObserving(_ onChange: @escaping (Bool) -> Void)
    func loadProducts() async throws -> [ProStoreProduct]
    func loadProducts(resolveVariant: @MainActor ([String: Any]) -> PaywallExperimentVariant) async throws -> [ProStoreProduct]
    func trialEligibility(for products: [ProStoreProduct]) async -> [String: Bool]
    func purchase(_ product: ProStoreProduct) async throws -> Bool
    func restorePurchases() async throws -> Bool
    func currentEntitlement() async throws -> Bool
    func syncPurchases() async throws -> Bool
    func loadOfferProducts() async -> [ProPurchasableProduct]
    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus
    func purchaseOffer(_ offer: ProResolvedOffer) async throws -> Bool
    func syncExperimentAttributes(variant: PaywallExperimentVariant, offerState: WelcomeSpecialOfferState)
}

extension ProEntitlementSource {
    func loadProducts(resolveVariant: @MainActor ([String: Any]) -> PaywallExperimentVariant) async throws -> [ProStoreProduct] {
        _ = await resolveVariant([:])
        return try await loadProducts()
    }
    func loadOfferProducts() async -> [ProPurchasableProduct] { [] }
    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus { .empty }
    func purchaseOffer(_ offer: ProResolvedOffer) async throws -> Bool { throw ProPurchaseError.productNotFound }
    func syncExperimentAttributes(variant: PaywallExperimentVariant, offerState: WelcomeSpecialOfferState) {}
}

enum RevenueCatConfiguration {
    static func publicSDKKey(_ value: String?) -> String? {
        guard let key = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              key.hasPrefix("appl_"), key.count > 5 else { return nil }
        return key
    }

    static func configure() {
        guard !Purchases.isConfigured else { return }
        guard let key = publicSDKKey(Bundle.main.object(forInfoDictionaryKey: "RevenueCatAPIKey") as? String) else {
            print("RevenueCat: missing iOS public SDK key; purchases are unavailable.")
            return
        }
        #if DEBUG
        Purchases.logLevel = .debug
        #else
        Purchases.logLevel = .warn
        #endif
        Purchases.configure(withAPIKey: key)
    }
}

final class RevenueCatEntitlementSource: NSObject, ProEntitlementSource, PurchasesDelegate {
    static let entitlementID = "pro"
    private var onChange: ((Bool) -> Void)?

    static func hasPro(in info: CustomerInfo) -> Bool {
        info.entitlements.active[entitlementID] != nil
    }

    func startObserving(_ onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        RevenueCatConfiguration.configure()
        if Purchases.isConfigured { Purchases.shared.delegate = self }
    }

    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        onChange?(Self.hasPro(in: customerInfo))
    }

    private func proProducts(from offering: Offering?) -> [ProStoreProduct] {
        (offering?.availablePackages ?? [])
            .filter { ProPurchaseManager.isProProductID($0.storeProduct.productIdentifier) }
            .map(ProStoreProduct.init)
    }

    func loadProducts() async throws -> [ProStoreProduct] {
        try requireConfiguration()
        return proProducts(from: try await Purchases.shared.offerings().current)
    }

    func loadProducts(resolveVariant: @MainActor ([String: Any]) -> PaywallExperimentVariant) async throws -> [ProStoreProduct] {
        try requireConfiguration()
        let offerings = try await Purchases.shared.offerings()
        let variant = await resolveVariant(offerings.current?.metadata ?? [:])
        let baseProducts = proProducts(from: offerings.current)
        let targetID = PaywallExperimentPolicy.resolvedOfferingIdentifier(
            baseOfferingID: offerings.current?.identifier, variant: variant, availableOfferingIDs: Set(offerings.all.keys)
        )
        let targetProducts = proProducts(from: targetID.flatMap { offerings.offering(identifier: $0) } ?? offerings.current)
        guard !targetProducts.isEmpty else { return baseProducts }
        if variant.prefersNoTrialPaywall, targetID != offerings.current?.identifier, !baseProducts.isEmpty {
            let standardCandidates = targetProducts.map { ProOfferBuilder.candidate(from: ProPurchasableProduct(proStoreProduct: $0)) }
            let offeringCandidates = Self.offerCandidates(from: offerings)
            if !PaywallExperimentPolicy.hasViableWelcomeSpecialOffer(for: standardCandidates, among: offeringCandidates) {
                let allCandidates = await loadOfferProducts().map(ProOfferBuilder.candidate(from:))
                if !PaywallExperimentPolicy.hasViableWelcomeSpecialOffer(for: standardCandidates, among: allCandidates) {
                    return baseProducts
                }
            }
        }
        return targetProducts
    }

    private static func offerCandidates(from offerings: Offerings) -> [ProOfferCandidate] {
        offerings.all.values.flatMap { offering in
            offering.availablePackages
                .filter { ProPurchaseManager.isProProductID($0.storeProduct.productIdentifier) }
                .map { ProOfferBuilder.candidate(from: ProPurchasableProduct(package: $0)) }
        }
    }

    func syncExperimentAttributes(variant: PaywallExperimentVariant, offerState: WelcomeSpecialOfferState) {
        guard Purchases.isConfigured else { return }
        Purchases.shared.attribution.setAttributes([
            "paywall_experiment_id": PaywallExperimentPolicy.experimentID,
            "paywall_ab_variant": variant.rawValue,
            "welcome_offer_state": offerState.analyticsValue,
        ])
    }

    func trialEligibility(for products: [ProStoreProduct]) async -> [String: Bool] {
        guard Purchases.isConfigured else { return [:] }
        let eligibility = await Purchases.shared.checkTrialOrIntroDiscountEligibility(productIdentifiers: products.map(\.id))
        var resolved: [String: Bool] = [:]
        for product in products {
            guard product.trialPeriod != nil else {
                resolved[product.id] = false
                continue
            }
            switch eligibility[product.id]?.status {
            case .eligible:
                resolved[product.id] = true
            case .ineligible, .noIntroOfferExists:
                resolved[product.id] = false
            case .unknown, .none:
                // Fall back to StoreKit 2 when a fresh install lacks a local StoreKit 1 receipt.
                if let sub = product.package.storeProduct.sk2Product?.subscription {
                    resolved[product.id] = await sub.isEligibleForIntroOffer
                } else {
                    resolved[product.id] = false
                }
            }
        }
        return resolved
    }

    func purchase(_ product: ProStoreProduct) async throws -> Bool {
        try await runPurchase { try await Purchases.shared.purchase(package: product.package) }
    }

    func restorePurchases() async throws -> Bool {
        try requireConfiguration()
        return try await Self.validateEntitlement(Self.hasPro(in: try await Purchases.shared.restorePurchases()))
    }

    func currentEntitlement() async throws -> Bool {
        try requireConfiguration()
        let hasPro = Self.hasPro(in: try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent))
        if !hasPro, try await Self.hasVerifiedLegacyPurchase() { return try await syncPurchases() }
        return hasPro
    }

    func syncPurchases() async throws -> Bool {
        try requireConfiguration()
        return try await Self.validateEntitlement(Self.hasPro(in: try await Purchases.shared.syncPurchases()))
    }

    func loadOfferProducts() async -> [ProPurchasableProduct] {
        RevenueCatConfiguration.configure()
        guard Purchases.isConfigured else { return [] }

        var collected: [ProPurchasableProduct] = []
        var seenKeys: Set<String> = []

        if let offerings = try? await Purchases.shared.offerings() {
            let sorted = offerings.all.values.sorted { lhs, rhs in
                let lhsDedicated = Self.isDedicatedOffer(lhs.identifier)
                let rhsDedicated = Self.isDedicatedOffer(rhs.identifier)
                return lhsDedicated != rhsDedicated ? lhsDedicated : lhs.identifier < rhs.identifier
            }
            for offering in sorted {
                for package in offering.availablePackages
                where ProPurchaseManager.isProProductID(package.storeProduct.productIdentifier) {
                    if seenKeys.insert("\(offering.identifier)|\(package.storeProduct.productIdentifier)").inserted {
                        collected.append(ProPurchasableProduct(package: package))
                    }
                }
            }
        }

        for product in await Purchases.shared.products(ProPurchaseManager.allKnownProProductIDs)
        where ProPurchaseManager.isProProductID(product.productIdentifier) {
            if seenKeys.insert("storekit_direct|\(product.productIdentifier)").inserted {
                collected.append(ProPurchasableProduct(storeProduct: product))
            }
        }
        return collected
    }

    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus {
        RevenueCatConfiguration.configure()
        guard Purchases.isConfigured else { return await Self.legacyStoreKitSubscriptionStatus() ?? .empty }
        var status: ProSubscriptionStatus
        do {
            let info = try await Purchases.shared.customerInfo(fetchPolicy: forceRefresh ? .fetchCurrent : .cachedOrFetched)
            status = ProSubscriptionStatus.from(customerInfo: info)
        } catch {
            let info = try? await Purchases.shared.customerInfo(fetchPolicy: .fromCacheOnly)
            status = info.map(ProSubscriptionStatus.from) ?? .empty
        }

        if !status.isActive, let fallback = await Self.legacyStoreKitSubscriptionStatus() { return fallback }
        if status.isActive, status.startDate == nil, let fallbackStart = await Self.legacyStoreKitSubscriptionStatus()?.startDate {
            status.startDate = fallbackStart
        }
        return status
    }

    func purchaseOffer(_ offer: ProResolvedOffer) async throws -> Bool {
        guard let target = offer.targetProduct else { throw ProPurchaseError.productNotFound }
        return try await runPurchase {
            if let discount = offer.promotionalDiscount {
                let signed = try await Purchases.shared.promotionalOffer(forProductDiscount: discount, product: target.storeProduct)
                if let pkg = target.package {
                    return try await Purchases.shared.purchase(package: pkg, promotionalOffer: signed)
                }
                return try await Purchases.shared.purchase(product: target.storeProduct, promotionalOffer: signed)
            }
            if let pkg = target.package {
                return try await Purchases.shared.purchase(package: pkg)
            }
            return try await Purchases.shared.purchase(product: target.storeProduct)
        }
    }

    static func validateEntitlement(_ hasPro: Bool) async throws -> Bool {
        if !hasPro, try await Self.hasVerifiedLegacyPurchase() { throw ProPurchaseError.verificationFailed }
        return hasPro
    }

    static func hasVerifiedLegacyPurchase() async throws -> Bool {
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let tx):
                if tx.revocationDate == nil, ProPurchaseManager.isProProductID(tx.productID) { return true }
            case .unverified(_, let error):
                throw error
            }
        }
        return false
    }

    static func legacyStoreKitSubscriptionStatus() async -> ProSubscriptionStatus? {
        var activeTransactions: [StoreKit.Transaction] = []
        for await result in StoreKit.Transaction.currentEntitlements {
            if case let .verified(tx) = result, tx.revocationDate == nil,
               ProPurchaseManager.isProProductID(tx.productID),
               tx.expirationDate.map({ $0 > Date() }) ?? true {
                activeTransactions.append(tx)
            }
        }
        guard !activeTransactions.isEmpty else { return nil }

        let chosen = activeTransactions.first { PaywallPlanKind(productID: $0.productID) == .lifetime || $0.expirationDate == nil }
            ?? activeTransactions.max { ($0.expirationDate ?? $0.purchaseDate) < ($1.expirationDate ?? $1.purchaseDate) }!
        let earliestStart = activeTransactions.map(\.originalPurchaseDate).min() ?? chosen.originalPurchaseDate
        let isIntroTrial: Bool
        if #available(iOS 17.2, *) {
            isIntroTrial = chosen.offer?.type == .introductory
        } else {
            isIntroTrial = chosen.offerType == .introductory
        }

        return ProSubscriptionStatus(
            isActive: true, productID: chosen.productID, planKind: PaywallPlanKind(productID: chosen.productID),
            willRenew: chosen.expirationDate != nil, expirationDate: chosen.expirationDate,
            isInTrial: isIntroTrial, hasPriorSubscription: true, startDate: earliestStart
        )
    }

    private func runPurchase(_ execute: () async throws -> PurchaseResultData) async throws -> Bool {
        try requireConfiguration()
        do {
            let result = try await execute()
            guard !result.userCancelled else { throw ProPurchaseError.userCancelled }
            return Self.hasPro(in: result.customerInfo)
        } catch let error as ProPurchaseError {
            throw error
        } catch {
            guard (error as NSError).domain == ErrorCode.errorDomain else { throw error }
            switch (error as NSError).code {
            case ErrorCode.purchaseCancelledError.rawValue: throw ProPurchaseError.userCancelled
            case ErrorCode.paymentPendingError.rawValue: throw ProPurchaseError.pending
            default: throw error
            }
        }
    }

    private static func isDedicatedOffer(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        return ProOfferSelectionPolicy.rescueOfferingIDs.contains(lower)
            || ProOfferSelectionPolicy.retentionOfferingIDs.contains(lower)
    }

    private func requireConfiguration() throws {
        RevenueCatConfiguration.configure()
        guard Purchases.isConfigured else { throw ProPurchaseError.productNotFound }
    }
}
