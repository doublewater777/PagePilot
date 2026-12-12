//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import XCTest
@testable import PagePilot

final class ContextualProConversionTests: XCTestCase {
    func testReadingSessionIntentEventUsesStableDestinationAndSourceParameters() {
        let event = AnalyticsEvent.readingSessionInsightIntent(
            destination: .prediction,
            source: .sessionSummary
        )

        XCTAssertEqual(event.name, "reading_session_insight_intent")
        XCTAssertEqual(event.parameters["destination"], "prediction")
        XCTAssertEqual(event.parameters["source"], "reading_session_summary")
    }

    func testContextualUpgradeIntentUsesStableSourceParameters() {
        let event = AnalyticsEvent.proUpgradeIntent(source: .readingHistoryPreview)

        XCTAssertEqual(event.name, "pro_upgrade_intent")
        XCTAssertEqual(event.parameters, ["source": "reading_history_preview"])
        XCTAssertEqual(
            ReadingSessionAnalytics.Source.readingPredictionPreview.rawValue,
            "reading_prediction_preview"
        )
    }

    func testAnalyticsWrapperRemainsNotificationCenterBased() throws {
        let source = try Self.source(named: "Sources/Store/Analytics.swift")

        XCTAssertTrue(source.contains("NotificationCenter.default.post(name: .analyticsEventLogged"))
        XCTAssertFalse(source.contains("import Firebase"))
        XCTAssertFalse(source.contains("import Mixpanel"))
        XCTAssertFalse(source.contains("import Amplitude"))
    }

