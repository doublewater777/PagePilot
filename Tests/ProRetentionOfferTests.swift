//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import RevenueCat
import XCTest
@testable import PagePilot

final class ProRetentionOfferTests: XCTestCase {

    // MARK: - Exact Decimal Savings Math

    func testDecimalSavingsCalculation() {
        XCTAssertEqual(ProOfferSelectionPolicy.savingsPercent(referencePrice: Decimal(string: "9.99")!, offerPrice: Decimal(string: "2.99")!), 70)
        XCTAssertEqual(ProOfferSelectionPolicy.savingsPercent(referencePrice: Decimal(string: "68")!, offerPrice: Decimal(string: "28")!), 59)
        XCTAssertEqual(ProOfferSelectionPolicy.savingsPercent(referencePrice: Decimal(string: "12.99")!, offerPrice: Decimal(string: "2.99")!), 77)
        XCTAssertEqual(ProOfferSelectionPolicy.savingsPercent(referencePrice: Decimal(string: "1.99")!, offerPrice: Decimal(string: "0.49")!), 75)
        XCTAssertEqual(ProOfferSelectionPolicy.savingsPercent(referencePrice: Decimal(string: "2.99")!, offerPrice: Decimal(string: "2.99")!), 0)
        XCTAssertEqual(ProOfferSelectionPolicy.savingsPercent(referencePrice: Decimal(string: "2.99")!, offerPrice: Decimal(string: "9.99")!), 0)
    }

    // MARK: - Abandoned Checkout Rescue

    func testAbandonedTier2YearlyResolvesCheaperBaseYearly() {
        let abandoned = ProOfferCandidate(
            productID: "com.panyang.PagePilot.pro.yearly.tier2",
            planKind: .yearly,
            price: Decimal(string: "9.99")!,
            displayPrice: "$9.99",
            offeringIdentifier: "default"
        )
        let candidates = [
            abandoned,
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly",
                planKind: .yearly,
                price: Decimal(string: "2.99")!,
                displayPrice: "$2.99",
                offeringIdentifier: "storekit_direct"
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.monthly",
                planKind: .monthly,
                price: Decimal(string: "0.49")!,
                displayPrice: "$0.49",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: candidates
        )

        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly")
        XCTAssertEqual(decision?.offerDisplayPrice, "$2.99")
        XCTAssertEqual(decision?.referenceDisplayPrice, "$9.99")
        XCTAssertEqual(decision?.savingsPercent, 70)
    }

    func testAbandonedDedicatedRescueOfferingTakesPriority() {
        let abandoned = ProOfferCandidate(
            productID: "com.panyang.PagePilot.pro.yearly.tier3",
            planKind: .yearly,
            price: Decimal(string: "12.99")!,
            displayPrice: "$12.99",
            offeringIdentifier: "default"
        )
        let candidates = [
            abandoned,
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
                planKind: .yearly,
                price: Decimal(string: "9.99")!,
                displayPrice: "$9.99",
                offeringIdentifier: "rescue_offer"
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly",
                planKind: .yearly,
                price: Decimal(string: "2.99")!,
                displayPrice: "$2.99",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: candidates
        )

        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly.tier2")
        XCTAssertEqual(decision?.offeringIdentifier, "rescue_offer")
    }

    func testAbandonedLowestTierDoesNotFabricateFakeDiscount() {
        let abandoned = ProOfferCandidate(
            productID: "com.panyang.PagePilot.pro.yearly",
            planKind: .yearly,
            price: Decimal(string: "2.99")!,
            displayPrice: "$2.99",
            offeringIdentifier: "default"
        )
        let candidates = [
            abandoned,
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
                planKind: .yearly,
                price: Decimal(string: "9.99")!,
                displayPrice: "$9.99",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: candidates
        )
        XCTAssertNil(decision)
    }

    func testAbandonedLifetimeFallsBackToCheaperYearlyWhenNoCheaperLifetimeExists() {
        let abandoned = ProOfferCandidate(
            productID: "com.panyang.PagePilot.pro.lifetime",
            planKind: .lifetime,
            price: Decimal(string: "19.99")!,
            displayPrice: "$19.99",
            offeringIdentifier: "default"
        )
        let candidates = [
            abandoned,
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly",
                planKind: .yearly,
                price: Decimal(string: "2.99")!,
                displayPrice: "$2.99",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: candidates
        )
        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly")
        XCTAssertEqual(decision?.savingsPercent, 85)
    }

    // MARK: - Cancel Retention

