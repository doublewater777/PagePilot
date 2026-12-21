//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import RevenueCat
import StoreKit
import XCTest
@testable import PagePilot

@MainActor
final class PaywallExperimentTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var currentNow: Date!

    override func setUp() {
        super.setUp()
        suiteName = "PaywallExperimentTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        currentNow = Date(timeIntervalSince1970: 1_800_000_000)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Bucketing & Precedence

    func testStableBucketingIsDeterministicAndBalanced() {
        var traditionalCount = 0
        var halfDayCount = 0
        for index in 0..<400 {
            let seed = "reader-\(index)"
            let first = PaywallExperimentPolicy.stableBucketVariant(seed: seed)
            let second = PaywallExperimentPolicy.stableBucketVariant(seed: seed)
            XCTAssertEqual(first, second)
            if first == .traditional {
                traditionalCount += 1
            } else {
                halfDayCount += 1
            }
        }
        // Expect near 50/50 split across 400 independent seeds.
        XCTAssertGreaterThan(traditionalCount, 150)
        XCTAssertGreaterThan(halfDayCount, 150)
    }

    func testVariantResolutionPrecedence() {
        // Override beats remote and persisted.
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .halfDayNoTrial,
                remoteVariant: .traditional,
                persistedVariant: .traditional,
                seed: "any"
            ),
            .halfDayNoTrial
        )
        // Remote beats persisted when override is automatic.
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .automatic,
                remoteVariant: .halfDayNoTrial,
                persistedVariant: .traditional,
                seed: "any"
            ),
            .halfDayNoTrial
        )
        // Persisted stays sticky when remote is nil.
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .automatic,
                remoteVariant: nil,
                persistedVariant: .traditional,
                seed: "any"
            ),
            .traditional
        )
    }

    // MARK: - Orthogonal Offering Mapping

    func testOfferingMappingPreservesRegionalPriceTiers() {
        let allOfferings: Set<String> = [
            "default", "default_notrial",
            "west_tier2", "west_tier2_notrial",
            "west_tier3", "west_tier3_notrial",
        ]

        // Variant A uses base offerings with 7-day trial.
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "default",
                variant: .traditional,
                availableOfferingIDs: allOfferings
            ),
            "default"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier2",
                variant: .traditional,
                availableOfferingIDs: allOfferings
            ),
            "west_tier2"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier3_notrial",
                variant: .traditional,
                availableOfferingIDs: allOfferings
            ),
            "west_tier3"
        )

        // Variant B pairs each regional tier with its no-trial counterpart.
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "default",
                variant: .halfDayNoTrial,
                availableOfferingIDs: allOfferings
            ),
            "default_notrial"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier2",
                variant: .halfDayNoTrial,
                availableOfferingIDs: allOfferings
            ),
            "west_tier2_notrial"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier3",
                variant: .halfDayNoTrial,
                availableOfferingIDs: allOfferings
            ),
            "west_tier3_notrial"
        )

        // Graceful fallback when no-trial offering does not exist yet.
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier2",
                variant: .halfDayNoTrial,
                availableOfferingIDs: ["default", "west_tier2"]
            ),
            "west_tier2"
        )
    }

    // MARK: - Half-Day Pass State Machine & Desk Bar

    func testHalfDayPassLifecycleAndDeskBarReappearance() {
        let start = currentNow!
        let duration: TimeInterval = 12 * 3600

        // Variant A is never eligible.
        XCTAssertEqual(
            PaywallExperimentPolicy.evaluatePassState(
                variant: .traditional,
                hasPaidPro: false,
                hasPriorSubscription: false,
                isMarkedIneligible: false,
                startedAt: nil,
                duration: duration,
                now: start
            ),
            .notApplicable
        )

        // Paid or prior subscribers are never eligible.
        XCTAssertEqual(
            PaywallExperimentPolicy.evaluatePassState(
                variant: .halfDayNoTrial,
                hasPaidPro: true,
                hasPriorSubscription: false,
                isMarkedIneligible: false,
                startedAt: nil,
                duration: duration,
                now: start
            ),
            .notApplicable
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.evaluatePassState(
                variant: .halfDayNoTrial,
                hasPaidPro: false,
                hasPriorSubscription: true,
                isMarkedIneligible: false,
                startedAt: nil,
                duration: duration,
                now: start
            ),
            .notApplicable
        )

        // Active pass right after start shows desk bar.
        let activeEarly = PaywallExperimentPolicy.evaluatePassState(
            variant: .halfDayNoTrial,
            hasPaidPro: false,
            hasPriorSubscription: false,
            isMarkedIneligible: false,
            startedAt: start,
            duration: duration,
            now: start.addingTimeInterval(600)
        )
        XCTAssertTrue(activeEarly.isActive)
        XCTAssertTrue(PaywallExperimentPolicy.shouldShowActiveDeskBar(state: activeEarly, dismissedAt: nil, now: start.addingTimeInterval(600)))

        // Dismissed at +10m stays hidden at +5h, then reappears once when <= 2h left.
        let dismissedAt = start.addingTimeInterval(600)
        XCTAssertFalse(
            PaywallExperimentPolicy.shouldShowActiveDeskBar(
                state: activeEarly,
                dismissedAt: dismissedAt,
                now: start.addingTimeInterval(5 * 3600)
            )
        )
        let endingSoonNow = start.addingTimeInterval(10.5 * 3600)
        XCTAssertTrue(
            PaywallExperimentPolicy.shouldShowActiveDeskBar(
                state: activeEarly,
                dismissedAt: dismissedAt,
                now: endingSoonNow
            )
        )
        // Dismissed again during the final 2h stays hidden.
        XCTAssertFalse(
            PaywallExperimentPolicy.shouldShowActiveDeskBar(
                state: activeEarly,
                dismissedAt: endingSoonNow,
                now: start.addingTimeInterval(11 * 3600)
            )
        )

        // After 12 hours, state transitions to expired.
        let expired = PaywallExperimentPolicy.evaluatePassState(
            variant: .halfDayNoTrial,
            hasPaidPro: false,
            hasPriorSubscription: false,
            isMarkedIneligible: false,
            startedAt: start,
            duration: duration,
            now: start.addingTimeInterval(12 * 3600 + 1)
        )
        XCTAssertTrue(expired.isExpired)
        XCTAssertFalse(expired.isActive)
        XCTAssertTrue(
            PaywallExperimentPolicy.shouldPresentExpiredPaywall(
                state: expired,
                hasPaidPro: false,
                hasShownExpiredPaywall: false
            )
        )
        XCTAssertFalse(
            PaywallExperimentPolicy.shouldPresentExpiredPaywall(
                state: expired,
                hasPaidPro: false,
                hasShownExpiredPaywall: true
            )
        )
    }

    func testRemainingTimeTextFormatsHoursAndMinutesCleanly() throws {
        let start = currentNow!
        let active = HalfDayProPassState.active(startedAt: start, expiresAt: start.addingTimeInterval(12 * 3600))
        let enBundle = try localizedBundle("en")
        let zhBundle = try localizedBundle("zh-Hans")

        XCTAssertEqual(active.remainingTimeText(at: start, bundle: enBundle), "12 hrs")
        XCTAssertEqual(active.remainingTimeText(at: start, bundle: zhBundle), "12 小时")
        XCTAssertEqual(active.remainingTimeText(at: start.addingTimeInterval(11 * 3600), bundle: enBundle), "1 hr")
        XCTAssertEqual(active.remainingTimeText(at: start.addingTimeInterval(11 * 3600 + 15 * 60), bundle: enBundle), "45 min")
        XCTAssertEqual(active.remainingTimeText(at: start.addingTimeInterval(11 * 3600 + 15 * 60), bundle: zhBundle), "45 分钟")
    }

    // MARK: - ProPurchaseManager End-to-End Integration

    func testVariantBFreshUserGets12HourPassAndExpiresToNoTrialPaywall() async {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        store.overrideMode = .halfDayNoTrial

        var accessTransitions: [Bool] = []
        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { accessTransitions.append($0) }

        await manager.verifyCurrentEntitlements()

        XCTAssertTrue(manager.hasProAccess)
        XCTAssertFalse(manager.hasPaidProAccess)
        XCTAssertTrue(manager.isHalfDayPassActive)
        XCTAssertTrue(manager.shouldShowHalfDayDeskBar)
        XCTAssertFalse(manager.shouldPresentHalfDayExpiredPaywall)
        XCTAssertEqual(accessTransitions.last, true)
        XCTAssertEqual(source.lastSyncedVariant, .halfDayNoTrial)
        XCTAssertEqual(source.lastSyncedPassState?.analyticsValue, "active")

        // Advance clock past 12 hours -> pass expires and revokes Pro access.
        currentNow = currentNow.addingTimeInterval(12 * 3600 + 30)
        let expiryNotification = expectation(forNotification: .proAccessDidChange, object: nil) {
            ($0.object as? Bool) == false
        }
        manager.checkHalfDayPassExpiration()
        await fulfillment(of: [expiryNotification], timeout: 1)

        XCTAssertFalse(manager.hasProAccess)
        XCTAssertFalse(manager.isHalfDayPassActive)
        XCTAssertTrue(manager.halfDayPassState.isExpired)
        XCTAssertEqual(accessTransitions.last, false)
        XCTAssertTrue(manager.shouldPresentHalfDayExpiredPaywall)

        manager.markHalfDayExpiredPaywallShown()
        XCTAssertFalse(manager.shouldPresentHalfDayExpiredPaywall)
    }

    func testVariantAFreshUserDoesNotReceiveHalfDayPass() async {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        store.overrideMode = .traditional

        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        await manager.verifyCurrentEntitlements()

        XCTAssertFalse(manager.hasProAccess)
        XCTAssertFalse(manager.isHalfDayPassActive)
        XCTAssertEqual(manager.halfDayPassState, .notApplicable)
        XCTAssertFalse(manager.shouldShowHalfDayDeskBar)
        XCTAssertFalse(manager.shouldPresentHalfDayExpiredPaywall)
    }

    func testPurchasingProDuringHalfDayPassTransitionsCleanlyToPaidPro() async throws {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        store.overrideMode = .halfDayNoTrial

        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        await manager.verifyCurrentEntitlements()
        XCTAssertTrue(manager.isHalfDayPassActive)
        XCTAssertFalse(manager.hasPaidProAccess)

        source.hasPro = true
        try await manager.purchase(makeNoTrialYearlyProduct())

        XCTAssertTrue(manager.hasProAccess)
        XCTAssertTrue(manager.hasPaidProAccess)
        XCTAssertFalse(manager.isHalfDayPassActive)
        XCTAssertEqual(manager.halfDayPassState, .notApplicable)
        XCTAssertFalse(manager.shouldShowHalfDayDeskBar)
    }

    // MARK: - Rescue Offer Trial Exclusion in Variant B

    func testVariantBRescueOfferNeverPicksTrialBearingSKU() {
        let abandoned = ProOfferCandidate(
            productID: ProPurchaseManager.yearlyTier3NoTrialProductID,
            planKind: .yearly,
            price: Decimal(string: "12.99")!,
            displayPrice: "$12.99",
            offeringIdentifier: "west_tier3_notrial",
            hasFreeTrial: false
        )
        let trialTier2 = ProOfferCandidate(
            productID: "com.panyang.PagePilot.pro.yearly.tier2",
            planKind: .yearly,
            price: Decimal(string: "9.99")!,
            displayPrice: "$9.99",
            offeringIdentifier: "west_tier2",
            hasFreeTrial: true
        )
        let noTrialTier2 = ProOfferCandidate(
            productID: ProPurchaseManager.yearlyTier2NoTrialProductID,
            planKind: .yearly,
            price: Decimal(string: "9.99")!,
            displayPrice: "$9.99",
            offeringIdentifier: "west_tier2_notrial",
            hasFreeTrial: false
        )

        // When only trial SKU exists, Variant B returns nil instead of leaking a free trial.
        XCTAssertNil(
            ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
                abandoned: abandoned,
                candidates: [abandoned, trialTier2],
                excludeTrialProducts: true
            )
        )

        // When a no-trial cheaper SKU exists, Variant B picks the no-trial SKU cleanly.
        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: [abandoned, trialTier2, noTrialTier2],
            excludeTrialProducts: true
        )
        XCTAssertEqual(decision?.productID, ProPurchaseManager.yearlyTier2NoTrialProductID)
        XCTAssertEqual(decision?.offerDisplayPrice, "$9.99")
    }

    func testPostHogAttachesExperimentVariantAndPassStateProperties() {
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false)
        store.overrideMode = .halfDayNoTrial
        _ = store.activatePassIfEligible(hasPaidPro: false, hasPriorSubscription: false, now: Date())

        let exp = expectation(description: "PostHog payload includes Paywall A/B properties")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PaywallExperimentMockURLProtocol.self]
        let session = URLSession(configuration: config)

        PaywallExperimentMockURLProtocol.onBody = { body in
            let props = body["properties"] as? [String: Any]
            XCTAssertEqual(props?["paywall_experiment_id"] as? String, PaywallExperimentPolicy.experimentID)
            XCTAssertEqual(props?["paywall_ab_variant"] as? String, PaywallExperimentVariant.halfDayNoTrial.rawValue)
            XCTAssertEqual(props?["half_day_pass_state"] as? String, "active")
            exp.fulfill()
        }

        let client = PostHogAnalytics(
            configuration: PostHogConfiguration(
                apiKey: "phc_ab_test",
                host: URL(string: "https://us.i.posthog.com")!,
                isEnabled: true,
                debugLogging: false
            ),
            session: session,
            userDefaults: defaults
        )
        client.capture("paywall_viewed", properties: ["source": "unit_test"])

        wait(for: [exp], timeout: 5)
        PaywallExperimentMockURLProtocol.onBody = nil
    }

    func testRemoteMetadataFlipInLoadProductsReconcilesHalfDayPass() async {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        // Start in Variant A so verifyCurrentEntitlements does not activate the pass.
        store.persistedVariant = .traditional

        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        await manager.verifyCurrentEntitlements()
        XCTAssertFalse(manager.hasProAccess)
        XCTAssertFalse(manager.isHalfDayPassActive)

        // RevenueCat remote offering metadata later flips this user into Variant B with a 6-hour pass.
        source.remoteMetadata = [
            "paywall_ab_variant": "half_day_no_trial",
            "free_pass_hours": 6,
        ]
        _ = await manager.loadProducts()

        XCTAssertEqual(manager.paywallExperimentVariant, .halfDayNoTrial)
        XCTAssertTrue(manager.hasProAccess)
        XCTAssertTrue(manager.isHalfDayPassActive)
        XCTAssertEqual(manager.halfDayPassState.remainingSeconds(at: currentNow), 6 * 3600)
    }

    func testResetLocalPurchaseStateClearsCachedSubscriptionStatus() async {
        let source = FakeExperimentEntitlementSource()
        source.subscriptionStatus = ProSubscriptionStatus(
            isActive: false,
            productID: ProPurchaseManager.yearlyProductID,
            planKind: .yearly,
            willRenew: false,
            expirationDate: currentNow.addingTimeInterval(-3600),
            isInTrial: false,
            hasPriorSubscription: true
        )
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        _ = await manager.refreshSubscriptionStatus(forceRefresh: true)
        XCTAssertTrue(manager.subscriptionStatus.hasPriorSubscription)

        manager.resetLocalPurchaseState()
        XCTAssertEqual(manager.subscriptionStatus, .empty)
        XCTAssertFalse(manager.subscriptionStatus.hasPriorSubscription)
        XCTAssertTrue(manager.offerProducts.isEmpty)
    }

    // MARK: - Helpers

    private func localizedBundle(_ code: String) throws -> Bundle {
        let appBundle = Bundle(for: ProPurchaseManager.self)
        let path = try XCTUnwrap(appBundle.path(forResource: code, ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func makeNoTrialYearlyProduct() -> ProStoreProduct {
        ProStoreProduct(package: Package(
            identifier: "$rc_annual",
            packageType: .annual,
            storeProduct: StoreProduct(sk1Product: TestNoTrialYearlySKProduct()),
            offeringIdentifier: "default_notrial",
            webCheckoutUrl: nil
        ))
    }
}

private final class TestNoTrialYearlySKProduct: SKProduct, @unchecked Sendable {
    override var productIdentifier: String { ProPurchaseManager.yearlyNoTrialProductID }
    override var localizedTitle: String { "PagePilot Pro - Yearly" }
    override var localizedDescription: String { "Pro" }
    override var price: NSDecimalNumber { NSDecimalNumber(string: "4.99") }
    override var priceLocale: Locale { Locale(identifier: "en_US") }
}

private final class FakeExperimentEntitlementSource: ProEntitlementSource {
    var hasPro = false
    var remoteMetadata: [String: Any] = [:]
    var subscriptionStatus: ProSubscriptionStatus = .empty
    var lastSyncedVariant: PaywallExperimentVariant?
    var lastSyncedPassState: HalfDayProPassState?

    func startObserving(_ onChange: @escaping (Bool) -> Void) {}
    func loadProducts() async throws -> [ProStoreProduct] { [] }
    func loadProducts(
        resolveVariant: @MainActor ([String: Any]) -> PaywallExperimentVariant
    ) async throws -> [ProStoreProduct] {
        _ = await resolveVariant(remoteMetadata)
        return []
    }
    func fetchSubscriptionStatus(forceRefresh: Bool) async -> ProSubscriptionStatus { subscriptionStatus }
    func trialEligibility(for products: [ProStoreProduct]) async -> [String: Bool] { [:] }
    func purchase(_ product: ProStoreProduct) async throws -> Bool { hasPro }
    func restorePurchases() async throws -> Bool { hasPro }
    func currentEntitlement() async throws -> Bool { hasPro }
    func syncPurchases() async throws -> Bool { hasPro }
    func syncExperimentAttributes(variant: PaywallExperimentVariant, passState: HalfDayProPassState) {
        lastSyncedVariant = variant
        lastSyncedPassState = passState
    }
}

private final class PaywallExperimentMockURLProtocol: URLProtocol {
    static var onBody: (([String: Any]) -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            var collected = Data()
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count > 0 { collected.append(buffer, count: count) } else { break }
            }
            stream.close()
            data = collected
        }
        if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            Self.onBody?(json)
        }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://us.i.posthog.com")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"status\":\"ok\"}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
