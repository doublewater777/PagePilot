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
        var welcomeOfferCount = 0
        for index in 0..<400 {
            let seed = "reader-\(index)"
            let first = PaywallExperimentPolicy.stableBucketVariant(seed: seed)
            let second = PaywallExperimentPolicy.stableBucketVariant(seed: seed)
            XCTAssertEqual(first, second)
            if first == .traditional {
                traditionalCount += 1
            } else {
                welcomeOfferCount += 1
            }
        }
        XCTAssertGreaterThan(traditionalCount, 150)
        XCTAssertGreaterThan(welcomeOfferCount, 150)
    }

    func testVariantResolutionPrecedence() {
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .welcomeSpecialOffer,
                remoteVariant: .traditional,
                persistedVariant: .traditional,
                seed: "any"
            ),
            .welcomeSpecialOffer
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .automatic,
                remoteVariant: .welcomeSpecialOffer,
                persistedVariant: .traditional,
                seed: "any"
            ),
            .welcomeSpecialOffer
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .automatic,
                remoteVariant: nil,
                persistedVariant: .welcomeSpecialOffer,
                seed: "any"
            ),
            .traditional
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolveVariant(
                override: .automatic,
                remoteVariant: nil,
                persistedVariant: .welcomeSpecialOffer,
                seed: "any",
                localSplitEnabled: true
            ),
            .welcomeSpecialOffer
        )
    }

    // MARK: - Orthogonal Offering Mapping

    func testOfferingMappingPreservesRegionalPriceTiers() {
        let allOfferings: Set<String> = [
            "default", "default_notrial",
            "west_tier2", "west_tier2_notrial",
            "west_tier3", "west_tier3_notrial",
        ]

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
                baseOfferingID: "west_tier3_notrial",
                variant: .traditional,
                availableOfferingIDs: allOfferings
            ),
            "west_tier3"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "default",
                variant: .welcomeSpecialOffer,
                availableOfferingIDs: allOfferings
            ),
            "default_notrial"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier2",
                variant: .welcomeSpecialOffer,
                availableOfferingIDs: allOfferings
            ),
            "west_tier2_notrial"
        )
        XCTAssertEqual(
            PaywallExperimentPolicy.resolvedOfferingIdentifier(
                baseOfferingID: "west_tier2",
                variant: .welcomeSpecialOffer,
                availableOfferingIDs: ["default", "west_tier2"]
            ),
            "west_tier2"
        )
    }

    // MARK: - 24-Hour Welcome Special Offer State Machine & Desk Bar

    func testWelcomeOfferLifecycleAndDeskBarReappearance() {
        let start = currentNow!
        let duration: TimeInterval = 24 * 3600

        // Variant A is never eligible.
        XCTAssertEqual(
            PaywallExperimentPolicy.evaluateOfferState(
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
            PaywallExperimentPolicy.evaluateOfferState(
                variant: .welcomeSpecialOffer,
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
            PaywallExperimentPolicy.evaluateOfferState(
                variant: .welcomeSpecialOffer,
                hasPaidPro: false,
                hasPriorSubscription: true,
                isMarkedIneligible: false,
                startedAt: nil,
                duration: duration,
                now: start
            ),
            .notApplicable
        )

        // Before first paywall close, Variant B is eligible (not active yet, no desk bar).
        let eligible = PaywallExperimentPolicy.evaluateOfferState(
            variant: .welcomeSpecialOffer,
            hasPaidPro: false,
            hasPriorSubscription: false,
            isMarkedIneligible: false,
            startedAt: nil,
            duration: duration,
            now: start
        )
        XCTAssertEqual(eligible, .eligible)
        XCTAssertFalse(PaywallExperimentPolicy.shouldShowActiveDeskBar(state: eligible, dismissedAt: nil, now: start))

        // Active right after first close shows desk bar.
        let activeEarly = PaywallExperimentPolicy.evaluateOfferState(
            variant: .welcomeSpecialOffer,
            hasPaidPro: false,
            hasPriorSubscription: false,
            isMarkedIneligible: false,
            startedAt: start,
            duration: duration,
            now: start.addingTimeInterval(600)
        )
        XCTAssertTrue(activeEarly.isActive)
        XCTAssertTrue(PaywallExperimentPolicy.shouldShowActiveDeskBar(state: activeEarly, dismissedAt: nil, now: start.addingTimeInterval(600)))

        // Dismissed at +10m stays hidden at +10h, then reappears once when <= 2h left.
        let dismissedAt = start.addingTimeInterval(600)
        XCTAssertFalse(
            PaywallExperimentPolicy.shouldShowActiveDeskBar(
                state: activeEarly,
                dismissedAt: dismissedAt,
                now: start.addingTimeInterval(10 * 3600)
            )
        )
        let endingSoonNow = start.addingTimeInterval(22.5 * 3600)
        XCTAssertTrue(
            PaywallExperimentPolicy.shouldShowActiveDeskBar(
                state: activeEarly,
                dismissedAt: dismissedAt,
                now: endingSoonNow
            )
        )
        XCTAssertFalse(
            PaywallExperimentPolicy.shouldShowActiveDeskBar(
                state: activeEarly,
                dismissedAt: endingSoonNow,
                now: start.addingTimeInterval(23 * 3600)
            )
        )

        // After 24 hours, state genuinely expires and stays gone.
        let expired = PaywallExperimentPolicy.evaluateOfferState(
            variant: .welcomeSpecialOffer,
            hasPaidPro: false,
            hasPriorSubscription: false,
            isMarkedIneligible: false,
            startedAt: start,
            duration: duration,
            now: start.addingTimeInterval(24 * 3600 + 1)
        )
        XCTAssertTrue(expired.isExpired)
        XCTAssertFalse(expired.isActive)
        XCTAssertFalse(PaywallExperimentPolicy.shouldShowActiveDeskBar(state: expired, dismissedAt: nil, now: start.addingTimeInterval(24 * 3600 + 1)))
    }

    func testRemainingTimeTextAndClockFormatting() throws {
        let start = currentNow!
        let expiresAt = start.addingTimeInterval(24 * 3600)
        let active = WelcomeSpecialOfferState.active(startedAt: start, expiresAt: expiresAt)
        let enBundle = try localizedBundle("en")
        let zhBundle = try localizedBundle("zh-Hans")

        XCTAssertEqual(active.remainingTimeText(at: start, bundle: enBundle), "24 hrs")
        XCTAssertEqual(active.remainingTimeText(at: start, bundle: zhBundle), "24 小时")
        XCTAssertEqual(active.remainingTimeText(at: start.addingTimeInterval(23 * 3600), bundle: enBundle), "1 hr")
        XCTAssertEqual(active.remainingTimeText(at: start.addingTimeInterval(23 * 3600 + 15 * 60), bundle: enBundle), "45 min")
        XCTAssertEqual(active.remainingTimeText(at: start.addingTimeInterval(23 * 3600 + 15 * 60), bundle: zhBundle), "45 分钟")
        XCTAssertEqual(WelcomeSpecialOfferState.countdownClockText(until: expiresAt, now: start.addingTimeInterval(65)), "23:58:55")
        XCTAssertEqual(WelcomeSpecialOfferState.countdownClockText(until: expiresAt, now: expiresAt.addingTimeInterval(10)), "00:00:00")
    }

    // MARK: - ProPurchaseManager End-to-End Integration

    func testVariantBFreshUserDoesNotGetFreeProAndStarts24hClockOnlyWhenActivated() async {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        store.overrideMode = .welcomeSpecialOffer

        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        await manager.verifyCurrentEntitlements()

        // Group B no longer grants silent free Pro on cold launch; waits eligible for Step 2.
        XCTAssertFalse(manager.hasProAccess)
        XCTAssertFalse(manager.hasPaidProAccess)
        XCTAssertEqual(manager.welcomeOfferState, .eligible)
        XCTAssertFalse(manager.isWelcomeOfferActive)
        XCTAssertFalse(manager.shouldShowWelcomeOfferDeskBar)
        XCTAssertEqual(source.lastSyncedVariant, .welcomeSpecialOffer)
        XCTAssertEqual(source.lastSyncedOfferState?.analyticsValue, "eligible")

        // First paywall close triggers the real 24h clock.
        let activated = manager.activateWelcomeSpecialOfferIfEligible()
        XCTAssertEqual(activated?.isActive, true)
        XCTAssertTrue(manager.isWelcomeOfferActive)
        XCTAssertTrue(manager.shouldShowWelcomeOfferDeskBar)
        XCTAssertFalse(manager.hasProAccess)
        XCTAssertEqual(source.lastSyncedOfferState?.analyticsValue, "active")

        // Advance clock past 24 hours -> offer genuinely expires.
        currentNow = currentNow.addingTimeInterval(24 * 3600 + 30)
        manager.checkWelcomeOfferExpiration()

        XCTAssertFalse(manager.isWelcomeOfferActive)
        XCTAssertTrue(manager.welcomeOfferState.isExpired)
        XCTAssertFalse(manager.shouldShowWelcomeOfferDeskBar)
        XCTAssertNil(manager.activateWelcomeSpecialOfferIfEligible())
    }

    func testVariantAFreshUserIsNotEligibleForWelcomeSpecialOffer() async {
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
        XCTAssertFalse(manager.isWelcomeOfferActive)
        XCTAssertEqual(manager.welcomeOfferState, .notApplicable)
        XCTAssertFalse(manager.shouldShowWelcomeOfferDeskBar)
        XCTAssertNil(manager.activateWelcomeSpecialOfferIfEligible())
    }

    func testPurchasingProDuringActiveWelcomeOfferClearsOfferCleanly() async throws {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        store.overrideMode = .welcomeSpecialOffer

        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        await manager.verifyCurrentEntitlements()
        _ = manager.activateWelcomeSpecialOfferIfEligible()
        XCTAssertTrue(manager.isWelcomeOfferActive)
        XCTAssertTrue(manager.shouldShowWelcomeOfferDeskBar)

        source.hasPro = true
        try await manager.purchase(makeNoTrialYearlyProduct())

        XCTAssertTrue(manager.hasProAccess)
        XCTAssertTrue(manager.hasPaidProAccess)
        XCTAssertFalse(manager.isWelcomeOfferActive)
        XCTAssertEqual(manager.welcomeOfferState, .notApplicable)
        XCTAssertFalse(manager.shouldShowWelcomeOfferDeskBar)
    }

    // MARK: - Welcome Offer Selection & Trial Exclusion in Variant B

    func testVariantBWelcomeOfferPrefersDedicatedOfferingAndExcludesTrialSKU() {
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
            price: Decimal(string: "8.99")!,
            displayPrice: "$8.99",
            offeringIdentifier: "welcome_offer",
            hasFreeTrial: true
        )
        let noTrialWelcome = ProOfferCandidate(
            productID: ProPurchaseManager.yearlyTier2NoTrialProductID,
            planKind: .yearly,
            price: Decimal(string: "8.99")!,
            displayPrice: "$8.99",
            offeringIdentifier: "welcome_offer",
            hasFreeTrial: false
        )

        XCTAssertNil(
            ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
                abandoned: abandoned,
                candidates: [abandoned, trialTier2],
                excludeTrialProducts: true
            )
        )

        let decision = ProOfferSelectionPolicy.selectAbandonedCheckoutRescue(
            abandoned: abandoned,
            candidates: [abandoned, trialTier2, noTrialWelcome],
            excludeTrialProducts: true
        )
        XCTAssertEqual(decision?.productID, ProPurchaseManager.yearlyTier2NoTrialProductID)
        XCTAssertEqual(decision?.offeringIdentifier, "welcome_offer")
        XCTAssertEqual(decision?.offerDisplayPrice, "$8.99")
    }

    func testNoTrialSafetyGuardProtectsBaseTierWithoutCheaperWelcomeOffer() {
        let baseTierNoTrial = ProOfferCandidate(
            productID: ProPurchaseManager.yearlyNoTrialProductID,
            planKind: .yearly,
            price: Decimal(string: "28")!,
            displayPrice: "¥28",
            offeringIdentifier: "default_notrial",
            hasFreeTrial: false
        )
        let tier2NoTrial = ProOfferCandidate(
            productID: ProPurchaseManager.yearlyTier2NoTrialProductID,
            planKind: .yearly,
            price: Decimal(string: "68")!,
            displayPrice: "¥68",
            offeringIdentifier: "welcome_offer",
            hasFreeTrial: false
        )
        let tier3NoTrial = ProOfferCandidate(
            productID: ProPurchaseManager.yearlyTier3NoTrialProductID,
            planKind: .yearly,
            price: Decimal(string: "88")!,
            displayPrice: "¥88",
            offeringIdentifier: "west_tier3_notrial",
            hasFreeTrial: false
        )
        let allCandidates = [baseTierNoTrial, tier2NoTrial, tier3NoTrial]

        // China Tier 1 has no strictly cheaper welcome offer -> must NOT strip the 7-day free trial.
        XCTAssertFalse(
            PaywallExperimentPolicy.hasViableWelcomeSpecialOffer(
                for: [baseTierNoTrial],
                among: allCandidates
            )
        )
        // West Tier 3 has a cheaper Tier 2 no-trial welcome offer -> Group B no-trial + 24h offer stays active.
        XCTAssertTrue(
            PaywallExperimentPolicy.hasViableWelcomeSpecialOffer(
                for: [tier3NoTrial],
                among: allCandidates
            )
        )
    }

    func testPostHogAttachesExperimentVariantAndWelcomeOfferStateProperties() {
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false)
        store.overrideMode = .welcomeSpecialOffer
        _ = store.activateOfferIfEligible(hasPaidPro: false, hasPriorSubscription: false, now: Date())

        let exp = expectation(description: "PostHog payload includes Paywall A/B properties")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PaywallExperimentMockURLProtocol.self]
        let session = URLSession(configuration: config)

        PaywallExperimentMockURLProtocol.onBody = { body in
            let props = body["properties"] as? [String: Any]
            XCTAssertEqual(props?["paywall_experiment_id"] as? String, PaywallExperimentPolicy.experimentID)
            XCTAssertEqual(props?["paywall_ab_variant"] as? String, PaywallExperimentVariant.welcomeSpecialOffer.rawValue)
            XCTAssertEqual(props?["welcome_offer_state"] as? String, "active")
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

    func testRemoteMetadataFlipInLoadProductsReconcilesWelcomeOfferDuration() async {
        let source = FakeExperimentEntitlementSource()
        let store = PaywallExperimentStore(defaults: defaults, keychainEnabled: false, nowProvider: { [self] in self.currentNow })
        store.persistedVariant = .traditional

        let manager = ProPurchaseManager(
            source: source,
            defaults: defaults,
            automaticallyStart: false,
            experimentStore: store,
            nowProvider: { [self] in self.currentNow }
        ) { _ in }

        await manager.verifyCurrentEntitlements()
        XCTAssertEqual(manager.welcomeOfferState, .notApplicable)

        source.remoteMetadata = [
            "paywall_ab_variant": "welcome_special_offer",
            "special_offer_hours": 12,
        ]
        _ = await manager.loadProducts()

        XCTAssertEqual(manager.paywallExperimentVariant, .welcomeSpecialOffer)
        XCTAssertEqual(manager.welcomeOfferState, .eligible)

        let active = manager.activateWelcomeSpecialOfferIfEligible()
        XCTAssertEqual(active?.remainingSeconds(at: currentNow), 12 * 3600)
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

    // MARK: - Long-Tail Reading Milestone Paywall Policy

    func testReadingMilestonePaywallTriggersAtThreeDistinctDaysOrSixtyCumulativeMinutes() {
        XCTAssertEqual(ReadingMilestonePaywallPolicy.shownKey, "pagepilot_milestone_paywall_shown_v1")
        XCTAssertEqual(ReadingMilestonePaywallPolicy.analyticsSource, "reading_milestone")
        XCTAssertEqual(ReadingMilestonePaywallPolicy.minimumDistinctReadingDays, 3)
        XCTAssertEqual(ReadingMilestonePaywallPolicy.minimumCumulativeReadingSeconds, 3_600)

        // Below both thresholds -> does not trigger.
        XCTAssertFalse(
            ReadingMilestonePaywallPolicy.shouldPresent(
                hasProAccess: false,
                distinctReadingDays: 2,
                cumulativeReadingSeconds: 3_599,
                isWelcomeOfferActive: false,
                hasShownMilestonePaywall: false
            )
        )

        // Reaches >= 3 distinct reading days -> triggers even under 60 min cumulative.
        XCTAssertTrue(
            ReadingMilestonePaywallPolicy.shouldPresent(
                hasProAccess: false,
                distinctReadingDays: 3,
                cumulativeReadingSeconds: 300,
                isWelcomeOfferActive: false,
                hasShownMilestonePaywall: false
            )
        )

        // Reaches >= 3600s cumulative reading time -> triggers even under 3 distinct days.
        XCTAssertTrue(
            ReadingMilestonePaywallPolicy.shouldPresent(
                hasProAccess: false,
                distinctReadingDays: 1,
                cumulativeReadingSeconds: 3_600,
                isWelcomeOfferActive: false,
                hasShownMilestonePaywall: false
            )
        )
    }

    func testReadingMilestonePaywallRespectsProActiveWelcomeOfferAndOneTimeDefaults() {
        // Pro user -> never triggers.
        XCTAssertFalse(
            ReadingMilestonePaywallPolicy.shouldPresent(
                hasProAccess: true,
                distinctReadingDays: 10,
                cumulativeReadingSeconds: 10_000,
                isWelcomeOfferActive: false,
                hasShownMilestonePaywall: false
            )
        )

        // Active 24h welcome offer countdown -> suppressed.
        XCTAssertFalse(
            ReadingMilestonePaywallPolicy.shouldPresent(
                hasProAccess: false,
                distinctReadingDays: 5,
                cumulativeReadingSeconds: 7_200,
                isWelcomeOfferActive: true,
                hasShownMilestonePaywall: false
            )
        )

        // Already shown -> suppressed.
        XCTAssertFalse(
            ReadingMilestonePaywallPolicy.shouldPresent(
                hasProAccess: false,
                distinctReadingDays: 5,
                cumulativeReadingSeconds: 7_200,
                isWelcomeOfferActive: false,
                hasShownMilestonePaywall: true
            )
        )

        // Stateful UserDefaults persistence (one-time per install).
        XCTAssertFalse(ReadingMilestonePaywallPolicy.hasShown(defaults: defaults))
        XCTAssertTrue(
            ReadingMilestonePaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                distinctReadingDays: 3,
                cumulativeReadingSeconds: 600,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )

        ReadingMilestonePaywallPolicy.markShown(defaults: defaults)
        XCTAssertTrue(ReadingMilestonePaywallPolicy.hasShown(defaults: defaults))
        XCTAssertTrue(defaults.bool(forKey: "pagepilot_milestone_paywall_shown_v1"))
        XCTAssertFalse(
            ReadingMilestonePaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                distinctReadingDays: 5,
                cumulativeReadingSeconds: 7_200,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )
    }

    func testDayZeroOnboardingPaywallPolicyGuardsAndOneTimePersistence() {
        // Existing/upgrading users who never triggered fresh onboarding completion are NOT eligible.
        XCTAssertFalse(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )

        // Fresh user finishes onboarding -> becomes eligible once.
        DayZeroOnboardingPaywallPolicy.markEligibleOnOnboardingComplete(defaults: defaults)
        XCTAssertTrue(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )

        // Pro users and active welcome-offer users are suppressed.
        XCTAssertFalse(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: true,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )
        XCTAssertFalse(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                isWelcomeOfferActive: true,
                defaults: defaults
            )
        )

        // Once shown, persists permanently and re-arming is a no-op until explicit reset.
        DayZeroOnboardingPaywallPolicy.markShown(defaults: defaults)
        XCTAssertFalse(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )
        DayZeroOnboardingPaywallPolicy.markEligibleOnOnboardingComplete(defaults: defaults)
        XCTAssertFalse(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )

        // Reset clears both keys cleanly.
        DayZeroOnboardingPaywallPolicy.reset(defaults: defaults)
        DayZeroOnboardingPaywallPolicy.markEligibleOnOnboardingComplete(defaults: defaults)
        XCTAssertTrue(
            DayZeroOnboardingPaywallPolicy.shouldPresentNow(
                hasProAccess: false,
                isWelcomeOfferActive: false,
                defaults: defaults
            )
        )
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
    var lastSyncedOfferState: WelcomeSpecialOfferState?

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
    func syncExperimentAttributes(variant: PaywallExperimentVariant, offerState: WelcomeSpecialOfferState) {
        lastSyncedVariant = variant
        lastSyncedOfferState = offerState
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