    func testCancelRetentionPrefersPromotionalOfferEvenOnBaseTier() {
        let status = ProSubscriptionStatus(
            isActive: true,
            productID: "com.panyang.PagePilot.pro.yearly",
            planKind: .yearly,
            willRenew: true,
            expirationDate: Date().addingTimeInterval(86400 * 60),
            isInTrial: false,
            hasPriorSubscription: true
        )
        let baseYearlyWithPromo = ProOfferCandidate(
            productID: "com.panyang.PagePilot.pro.yearly",
            planKind: .yearly,
            price: Decimal(string: "2.99")!,
            displayPrice: "$2.99",
            offeringIdentifier: "default",
            promotionalOffers: [
                .init(identifier: "retention_50_off", price: Decimal(string: "1.49")!, displayPrice: "$1.49", numberOfPeriods: 1)
            ]
        )

        let decision = ProOfferSelectionPolicy.selectCancelRetention(
            status: status,
            candidates: [baseYearlyWithPromo]
        )

        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly")
        XCTAssertEqual(decision?.promotionalOfferID, "retention_50_off")
        XCTAssertEqual(decision?.offerDisplayPrice, "$1.49")
        XCTAssertEqual(decision?.savingsPercent, 50)
    }

    func testCancelRetentionDowngradesHigherTierSubscriptionToBaseSubscription() {
        let status = ProSubscriptionStatus(
            isActive: true,
            productID: "com.panyang.PagePilot.pro.yearly.tier2",
            planKind: .yearly,
            willRenew: true,
            expirationDate: Date().addingTimeInterval(86400 * 30),
            isInTrial: false,
            hasPriorSubscription: true
        )
        let candidates = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
                planKind: .yearly,
                price: Decimal(string: "68")!,
                displayPrice: "¥68",
                offeringIdentifier: "default"
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly",
                planKind: .yearly,
                price: Decimal(string: "28")!,
                displayPrice: "¥28",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectCancelRetention(
            status: status,
            candidates: candidates
        )

        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly")
        XCTAssertNil(decision?.promotionalOfferID)
        XCTAssertEqual(decision?.offerDisplayPrice, "¥28")
        XCTAssertEqual(decision?.savingsPercent, 59)
    }

    func testCancelRetentionExcludedForLifetimeUsers() {
        let lifetimeStatus = ProSubscriptionStatus(
            isActive: true,
            productID: "com.panyang.PagePilot.pro.lifetime",
            planKind: .lifetime,
            willRenew: false,
            expirationDate: nil,
            isInTrial: false,
            hasPriorSubscription: true
        )
        let candidates = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly",
                planKind: .yearly,
                price: Decimal(string: "2.99")!,
                displayPrice: "$2.99",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        XCTAssertTrue(lifetimeStatus.isLifetime)
        XCTAssertNil(ProOfferSelectionPolicy.selectCancelRetention(status: lifetimeStatus, candidates: candidates))
    }

    // MARK: - Win-Back & Cooldown Policy

