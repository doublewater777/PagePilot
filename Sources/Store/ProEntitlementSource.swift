import Foundation
import RevenueCat
import StoreKit

protocol ProEntitlementSource: AnyObject {
    func startObserving(_ onChange: @escaping (Bool) -> Void)
    func loadProducts() async throws -> [ProStoreProduct]
    func trialEligibility(for products: [ProStoreProduct]) async -> [String: Bool]
    func purchase(_ product: ProStoreProduct) async throws -> Bool
    func restorePurchases() async throws -> Bool
    func currentEntitlement() async throws -> Bool
    func syncPurchases() async throws -> Bool
    func loadOfferProducts() async -> [ProPurchasableProduct]
    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus
    func purchaseOffer(_ offer: ProResolvedOffer) async throws -> Bool
}

extension ProEntitlementSource {
    func loadOfferProducts() async -> [ProPurchasableProduct] { [] }
    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus { .empty }
    func purchaseOffer(_ offer: ProResolvedOffer) async throws -> Bool { throw ProPurchaseError.productNotFound }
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
        guard Purchases.isConfigured else { return }
        Purchases.shared.delegate = self
    }

    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        onChange?(Self.hasPro(in: customerInfo))
    }

    func loadProducts() async throws -> [ProStoreProduct] {
        try requireConfiguration()
        let offerings = try await Purchases.shared.offerings()
        return (offerings.current?.availablePackages ?? [])
            .filter { ProPurchaseManager.isProProductID($0.storeProduct.productIdentifier) }
            .map(ProStoreProduct.init)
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
                // Fresh installs without a local StoreKit 1 receipt can report `.unknown`
                // from RevenueCat. Fall back to StoreKit 2's direct eligibility check so
                // eligible new users are never hidden from their free trial.
                if let sk2Subscription = product.package.storeProduct.sk2Product?.subscription {
                    resolved[product.id] = await sk2Subscription.isEligibleForIntroOffer
                } else {
                    resolved[product.id] = false
                }
            }
        }
        return resolved
    }

    func purchase(_ product: ProStoreProduct) async throws -> Bool {
        try requireConfiguration()
        do {
            let result = try await Purchases.shared.purchase(package: product.package)
            guard !result.userCancelled else { throw ProPurchaseError.userCancelled }
            return Self.hasPro(in: result.customerInfo)
        } catch {
            guard (error as NSError).domain == ErrorCode.errorDomain else { throw error }
            switch (error as NSError).code {
            case ErrorCode.purchaseCancelledError.rawValue: throw ProPurchaseError.userCancelled
            case ErrorCode.paymentPendingError.rawValue: throw ProPurchaseError.pending
            default: throw error
            }
        }
    }

    func restorePurchases() async throws -> Bool {
        try requireConfiguration()
        return try await Self.validateEntitlement(Self.hasPro(in: try await Purchases.shared.restorePurchases()))
    }

    func currentEntitlement() async throws -> Bool {
        try requireConfiguration()
        let hasPro = Self.hasPro(in: try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent))
        // Bought on another device after the first launch here. Apple knows it already, RevenueCat learns it now.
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
        var seenKey: Set<String> = []

        if let offerings = try? await Purchases.shared.offerings() {
            // Dedicated rescue/retention offerings take top priority, followed by all other offerings.
            let sortedOfferings = offerings.all.values.sorted { lhs, rhs in
                let lhsDedicated = ProOfferSelectionPolicy.rescueOfferingIDs.contains(lhs.identifier.lowercased())
                    || ProOfferSelectionPolicy.retentionOfferingIDs.contains(lhs.identifier.lowercased())
                let rhsDedicated = ProOfferSelectionPolicy.rescueOfferingIDs.contains(rhs.identifier.lowercased())
                    || ProOfferSelectionPolicy.retentionOfferingIDs.contains(rhs.identifier.lowercased())
                if lhsDedicated != rhsDedicated { return lhsDedicated }
                return lhs.identifier < rhs.identifier
            }
            for offering in sortedOfferings {
                for package in offering.availablePackages
                where ProPurchaseManager.isProProductID(package.storeProduct.productIdentifier) {
                    let key = "\(offering.identifier)|\(package.storeProduct.productIdentifier)"
                    if seenKey.insert(key).inserted {
                        collected.append(ProPurchasableProduct(package: package))
                    }
                }
            }
        }

        // Also query StoreKit directly via RevenueCat for all approved Pro tier SKUs so lower-price
        // approved plans (e.g. base yearly/monthly) are immediately available even before dedicated
        // RevenueCat rescue/retention offerings are configured.
        let directProducts = await Purchases.shared.products(ProPurchaseManager.allKnownProProductIDs)
        for storeProduct in directProducts
        where ProPurchaseManager.isProProductID(storeProduct.productIdentifier) {
            let key = "storekit_direct|\(storeProduct.productIdentifier)"
            if seenKey.insert(key).inserted {
                collected.append(ProPurchasableProduct(storeProduct: storeProduct))
            }
        }

        return collected
    }

    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus {
        RevenueCatConfiguration.configure()
        guard Purchases.isConfigured else {
            return await Self.legacyStoreKitSubscriptionStatus() ?? .empty
        }
        var status: ProSubscriptionStatus
        do {
            let policy: CacheFetchPolicy = forceRefresh ? .fetchCurrent : .cachedOrFetched
            let info = try await Purchases.shared.customerInfo(fetchPolicy: policy)
            status = ProSubscriptionStatus.from(customerInfo: info)
        } catch {
            // Offline the last known state still counts.
            let info = try? await Purchases.shared.customerInfo(fetchPolicy: .fromCacheOnly)
            status = info.map(ProSubscriptionStatus.from) ?? .empty
        }

        if !status.isActive, let fallback = await Self.legacyStoreKitSubscriptionStatus() {
            return fallback
        }
        if status.isActive, status.startDate == nil, let fallbackStart = await Self.legacyStoreKitSubscriptionStatus()?.startDate {
            status.startDate = fallbackStart
        }
        return status
    }

    func purchaseOffer(_ offer: ProResolvedOffer) async throws -> Bool {
        try requireConfiguration()
        guard let target = offer.targetProduct else {
            throw ProPurchaseError.productNotFound
        }
        do {
            let result: PurchaseResultData
            if let discount = offer.promotionalDiscount {
                let signedOffer = try await Purchases.shared.promotionalOffer(
                    forProductDiscount: discount,
                    product: target.storeProduct
                )
                if let pkg = target.package {
                    result = try await Purchases.shared.purchase(package: pkg, promotionalOffer: signedOffer)
                } else {
                    result = try await Purchases.shared.purchase(product: target.storeProduct, promotionalOffer: signedOffer)
                }
            } else if let pkg = target.package {
                result = try await Purchases.shared.purchase(package: pkg)
            } else {
                result = try await Purchases.shared.purchase(product: target.storeProduct)
            }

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

    static func validateEntitlement(_ hasPro: Bool) async throws -> Bool {
        // RevenueCat owns purchasing and finishing. This read-only check protects
        // existing subscribers if RC has not yet recognized a valid Apple purchase.
        if !hasPro, try await Self.hasVerifiedLegacyPurchase() {
            throw ProPurchaseError.verificationFailed
        }
        return hasPro
    }

    static func hasVerifiedLegacyPurchase() async throws -> Bool {
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction):
                if transaction.revocationDate == nil,
                   ProPurchaseManager.isProProductID(transaction.productID) {
                    return true
                }
            case .unverified(_, let error): throw error
            }
        }
        return false
    }

    static func legacyStoreKitSubscriptionStatus() async -> ProSubscriptionStatus? {
        var activeTransactions: [StoreKit.Transaction] = []
        for await result in StoreKit.Transaction.currentEntitlements {
            if case let .verified(transaction) = result,
               transaction.revocationDate == nil,
               ProPurchaseManager.isProProductID(transaction.productID),
               transaction.expirationDate.map({ $0 > Date() }) ?? true {
                activeTransactions.append(transaction)
            }
        }
        guard !activeTransactions.isEmpty else { return nil }

        // Prefer Lifetime if owned; otherwise pick the active transaction with the latest expiry/purchase date.
        let chosen = activeTransactions.first(where: {
            PaywallPlanKind(productID: $0.productID) == .lifetime || $0.expirationDate == nil
        }) ?? activeTransactions.max(by: {
            ($0.expirationDate ?? $0.purchaseDate) < ($1.expirationDate ?? $1.purchaseDate)
        })!

        let earliestStart = activeTransactions.map(\.originalPurchaseDate).min() ?? chosen.originalPurchaseDate
        let planKind = PaywallPlanKind(productID: chosen.productID)
        let isIntroTrial: Bool
        if #available(iOS 17.2, *) {
            isIntroTrial = chosen.offer?.type == .introductory
        } else {
            isIntroTrial = chosen.offerType == .introductory
        }

        return ProSubscriptionStatus(
            isActive: true,
            productID: chosen.productID,
            planKind: planKind,
            willRenew: chosen.expirationDate != nil,
            expirationDate: chosen.expirationDate,
            isInTrial: isIntroTrial,
            hasPriorSubscription: true,
            startDate: earliestStart
        )
    }

    private func requireConfiguration() throws {
        RevenueCatConfiguration.configure()
        guard Purchases.isConfigured else { throw ProPurchaseError.productNotFound }
    }
}