    func testSummaryOffersNonBlockingHistoryAndPredictionActionsWithoutPaywall() throws {
        let source = try Self.source(named: "Sources/Reader/Common/ReaderViewController.swift")

        XCTAssertTrue(source.contains(#"readingSessionSummary.history"#))
        XCTAssertTrue(source.contains(#"readingSessionSummary.prediction"#))
        XCTAssertTrue(source.contains("destination: .history"))
        XCTAssertTrue(source.contains("destination: .prediction"))
        XCTAssertTrue(source.contains("source: .sessionSummary"))

        guard let summaryStart = source.range(of: "final class ReadingSessionSummaryViewController"),
              let presenterStart = source.range(of: "enum ReadingSessionSummaryPresenter") else {
            return XCTFail("Summary UI boundaries are missing")
        }
        let summarySource = String(source[summaryStart.lowerBound..<presenterStart.lowerBound])
        XCTAssertFalse(summarySource.contains("PaywallView"))
        XCTAssertTrue(summarySource.contains("dismissButton.addTarget"))
    }

    func testHistoryAndPredictionLockedSurfacesPreviewPremiumValueAndUseContextualPaywallSource() throws {
        let source = try Self.source(named: "Sources/Home/ReadingStatsView.swift")

        XCTAssertTrue(source.contains("ReadingPremiumPreviewCard("))
        XCTAssertTrue(source.contains("reading_history_preview_title"))
        XCTAssertTrue(source.contains("reading_prediction_preview_title"))
        XCTAssertTrue(source.contains(#"bodyText: NSLocalizedString("reading_history_preview_body""#))
        XCTAssertTrue(source.contains("let bodyText: String"))
        XCTAssertTrue(source.contains(".proUpgradeIntent(source: source)"))
        XCTAssertTrue(source.contains("PaywallView(analyticsSource: paywallSource.rawValue)"))
        XCTAssertTrue(source.contains("book == nil ? .readingHistoryPreview : .readingPredictionPreview"))

        guard let lockedStart = source.range(of: "private var lockedContent: some View"),
              let stateStart = source.range(
                of: "private func historyStateView",
                range: lockedStart.lowerBound..<source.endIndex
              ) else {
            return XCTFail("Locked preview surface boundaries are missing")
        }
        let lockedSource = String(source[lockedStart.lowerBound..<stateStart.lowerBound])
        XCTAssertTrue(lockedSource.contains(".frame(maxWidth: 520)"))
        XCTAssertFalse(lockedSource.contains("UIDevice.current"))
    }

    func testContextualPaywallLogsProvidedSourceInsteadOfOnlyGenericSheetSource() throws {
        let source = try Self.source(named: "Sources/Home/PaywallView.swift")

        XCTAssertTrue(source.contains(#"analyticsSource: String = "paywall_sheet""#))
        XCTAssertTrue(source.contains(".paywallViewed(source: analyticsSource)"))
    }

    func testPaywallDefaultsToYearlyTrialPlanFirst() throws {
        let source = try Self.source(named: "Sources/Home/PaywallView.swift")

        XCTAssertTrue(source.contains("a.planKind.displayOrder < b.planKind.displayOrder"))
        XCTAssertTrue(source.contains("products.first(where: { $0.planKind == .yearly })"))
        XCTAssertEqual(PaywallPlanKind.yearly.displayOrder, 0)
        XCTAssertEqual(PaywallPlanKind.monthly.displayOrder, 1)
        XCTAssertEqual(PaywallPlanKind.lifetime.displayOrder, 2)
        XCTAssertTrue(ProPurchaseManager.isProProductID("com.panyang.PagePilot.pro.yearly.tier2"))
        XCTAssertTrue(ProPurchaseManager.isProProductID("com.panyang.PagePilot.pro.lifetime.tier2"))
        XCTAssertFalse(ProPurchaseManager.isProProductID("com.other.app.pro"))
    }

    func testPaywallViewedIsOnlyLoggedInsidePaywallView() throws {
        let callerPaths = [
            "Sources/App/AppModule.swift",
            "Sources/Library/LibraryViewController.swift",
            "Sources/Reader/Common/VisualReaderViewController.swift",
            "Sources/Home/ReadingStatsView.swift",
            "Sources/Home/JournalView.swift",
            "Sources/Me/MeView.swift",
            "Sources/Me/MyNotesView.swift",
            "Sources/Me/CloudSyncSettingsView.swift",
            "Sources/Me/IPadWatchConnectionView.swift",
            "Sources/Me/WatchSettingsView.swift",
            "Sources/Me/PhoneControlView.swift",
        ]
        for path in callerPaths {
            let source = try Self.source(named: path)
            XCTAssertFalse(
                source.contains(".paywallViewed("),
                "\(path) should pass analyticsSource into PaywallView instead of double-logging paywallViewed"
            )
        }
    }

    func testConversionPaywallLocalizationKeysExistInEverySupportedLocale() throws {
        let paths = [
            "Sources/Resources/en.lproj/Localizable.strings",
            "Sources/Resources/zh-Hans.lproj/Localizable.strings",
            "Sources/Resources/es.lproj/Localizable.strings",
            "Sources/Resources/fr.lproj/Localizable.strings",
            "Sources/Resources/de.lproj/Localizable.strings",
        ]
        let keys = [
            "paywall_trial_badge_format",
            "paywall_book_limit_title",
            "paywall_book_limit_subtitle",
            "paywall_notes_limit_title",
            "paywall_notes_limit_subtitle",
            "paywall_stats_title",
            "paywall_stats_subtitle",
            "paywall_post_reading_title",
            "paywall_post_reading_subtitle",
            "paywall_post_reading_subtitle_watch",
            "paywall_post_reading_subtitle_remote",
            "paywall_post_reading_chip_remote",
            "onboarding_watch_badge_ready",
            "onboarding_watch_badge_open_watch",
            "onboarding_watch_badge_install",
            "onboarding_watch_badge_not_worn",
            "onboarding_watch_open_watch_app",
            "onboarding_watch_try_phone_remote",
            "paywall_timeline_today_title",
            "paywall_timeline_today_subtitle",
            "paywall_timeline_day_format",
            "paywall_timeline_remind_toggle",
            "paywall_timeline_end_subtitle_format",
            "paywall_zero_due_today",
            "paywall_success_icloud_prompt",
            "paywall_success_enable_icloud",
            "paywall_success_later",
            "paywall_trial_reminder_notif_title",
            "paywall_trial_reminder_notif_body",
            "desk_pro_trial_pill",
            "phone_control_free_trial_banner_format",
            "onboarding_watch_retry_connection",
            "desk_sample_only_import_title",
            "desk_sample_only_import_subtitle",
            "desk_sample_only_import_files",
        ]
        for path in paths {
            let source = try Self.source(named: path)
            for key in keys {
                XCTAssertTrue(source.contains("\"\(key)\""), "\(path) is missing \(key)")
            }
        }
    }

    func testRS7LocalizationKeysExistInEverySupportedAppLocale() throws {
        let paths = [
            "Sources/Resources/en.lproj/Localizable.strings",
            "Sources/Resources/zh-Hans.lproj/Localizable.strings",
            "Sources/Resources/es.lproj/Localizable.strings",
            "Sources/Resources/fr.lproj/Localizable.strings",
            "Sources/Resources/de.lproj/Localizable.strings",
        ]
        let keys = [
            "reader_session_summary_history_action",
            "reader_session_summary_prediction_action",
            "reading_prediction_locked_title",
            "reading_prediction_locked_body",
            "reading_history_preview_title",
            "reading_history_preview_body",
            "reading_prediction_preview_title",
            "reading_prediction_preview_body",
        ]

        for path in paths {
            let source = try Self.source(named: path)
            for key in keys {
                XCTAssertTrue(source.contains("\"\(key)\""), "\(path) is missing \(key)")
            }
        }
    }

    func testOnboardingPaywallPassesExplicitAnalyticsSource() throws {
        let source = try Self.source(named: "iPhone/OnboardingView.swift")
        XCTAssertTrue(
            source.contains(#"PaywallView(context: .iPadWatchRelay, analyticsSource: "onboarding_ipad_paywall")"#),
            "OnboardingView must pass an explicit analyticsSource instead of falling back to generic paywall_sheet"
        )
    }

    func testPostReadingOfferValueAnchorPrioritizesHandsFreeExperience() {
        XCTAssertEqual(
            PostReadingTrialOfferPolicy.valueAnchor(isWatchActivated: true, remoteTurnsUsed: 5),
            .watchActivated
        )
        XCTAssertEqual(
            PostReadingTrialOfferPolicy.valueAnchor(isWatchActivated: false, remoteTurnsUsed: 3),
            .remoteControlUsed
        )
        XCTAssertEqual(
            PostReadingTrialOfferPolicy.valueAnchor(isWatchActivated: false, remoteTurnsUsed: 0),
            .firstReading
        )
        XCTAssertEqual(PostReadingOfferValueAnchor.watchActivated.subtitleKey, "paywall_post_reading_subtitle_watch")
        XCTAssertEqual(PostReadingOfferValueAnchor.remoteControlUsed.subtitleKey, "paywall_post_reading_subtitle_remote")
        XCTAssertEqual(PostReadingOfferValueAnchor.firstReading.subtitleKey, "paywall_post_reading_subtitle")
    }

    func testWatchGuideActionPolicyProvidesFallbacksAndGenerousPacing() {
        XCTAssertEqual(WatchGuideActionPolicy.autoCollapseDelaySeconds(for: .ready), 18)
        XCTAssertEqual(WatchGuideActionPolicy.autoCollapseDelaySeconds(for: .unreachable), 18)
        XCTAssertEqual(WatchGuideActionPolicy.autoCollapseDelaySeconds(for: .appNotInstalled), 14)

        XCTAssertTrue(WatchGuideActionPolicy.showsReconnectAction(for: .appNotInstalled))
        XCTAssertTrue(WatchGuideActionPolicy.showsReconnectAction(for: .unreachable))
        XCTAssertFalse(WatchGuideActionPolicy.showsReconnectAction(for: .ready))

        XCTAssertTrue(WatchGuideActionPolicy.showsPhoneRemoteFallback(for: .appNotInstalled))
        XCTAssertTrue(WatchGuideActionPolicy.showsPhoneRemoteFallback(for: .unreachable))
        XCTAssertTrue(WatchGuideActionPolicy.showsPhoneRemoteFallback(for: .unpaired))
        XCTAssertFalse(WatchGuideActionPolicy.showsPhoneRemoteFallback(for: .ready))

        let event = AnalyticsEvent.onboardingWatchGuideFallbackSelected(
            availability: "unreachable",
            fallback: "phone_remote"
        )
        XCTAssertEqual(event.name, "onboarding_watch_guide_fallback_selected")
        XCTAssertEqual(event.parameters, ["availability": "unreachable", "fallback": "phone_remote"])
    }

    private static func source(named path: String) throws -> String {
        let repositoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repositoryURL.appendingPathComponent(path),
            encoding: .utf8
        )
    }
}