    func testWinBackAppliesOnlyToLapsedSubscribers() {
        let lapsed = ProSubscriptionStatus(
            isActive: false,
            productID: "com.panyang.PagePilot.pro.yearly.tier2",
            planKind: .yearly,
            willRenew: false,
            expirationDate: Date().addingTimeInterval(-86400),
            isInTrial: false,
            hasPriorSubscription: true
        )
        let standard = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
                planKind: .yearly,
                price: Decimal(string: "9.99")!,
                displayPrice: "$9.99",
                offeringIdentifier: "default"
            ),
        ]
        let all = standard + [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly",
                planKind: .yearly,
                price: Decimal(string: "2.99")!,
                displayPrice: "$2.99",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectWinBack(
            status: lapsed,
            standardProducts: standard,
            allCandidates: all
        )
        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly")
        XCTAssertEqual(decision?.savingsPercent, 70)

        let brandNew = ProSubscriptionStatus.empty
        XCTAssertNil(ProOfferSelectionPolicy.selectWinBack(status: brandNew, standardProducts: standard, allCandidates: all))
    }

    func testRescueCooldownEnforcesSessionAnd24HourLimits() {
        let now = Date()
        XCTAssertTrue(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: false, lastShownDate: nil, now: now))
        XCTAssertFalse(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: true, lastShownDate: nil, now: now))
        XCTAssertFalse(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: false, lastShownDate: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: false, lastShownDate: now.addingTimeInterval(-25 * 3600), now: now))
        XCTAssertTrue(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: true, lastShownDate: now, now: now, forceShow: true))
    }

    func testSubscriptionStatusDetectsCancelledPendingExpiryAndLapsedStates() throws {
        let pendingCancelInfo = try makeCustomerInfo(
            expires: "2099-06-01T00:00:00Z",
            unsubscribeDetectedAt: "2026-12-01T00:00:00Z"
        )
        let pendingStatus = ProSubscriptionStatus.from(customerInfo: pendingCancelInfo)
        XCTAssertTrue(pendingStatus.isActive)
        XCTAssertFalse(pendingStatus.willRenew)
        XCTAssertTrue(pendingStatus.isCancelledPendingExpiry)
        XCTAssertFalse(pendingStatus.isLifetime)

        let lapsedInfo = try makeCustomerInfo(expires: "2020-01-01T00:00:00Z", unsubscribeDetectedAt: nil)
        let lapsedStatus = ProSubscriptionStatus.from(customerInfo: lapsedInfo)
        XCTAssertFalse(lapsedStatus.isActive)
        XCTAssertTrue(lapsedStatus.isLapsedSubscriber)
        XCTAssertEqual(lapsedStatus.startDate, ISO8601DateFormatter().date(from: "2026-01-01T00:00:00Z"))
        XCTAssertFalse(lapsedStatus.hasBillingIssue)

        let unpaid = ProSubscriptionStatus.from(customerInfo: try makeCustomerInfo(
            expires: "2020-01-01T00:00:00Z", unsubscribeDetectedAt: nil, billingIssueDetectedAt: "2020-01-01T00:00:00Z"
        ))
        XCTAssertTrue(unpaid.hasBillingIssue)
    }

    // MARK: - What the desk says about Pro

    func testDeskSpeaksUpBeforeProEndsAndOnceAfterwards() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func status(endsIn days: Double, active: Bool = true, renews: Bool = true, trial: Bool = false) -> ProSubscriptionStatus {
            ProSubscriptionStatus(isActive: active, productID: ProPurchaseManager.yearlyProductID, planKind: .yearly, willRenew: renews,
                                  expirationDate: now.addingTimeInterval(days * 86_400), isInTrial: trial, hasPriorSubscription: true)
        }
        func notice(_ status: ProSubscriptionStatus, wantsReminder: Bool = true, noticed: [String: Date] = [:]) -> ProDeskNotice? {
            ProDeskNotice.notice(for: status, wantsTrialReminder: wantsReminder, lastNoticed: noticed, now: now)
        }
        let end = now.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(notice(status(endsIn: 2, trial: true)), .endsSoon(end))
        XCTAssertNil(notice(status(endsIn: 2, trial: true), wantsReminder: false), "Only who wants to hear it")
        XCTAssertNil(notice(status(endsIn: 4, trial: true)))
        XCTAssertNil(notice(status(endsIn: 2)), "A running subscription needs no words")
        XCTAssertEqual(notice(status(endsIn: 2, renews: false), wantsReminder: false), .endsSoon(end))
        XCTAssertNil(notice(status(endsIn: 2, renews: false), noticed: ["ends_soon": end]))

        let over = status(endsIn: -1, active: false, renews: false)
        XCTAssertEqual(notice(over), .ended)
        XCTAssertEqual(notice(over, noticed: ["ended": now.addingTimeInterval(-40 * 86_400)]), .ended, "Every end counts")
        XCTAssertNil(notice(over, noticed: ["ended": now.addingTimeInterval(-86_400)]))
        XCTAssertNil(notice(.empty))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defer { defaults.removePersistentDomain(forName: #function) }
        ProDeskNotice.markNoticed(.ended, end: end, defaults: defaults)
        ProDeskNotice.markNoticed(.endsSoon(end), end: end, defaults: defaults)
        XCTAssertEqual(ProDeskNotice.lastNoticed(defaults: defaults), ["ended": end, "ends_soon": end])
    }

    private func makeCustomerInfo(expires: String?, unsubscribeDetectedAt: String?, billingIssueDetectedAt: String? = nil) throws -> CustomerInfo {
        let expiration: Any = expires.map { $0 as Any } ?? NSNull()
        let unsub: Any = unsubscribeDetectedAt.map { $0 as Any } ?? NSNull()
        let productID = "com.panyang.PagePilot.pro.yearly.tier2"
        let purchaseDate = "2026-01-01T00:00:00Z"
        let json: [String: Any] = [
            "schema_version": "4",
            "request_date": "2026-12-13T00:00:00Z",
            "subscriber": [
                "first_seen": purchaseDate,
                "original_app_user_id": "$RCAnonymousID:test",
                "original_application_version": "1.0",
                "non_subscriptions": [:],
                "subscriptions": [productID: [
                    "purchase_date": purchaseDate,
                    "original_purchase_date": purchaseDate,
                    "expires_date": expiration,
                    "unsubscribe_detected_at": unsub,
                    "billing_issues_detected_at": billingIssueDetectedAt.map { $0 as Any } ?? NSNull(),
                    "store": "app_store",
                    "is_sandbox": true,
                    "period_type": "normal",
                    "ownership_type": "PURCHASED",
                ]],
                "entitlements": ["pro": [
                    "product_identifier": productID,
                    "purchase_date": purchaseDate,
                    "expires_date": expiration,
                ]],
            ],
        ]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CustomerInfo.self, from: JSONSerialization.data(withJSONObject: json))
    }
}
