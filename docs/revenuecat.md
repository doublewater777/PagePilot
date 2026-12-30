# PagePilot RevenueCat & Monetization

## Configuration

- Project: `proj1f57f9a1` ([dashboard](https://app.revenuecat.com/projects/proj1f57f9a1)).
- App: `app334401cbe5`, App Store bundle ID `com.panyang.PagePilot`.
- SDK: `purchases-ios-spm` `5.94.0`, linked only to the iOS app.
- Entitlement: `pro` (`entl41349e3562`).
- Default offering: `default` (`ofrngb81f7934e3`) with regional tier offerings and paired `*_notrial` offerings (fallback `default_notrial`).

### Product SKU Matrix (12 SKUs across 3 Regional Tiers)

All Pro SKUs share the prefix `com.panyang.PagePilot.pro.` (`ProPurchaseManager.allKnownProProductIDs`). Regional pricing is equalized across all 175 territories from USA base price points; subscription increases preserve existing subscribers' current prices (`--preserved`).

| Tier | Monthly | Yearly (Free Trial) | Yearly (No Trial, shipped in 3.0.2) | Lifetime (Non-Consumable) |
| --- | --- | --- | --- | --- |
| **Base (incl. China — unchanged)** | `com.panyang.PagePilot.pro.monthly` (ASC `6775113575`, USA `$0.99` / CN `¥6`) | `com.panyang.PagePilot.pro.yearly` (ASC `6775113917`, USA `$4.99` / CN `¥28–¥38`, 7-day trial) | `com.panyang.PagePilot.pro.yearly.notrial` (ASC `6850064939`, USA `$4.99`) | `com.panyang.PagePilot.pro.lifetime` (ASC `6775114052`, USA `$14.99` / CN `¥68`) |
| **Tier 2 (Mid-GDP & Tier-3 Rescue Anchor)** | `com.panyang.PagePilot.pro.monthly.tier2` (ASC `6842509586`, USA `$1.99` → **`$2.99`** eff. `2027-01-01`) | `com.panyang.PagePilot.pro.yearly.tier2` (ASC `6842509203`, USA `$9.99` → **`$14.99`** eff. `2027-01-01`, 7-day trial) | `com.panyang.PagePilot.pro.yearly.tier2.notrial` (ASC `6850065304`, USA `$9.99` → **`$14.99`** eff. `2027-01-01`) | `com.panyang.PagePilot.pro.lifetime.tier2` (ASC `6842509449`, USA `$29.99` → **`$34.99`** immediate) |
| **Tier 3 (High-GDP US / Western Europe)** | `com.panyang.PagePilot.pro.monthly.tier3` (ASC `6842510034`, USA `$2.99` → **`$4.99`** eff. `2027-01-01`) | `com.panyang.PagePilot.pro.yearly.tier3` (ASC `6842509628`, USA `$12.99` → **`$24.99`** eff. `2027-01-01`, **14-day trial** `TWO_WEEKS` eff. `2027-01-01`) | `com.panyang.PagePilot.pro.yearly.tier3.notrial` (ASC `6850065361`, USA `$12.99` → **`$24.99`** eff. `2027-01-01`) | `com.panyang.PagePilot.pro.lifetime.tier3` (ASC `6842509726`, USA `$39.99` → **`$49.99`** immediate) |

- **Tier 3 14-Day Trial Rollover**: Existing `ONE_WEEK` introductory offers on `6842509628` end on `2026-12-31` across all 175 territories, seamlessly followed by open-ended `TWO_WEEKS` (`FREE_TRIAL`, 1 period) introductory offers starting `2027-01-01` (aligned with the `$24.99` price schedule). Existing Tier 2 and Tier 3 subscribers keep their prior renewal prices via ASC `--preserved`.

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
  - Free bookshelf limit: **2 Books** (`freeBookLimit = 2`, tightened from 5; excludes the built-in sample book). Legacy free users who already have 3–5 books retain full access to open and read their existing library; only importing additional books beyond the 2-book free limit is gated.
  - Free highlight/note limit: **10 Highlights** (`freeHighlightLimit = 10`)
  - iCloud Sync (`PaywallContext.cloudSync`)
  - Obsidian Vault & Notion API Knowledge Sync (`PaywallContext.knowledgeSync`; Calibre OPDS remains free)
  - WebDAV / NAS Cloud Libraries (`PaywallContext.webDAV`)
  - Hands-free Auto Page Turn (`PaywallContext.autoPageTurn`)
  - Nearby iPad / Mac Watch & iPhone Remote relay (`PaywallContext.iPadWatchRelay`)
  - Historical reading stats (`PaywallContext.readingStats`)
  - Public Library **For You** AI book picker (`PaywallContext.aiBookPicker`)
- **Day-0 Post-Onboarding Paywall (`DayZeroOnboardingPaywallPolicy` in `Sources/Store/PaywallExperiment.swift`)**:
  - One-time dismissible paywall (`PaywallContext.general`, `analyticsSource: "day0_onboarding"`) armed when a fresh user completes or skips `OnboardingView` and presented smoothly in `HomeView.suggest()` (never triggered for upgrading existing users or Pro users).
- **Long-Tail Reading Milestone Paywall (`ReadingMilestonePaywallPolicy` in `Sources/Store/PaywallExperiment.swift`)**:
  - One-time non-intrusive paywall (`PaywallContext.general`, `analyticsSource: "reading_milestone"`, persisted under `UserDefaults` key `pagepilot_milestone_paywall_shown_v1`) presented in `HomeView.suggest()` only when returning to `HomeView` (never interrupting active reading).
  - Eligible when a user is non-Pro, has not previously seen the milestone paywall, is not in an active 24h Welcome Special Offer countdown, and has reached **≥ 3 distinct reading days OR ≥ 3,600 seconds (60 min) cumulative reading time**.
- Network failures preserve cached Pro status. Empty delegate updates trigger guarded re-verification against StoreKit 2 `Transaction.currentEntitlements` before revoking access.
- DEBUG overrides (`-PagePilotDebugPro`, `ProAccessOverride`, `PaywallExperimentOverride`, `-ShowWelcomeSpecialOfferPreview`, `-ForceShowRescueOffer`) remain available for QA.

## Existing Customers

Original App Store product IDs (`monthly`, `yearly`, `lifetime`) remain unchanged, preserving existing subscribers' renewal prices and schedules. On first launch with RevenueCat, `syncPurchases()` imports existing Apple purchases without prompting for manual restore; `revenuecat_synced_v1` is written only after confirmed sync. A read-only StoreKit 2 entitlement check (`RevenueCatEntitlementSource.hasVerifiedLegacyPurchase`) guards against accidental revocation if RevenueCat lags behind Apple.

## Verification & Local Testing

Unit and integration test suites covering monetization:

- `Tests/ProPurchaseManagerTests.swift` — cached access on errors, legacy sync/retries, delegate updates, expiration, cancellation, restore, public key validation, entitlement mapping, and DEBUG overrides.
- `Tests/PaywallExperimentTests.swift` — FNV-1a 50/50 bucketing, `_notrial` offering pairing, Keychain persistence, 24h Welcome Special Offer activation/expiry/desk-bar re-surfacing, ineligibility for prior/active Pro users, and `ReadingMilestonePaywallPolicy` thresholds/guards/one-time persistence.
- `Tests/BookQuotaTests.swift` — 2-book free quota enforcement, sample-book exclusion, concurrency safety, and legacy over-quota readability preservation.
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
