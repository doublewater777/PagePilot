# PagePilot RevenueCat & Monetization

## Configuration

- Project: `proj1f57f9a1` ([dashboard](https://app.revenuecat.com/projects/proj1f57f9a1)).
- App: `app334401cbe5`, App Store bundle ID `com.panyang.PagePilot`.
- SDK: `purchases-ios-spm` `5.94.0`, linked only to the iOS app.
- Entitlement: `pro` (`entl41349e3562`).
- Default offering: `default` (`ofrngb81f7934e3`) with regional tier offerings and paired `*_notrial` offerings (fallback `default_notrial`).

### Product SKU Matrix (12 SKUs across 3 Regional Tiers)

All Pro SKUs share the prefix `com.panyang.PagePilot.pro.` (`ProPurchaseManager.allKnownProProductIDs`):

| Tier | Monthly | Yearly (7-day free trial) | Yearly (No Trial, shipped in 3.0.2) | Lifetime (Non-Consumable) |
| --- | --- | --- | --- | --- |
| **Base (incl. China)** | `com.panyang.PagePilot.pro.monthly` | `com.panyang.PagePilot.pro.yearly` | `com.panyang.PagePilot.pro.yearly.notrial` (ASC `6850064939`) | `com.panyang.PagePilot.pro.lifetime` |
| **Tier 2** | `com.panyang.PagePilot.pro.monthly.tier2` | `com.panyang.PagePilot.pro.yearly.tier2` | `com.panyang.PagePilot.pro.yearly.tier2.notrial` (ASC `6850065304`) | `com.panyang.PagePilot.pro.lifetime.tier2` |
| **Tier 3** | `com.panyang.PagePilot.pro.monthly.tier3` | `com.panyang.PagePilot.pro.yearly.tier3` | `com.panyang.PagePilot.pro.yearly.tier3.notrial` (ASC `6850065361`) | `com.panyang.PagePilot.pro.lifetime.tier3` |

The iOS public SDK key lives in `Integrations/SPM/RevenueCat.xcconfig` (included in both Debug and Release). This is a public client key; no Apple private key or RevenueCat secret key is stored in the repository. Machine-local overrides go in the gitignored `Integrations/SPM/RevenueCat.local.xcconfig`.

The Apple In-App Purchase key, App Store Connect metadata import credentials, and App Store Server Notifications V2 are configured in the RevenueCat dashboard. The SDK fetches localized prices, introductory trials, and promotional offers from StoreKit through RevenueCat.

## Paywall A/B Experiment v2 (`paywall_ab_welcome_offer_v2`)

Implemented in `Sources/Store/PaywallExperiment.swift` and `Sources/Store/ProPurchaseManager.swift`:

- **Bucketing**: Stable 50/50 FNV-1a 64-bit split on a sticky anonymous seed (`PaywallExperimentPolicy.stableBucketVariant`), persisted in `UserDefaults` and reconciled with iCloud/local Keychain (`kSecAttrService = "com.panyang.PagePilot.paywall_ab_v2"`). Remote offering metadata (`paywall_ab_variant`, `special_offer_hours` / `welcome_offer_hours`) or developer overrides (`PaywallExperimentOverride`) can override local bucketing.
- **Group A (`traditional`)**: Shows the standard offering with the 7-day introductory free trial on eligible yearly SKUs.
- **Group B (`welcome_special_offer`)**: 2-step **24-hour Welcome Special Offer** flow (no upfront free Pro pass on launch):
  1. **Step 1 (Anchor Paywall)**: Resolves the paired `<baseOfferingID>_notrial` offering (falling back to `default_notrial`) so users see the clean no-trial standard price first.
  2. **Step 2 (Real 24h Welcome Special Offer)**: Triggered when an eligible Group B user first dismisses the paywall or cancels checkout. Starts a real, Keychain-persisted 24-hour countdown (`defaultSpecialOfferDuration = 24h`) that survives reinstalls and cannot be reset by non-developer users. Surfaced via `AbandonedCheckoutRescueSheet` (`.welcomeSpecialOffer`), a quiet `HomeView` desk bar (re-surfaces within the final 2 hours if dismissed earlier), and a Settings banner (`MeView`).
- **Base / China Tier Exclusion**: `ProOfferSelectionPolicy.neverOfferedIDs` excludes the base SKUs (`monthly`, `yearly`, `yearly.notrial`, `lifetime`) from automated discount step-downs so high regional tiers (`tier3` / `tier2`) step down cleanly without discounting the lowest regional tier.
- **Subscriber Attributes**: Synced to RevenueCat on assignment and offer state transitions (`paywall_experiment_id`, `paywall_ab_variant`, `welcome_offer_state`).

## Dedicated Offer & Retention Offerings

`ProOfferSelectionPolicy` (`Sources/Store/ProOfferRetention.swift`) evaluates dedicated RevenueCat offerings (plus StoreKit promotional offers and lower-tier fallbacks) with a minimum 10% real savings guard (`minimumSavingsPercent = 10`):

- **Checkout Rescue / Welcome Special Offer offerings**: `welcome_offer`, `special_offer`, `rescue_offer`, `checkout_rescue`, `exit_offer`.
  - Group A abandoned checkout rescue enforces a 7-day cooldown (`ProRescueCooldownPolicy.cooldownInterval`) and at most once per session.
  - Group B excludes trial products (`excludeTrialProducts: true`) so the 24h Welcome Special Offer stays cleanly no-trial.
- **Cancel Retention & Win-Back offerings**: `retention_offer`, `cancel_retention`, `winback_offer`.
  - Prefers eligible StoreKit Promotional Offers on the user's current/anchor SKU before stepping down to a lower-priced subscription SKU.

## App Behavior & Pro Gating

- `AppDelegate` configures RevenueCat before `AppModule` accesses `ProPurchaseManager`. Custom SwiftUI paywall (`PaywallView`) and retention sheets (`PaywallRetentionSheets.swift`) render directly from RevenueCat packages; no RevenueCatUI hosted paywall is used.
- `ProPurchaseManager` gates:
  - Free bookshelf limit: **5 Books** (`freeBookLimit = 5`)
  - Free highlight/note limit: **10 Highlights** (`freeHighlightLimit = 10`)
  - iCloud Sync (`PaywallContext.cloudSync`)
  - Nearby iPad / Mac Watch & iPhone Remote relay (`PaywallContext.iPadWatchRelay`)
  - Historical reading stats (`PaywallContext.readingStats`)
  - Public Library **For You** AI book picker (`PaywallContext.aiBookPicker`), whose Pro benefit bullet (`paywall_point_ai_picker`) is shown on `PaywallView` **only** when `PublicLibraryAvailabilityService.shared.isAvailable == true`.
- Network failures preserve cached Pro status. Empty delegate updates trigger guarded re-verification against StoreKit 2 `Transaction.currentEntitlements` before revoking access.
- DEBUG overrides (`-PagePilotDebugPro`, `ProAccessOverride`, `PaywallExperimentOverride`, `-ShowWelcomeSpecialOfferPreview`, `-ForceShowRescueOffer`) remain available for QA.

## Existing Customers

Original App Store product IDs (`monthly`, `yearly`, `lifetime`) remain unchanged, preserving existing subscribers' renewal prices and schedules. On first launch with RevenueCat, `syncPurchases()` imports existing Apple purchases without prompting for manual restore; `revenuecat_synced_v1` is written only after confirmed sync. A read-only StoreKit 2 entitlement check (`RevenueCatEntitlementSource.hasVerifiedLegacyPurchase`) guards against accidental revocation if RevenueCat lags behind Apple.

## Verification & Local Testing

Unit and integration test suites covering monetization:

- `Tests/ProPurchaseManagerTests.swift` — cached access on errors, legacy sync/retries, delegate updates, expiration, cancellation, restore, public key validation, entitlement mapping, and DEBUG overrides.
- `Tests/PaywallExperimentTests.swift` — FNV-1a 50/50 bucketing, `_notrial` offering pairing, Keychain persistence, 24h Welcome Special Offer activation/expiry/desk-bar re-surfacing, and ineligibility for prior/active Pro users.
- `Tests/PaywallSubscriptionCopyTests.swift` — trial and paid billing disclosures across all 5 app locales.
- `Tests/ProRetentionOfferTests.swift` — abandoned checkout rescue, welcome offer, cancel retention, win-back selection, base-tier exclusion (`neverOfferedIDs`), and 7-day cooldown.
- `Tests/ProStoreKitIntegrationTests.swift` — opt-in local StoreKitTest suite (`PagePilot.storekit` includes `monthly`, `yearly` with 7-day free trial, `yearly.notrial`, and `lifetime`).

**3.0.2 (Build 123) Status**:
- All 3 no-trial yearly subscriptions (`6850064939`, `6850065304`, `6850065361`) and PagePilot **3.0.2 (Build 123)** passed App Store Review and are `READY_FOR_SALE`.
- Monetization & localization checks verified prior to Build 123 submission (`PaywallExperimentTests` 12/12, `PaywallSubscriptionCopyTests` 16/16, `ProRetentionOfferTests` 13/13, plus `scripts/validate-localization.py` across all 5 locales).

### Running Opt-In Local StoreKit Tests

`ProStoreKitIntegrationTests` skips by default. To run locally with `PagePilot.storekit`:

- Build arguments: `CODE_SIGNING_ALLOWED=NO`, `ONLY_ACTIVE_ARCH=YES`, `REVENUECAT_API_KEY=` (empty for this test build only), `-only-testing:PagePilotTests/ProStoreKitIntegrationTests`.
- Test environment: `PAGEPILOT_RC_LOCAL_STOREKIT=1` (add `PAGEPILOT_RC_LOCAL_SMOKE=1` and `PAGEPILOT_RC_SMOKE_API_KEY` for the optional live RevenueCat sandbox smoke test).
- Never persist an empty-key override; rebuild normally afterward.

## Release Acceptance Checklist (Sandbox / Device)

Use a dedicated test installation (never one holding real user books) when testing reinstall/restore flows:

1. Purchase a current offering package (including Group B `_notrial` or 24h Welcome Special Offer) on a real device signed into an Apple sandbox account and verify the customer, transaction, subscriber attributes, and active `pro` entitlement in RevenueCat Sandbox.
2. Cancel the Apple purchase sheet and verify loading state clears cleanly, no error alert appears, and Group B activates the 24h Welcome Special Offer (or Group A respects rescue cooldown).
3. Reinstall and tap **Restore Purchases** from the paywall; verify Pro Access returns and Keychain preserves prior experiment eligibility.
4. Upgrade an existing subscriber in place without uninstalling; verify Pro remains uninterrupted and no welcome offer is shown.
