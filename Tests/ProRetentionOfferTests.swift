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

    func testAbandonedTopYearlyResolvesTheNextPrice() {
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
                offeringIdentifier: "storekit_direct"
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.monthly.tier2",
                planKind: .monthly,
                price: Decimal(string: "1.99")!,
                displayPrice: "$1.99",
                offeringIdentifier: "storekit_direct"
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: candidates
        )

        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly.tier2")
        XCTAssertEqual(decision?.offerDisplayPrice, "$9.99")
        XCTAssertEqual(decision?.referenceDisplayPrice, "$12.99")
        XCTAssertEqual(decision?.savingsPercent, 23)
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

    func testNobodyIsLedDownToTheLowestPrices() {
        func plan(_ id: String, _ kind: PaywallPlanKind, _ price: String) -> ProOfferCandidate {
            ProOfferCandidate(productID: "com.panyang.PagePilot.pro." + id, planKind: kind, price: Decimal(string: price)!, displayPrice: "$" + price, offeringIdentifier: "storekit_direct")
        }
        let all = [plan("yearly", .yearly, "4.99"), plan("yearly.tier2", .yearly, "9.99"), plan("yearly.tier3", .yearly, "12.99"),
                   plan("lifetime", .lifetime, "9.99"), plan("lifetime.tier2", .lifetime, "29.99"), plan("lifetime.tier3", .lifetime, "39.99")]
        func offer(_ index: Int) -> String? {
            ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(abandoned: all[index], candidates: all)?.offerDisplayPrice
        }
        XCTAssertEqual((0..<6).map(offer), [nil, nil, "$9.99", nil, nil, "$29.99"])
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

    func testCancelRetentionMovesTheTopPlanToTheNextPrice() {
        let status = ProSubscriptionStatus(
            isActive: true,
            productID: "com.panyang.PagePilot.pro.yearly.tier3",
            planKind: .yearly,
            willRenew: true,
            expirationDate: Date().addingTimeInterval(86400 * 30),
            isInTrial: false,
            hasPriorSubscription: true
        )
        let candidates = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier3",
                planKind: .yearly,
                price: Decimal(string: "68")!,
                displayPrice: "¥68",
                offeringIdentifier: "default"
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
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

        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly.tier2")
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
            productID: "com.panyang.PagePilot.pro.yearly.tier3",
            planKind: .yearly,
            willRenew: false,
            expirationDate: Date().addingTimeInterval(-86400),
            isInTrial: false,
            hasPriorSubscription: true
        )
        let standard = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier3",
                planKind: .yearly,
                price: Decimal(string: "9.99")!,
                displayPrice: "$9.99",
                offeringIdentifier: "default"
            ),
        ]
        let all = standard + [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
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
        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly.tier2")
        XCTAssertEqual(decision?.savingsPercent, 70)

        let brandNew = ProSubscriptionStatus.empty
        XCTAssertNil(ProOfferSelectionPolicy.selectWinBack(status: brandNew, standardProducts: standard, allCandidates: all))
    }

    func testRescueCooldownEnforcesSessionAndWeeklyLimits() {
        let now = Date()
        XCTAssertTrue(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: false, lastShownDate: nil, now: now))
        XCTAssertFalse(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: true, lastShownDate: nil, now: now))
        XCTAssertFalse(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: false, lastShownDate: now.addingTimeInterval(-2 * 86_400), now: now))
        XCTAssertTrue(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: false, lastShownDate: now.addingTimeInterval(-8 * 86_400), now: now))
        XCTAssertTrue(ProRescueCooldownPolicy.canPresentRescueOffer(alreadyShownInSession: true, lastShownDate: now, now: now, forceShow: true))
    }

    func testPeopleWhoLeaveTheTopPlanKeepItForLessInTheFirstYear() throws {
        let first = TestStoreProductDiscount(identifier: "comeback", price: 9.99, localizedPriceString: "$9.99", paymentMode: .payUpFront,
                                             subscriptionPeriod: .init(value: 1, unit: .year), numberOfPeriods: 1, type: .promotional)
        let trial = TestStoreProductDiscount(identifier: "trial", price: 0, localizedPriceString: "$0", paymentMode: .freeTrial,
                                             subscriptionPeriod: .init(value: 1, unit: .week), numberOfPeriods: 1, type: .introductory)
        let product = ProPurchasableProduct(storeProduct: TestStoreProduct(
            localizedTitle: "Pro", price: 12.99, localizedPriceString: "$12.99", productIdentifier: "com.panyang.PagePilot.pro.yearly.tier3",
            productType: .autoRenewableSubscription, localizedDescription: "", subscriptionGroupIdentifier: "g",
            subscriptionPeriod: .init(value: 1, unit: .year), introductoryDiscount: trial, discounts: [first], locale: Locale(identifier: "en_US")
        ).toStoreProduct())
        let leaving = ProSubscriptionStatus(isActive: true, productID: product.id, planKind: .yearly, willRenew: false,
                                            expirationDate: Date().addingTimeInterval(86_400), isInTrial: true, hasPriorSubscription: true)
        let decision = try XCTUnwrap(ProOfferSelectionPolicy.selectCancelRetention(status: leaving, candidates: [ProOfferBuilder.candidate(from: product)]))
        let offer = try XCTUnwrap(ProOfferBuilder.materialize(decision: decision, kind: .cancelRetention, products: [product]))
        XCTAssertTrue(offer.isFirstYear)
        XCTAssertFalse(offer.isTrial)
        XCTAssertEqual(offer.targetProductID, product.id)
        XCTAssertEqual(offer.offerDisplayPrice, "$9.99")
        XCTAssertTrue(offer.renewalDisclosure.contains("$9.99") && offer.renewalDisclosure.contains("$12.99"), "Both prices are named")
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

    // MARK: - Inactivity Comeback & Cancelled Annual Trial Special Offers

    func testInactivitySpecialOfferTriggersAfterSevenDaysAndRespectsCooldown() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Inactive < 7 days -> do not trigger
        XCTAssertFalse(InactivitySpecialOfferPolicy.shouldPresentOffer(
            hasProAccess: false, hasSeenOnboarding: true,
            inactivityGap: 6 * 86_400, lastShownDate: nil, alreadyShownInSession: false, now: now
        ))

        // Inactive >= 7 days, free returning user -> trigger
        XCTAssertTrue(InactivitySpecialOfferPolicy.shouldPresentOffer(
            hasProAccess: false, hasSeenOnboarding: true,
            inactivityGap: 7 * 86_400, lastShownDate: nil, alreadyShownInSession: false, now: now
        ))

        // Active Pro user -> never trigger
        XCTAssertFalse(InactivitySpecialOfferPolicy.shouldPresentOffer(
            hasProAccess: true, hasSeenOnboarding: true,
            inactivityGap: 30 * 86_400, lastShownDate: nil, alreadyShownInSession: false, now: now
        ))

        // Within 14-day cooldown -> blocked
        XCTAssertFalse(InactivitySpecialOfferPolicy.shouldPresentOffer(
            hasProAccess: false, hasSeenOnboarding: true,
            inactivityGap: 10 * 86_400, lastShownDate: now.addingTimeInterval(-13 * 86_400),
            alreadyShownInSession: false, now: now
        ))

        // Past 14-day cooldown -> allowed
        XCTAssertTrue(InactivitySpecialOfferPolicy.shouldPresentOffer(
            hasProAccess: false, hasSeenOnboarding: true,
            inactivityGap: 15 * 86_400, lastShownDate: now.addingTimeInterval(-15 * 86_400),
            alreadyShownInSession: false, now: now
        ))
    }

    func testCancelledAnnualTrialSelectsLowPriceNonTrialSpecialOffer() {
        let status = ProSubscriptionStatus(
            isActive: true,
            productID: "com.panyang.PagePilot.pro.yearly.tier3",
            planKind: .yearly,
            willRenew: false,
            expirationDate: Date().addingTimeInterval(3 * 86_400),
            isInTrial: true,
            hasPriorSubscription: true
        )
        let candidates: [ProOfferCandidate] = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier3",
                planKind: .yearly, price: Decimal(string: "19.99")!, displayPrice: "$19.99",
                offeringIdentifier: "default_tier3", hasFreeTrial: true
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2",
                planKind: .yearly, price: Decimal(string: "12.99")!, displayPrice: "$12.99",
                offeringIdentifier: "special_offer", hasFreeTrial: true
            ),
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2.notrial",
                planKind: .yearly, price: Decimal(string: "12.99")!, displayPrice: "$12.99",
                offeringIdentifier: "special_offer", hasFreeTrial: false
            ),
        ]

        let decision = ProOfferSelectionPolicy.selectCancelRetention(status: status, candidates: candidates)
        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly.tier2.notrial")
        XCTAssertEqual(decision?.savingsPercent, 35)
    }

    func testComebackSpecialOfferSelectsDiscountedYearlyOffer() {
        let standard = [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier3.notrial",
                planKind: .yearly, price: Decimal(string: "19.99")!, displayPrice: "$19.99",
                offeringIdentifier: "tier3_notrial", hasFreeTrial: false
            )
        ]
        let all = standard + [
            ProOfferCandidate(
                productID: "com.panyang.PagePilot.pro.yearly.tier2.notrial",
                planKind: .yearly, price: Decimal(string: "12.99")!, displayPrice: "$12.99",
                offeringIdentifier: "special_offer", hasFreeTrial: false
            )
        ]
        let decision = ProOfferSelectionPolicy.selectComebackSpecialOffer(
            standardProducts: standard, allCandidates: all, excludeTrialProducts: true
        )
        XCTAssertEqual(decision?.productID, "com.panyang.PagePilot.pro.yearly.tier2.notrial")
        XCTAssertEqual(decision?.savingsPercent, 35)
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
