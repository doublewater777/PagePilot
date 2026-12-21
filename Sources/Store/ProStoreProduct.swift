import Foundation
import RevenueCat

struct ProStoreProduct: Identifiable {
    let package: Package

    var id: String { package.storeProduct.productIdentifier }
    var offeringIdentifier: String { package.offeringIdentifier }
    var displayPrice: String { package.storeProduct.localizedPriceString }
    var price: Decimal { package.storeProduct.price }
    var planKind: PaywallPlanKind { package.paywallPlanKind }
    var trialPeriod: PaywallTrialPeriod? { package.storeProduct.paywallTrialPeriod }
    var billingPeriod: PaywallBillingPeriod? { package.storeProduct.paywallBillingPeriod }

    func formattedPrice(_ amount: Decimal) -> String {
        package.storeProduct.priceFormatter?.string(from: NSDecimalNumber(decimal: amount)) ?? displayPrice
    }
}

extension Package {
    var paywallPlanKind: PaywallPlanKind {
        switch packageType {
        case .annual: return .yearly
        case .monthly: return .monthly
        case .lifetime: return .lifetime
        default: return PaywallPlanKind(productID: storeProduct.productIdentifier)
        }
    }
}

extension StoreProduct {
    var paywallTrialPeriod: PaywallTrialPeriod? {
        guard let offer = introductoryDiscount, offer.paymentMode == .freeTrial else { return nil }
        return PaywallTrialPeriod(
            value: offer.subscriptionPeriod.value,
            unit: .init(revenueCatUnit: offer.subscriptionPeriod.unit),
            periodCount: offer.numberOfPeriods
        )
    }

    var paywallBillingPeriod: PaywallBillingPeriod? {
        subscriptionPeriod.map { PaywallBillingPeriod(value: $0.value, unit: .init(revenueCatUnit: $0.unit)) }
    }
}

extension PaywallTrialPeriod.Unit {
    init(revenueCatUnit: RevenueCat.SubscriptionPeriod.Unit) {
        switch revenueCatUnit {
        case .day: self = .day
        case .week: self = .week
        case .month: self = .month
        case .year: self = .year
        }
    }
}
