//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

enum ReadingSessionAnalytics {
    enum Destination: String { case history, prediction }

    enum Source: String {
        case sessionSummary = "reading_session_summary"
        case readingHistoryPreview = "reading_history_preview"
        case readingPredictionPreview = "reading_prediction_preview"
    }
}

/// Lightweight analytics wrapper for tracking Pro and onboarding funnels via NotificationCenter.
enum AnalyticsEvent {
    case paywallViewed(source: String)
    case paywallDismissed(source: String = "paywall_sheet", selectedProductID: String = "", offeringID: String = "")
    case purchaseStarted(productID: String = "", source: String = "paywall_sheet", isTrial: Bool = false, offeringID: String = "")
    case purchaseSucceeded(productID: String = "", source: String = "paywall_sheet", isTrial: Bool = false, offeringID: String = "")
    case purchaseFailed(error: String, productID: String = "", source: String = "paywall_sheet")
    case purchaseCancelled(productID: String = "", source: String = "paywall_sheet", offeringID: String = "")
    case purchasePending
    case purchaseRestored
    case proAccessGranted
    case trialActivated(productID: String = "", source: String = "paywall_sheet", reminderEnabled: Bool = false, offeringID: String = "")
    case trialExpired
    case paywallExperimentAssigned(variant: String, experimentID: String = PaywallExperimentPolicy.experimentID)
    case welcomeSpecialOfferStarted(durationHours: Int)
    case welcomeSpecialOfferExpired
    case welcomeSpecialOfferShown(productID: String, referenceProductID: String, savingsPercent: Int, source: String)
    case welcomeSpecialOfferAccepted(productID: String, savingsPercent: Int, source: String)
    case welcomeSpecialOfferDismissed(productID: String, source: String)
    case whatsNewShown(releaseID: String)
    case whatsNewRemoteModeChosen(choice: String, releaseID: String)
    case remoteControlStyleChanged(style: String, source: String)
    case aiBookRecommended(mood: String, groundedInHistory: Bool, candidatePoolSize: Int)
    case aiBookRecommendationAction(action: String, mood: String)
    case readingSessionInsightIntent(destination: ReadingSessionAnalytics.Destination, source: ReadingSessionAnalytics.Source)
    case proUpgradeIntent(source: ReadingSessionAnalytics.Source)
    case statsScopeChanged(to: String)
    case onboardingViewed(platform: String)
    case onboardingTourSkipped(page: Int)
    case onboardingImportStarted(source: String)
    case onboardingImportSucceeded(source: String)
    case onboardingImportFailed(source: String, error: String)
    case onboardingReaderOpened(source: String)
    case onboardingDismissed(step: String)
    case onboardingWatchGuideShown(availability: String)
    case onboardingWatchGuideCollapsed
    case onboardingWatchGuideDismissed(availability: String)
    case onboardingWatchGuideFallbackSelected(availability: String, fallback: String)
    case onboardingWatchActivationCompleted
    case rescueOfferShown(productID: String, referenceProductID: String, savingsPercent: Int, source: String)
    case rescueOfferAccepted(productID: String, savingsPercent: Int, source: String)
    case rescueOfferDismissed(productID: String, source: String)
    case retentionOfferShown(productID: String, kind: String, savingsPercent: Int)
    case retentionOfferAccepted(productID: String, kind: String, savingsPercent: Int)
    case manageSubscriptionOpened(source: String)
    case notificationPermissionAnswered(granted: Bool, source: String)
    case notificationOpened(kind: String)
    case readingSessionQualified(durationSeconds: Int, bookFormat: String, turnMethod: String, qualifiedSessionCount: Int, isSecondCoreAction: Bool)
    case dailyGoalReached(goalMinutes: Int, todayMinutes: Int)
    case streakExtended(streakDays: Int)
    case streakRecovered(gapDays: Int, previousStreakDays: Int)
    case quotePostcardShared(channel: String, theme: String, hasNote: Bool)

    var name: String { payload.name }
    var parameters: [String: String] { payload.parameters }

    private static func params(_ base: [String: String], _ nonEmpty: (String, String)...) -> [String: String] {
        nonEmpty.reduce(into: base) { if !$1.1.isEmpty { $0[$1.0] = $1.1 } }
    }

    private var payload: (name: String, parameters: [String: String]) {
        switch self {
        case .paywallViewed(let source):
            return ("paywall_viewed", ["source": source])
        case let .paywallDismissed(source, selectedProductID, offeringID):
            return ("paywall_dismissed", Self.params(["source": source], ("selected_product_id", selectedProductID), ("offering_id", offeringID)))
        case let .purchaseStarted(productID, source, isTrial, offeringID):
            return ("purchase_started", Self.params(["source": source, "is_trial": String(isTrial)], ("product_id", productID), ("offering_id", offeringID)))
        case let .purchaseSucceeded(productID, source, isTrial, offeringID):
            return ("purchase_succeeded", Self.params(["source": source, "is_trial": String(isTrial)], ("product_id", productID), ("offering_id", offeringID)))
        case let .purchaseFailed(error, productID, source):
            return ("purchase_failed", Self.params(["error": error, "source": source], ("product_id", productID)))
        case let .purchaseCancelled(productID, source, offeringID):
            return ("purchase_cancelled", Self.params(["source": source], ("product_id", productID), ("offering_id", offeringID)))
        case .purchasePending:
            return ("purchase_pending", [:])
        case .purchaseRestored:
            return ("purchase_restored", [:])
        case .proAccessGranted:
            return ("pro_access_granted", [:])
        case let .trialActivated(productID, source, reminderEnabled, offeringID):
            return ("trial_activated", Self.params(["source": source, "reminder_enabled": String(reminderEnabled)], ("product_id", productID), ("offering_id", offeringID)))
        case .trialExpired:
            return ("trial_expired", [:])
        case let .paywallExperimentAssigned(variant, experimentID):
            return ("paywall_experiment_assigned", ["experiment_id": experimentID, "variant": variant])
        case .welcomeSpecialOfferStarted(let durationHours):
            return ("welcome_special_offer_started", ["duration_hours": String(durationHours)])
        case .welcomeSpecialOfferExpired:
            return ("welcome_special_offer_expired", [:])
        case let .welcomeSpecialOfferShown(productID, referenceProductID, savingsPercent, source):
            return ("welcome_special_offer_shown", ["product_id": productID, "reference_product_id": referenceProductID, "savings_percent": String(savingsPercent), "source": source])
        case let .welcomeSpecialOfferAccepted(productID, savingsPercent, source):
            return ("welcome_special_offer_accepted", ["product_id": productID, "savings_percent": String(savingsPercent), "source": source])
        case let .welcomeSpecialOfferDismissed(productID, source):
            return ("welcome_special_offer_dismissed", ["product_id": productID, "source": source])
        case .whatsNewShown(let releaseID):
            return ("whats_new_shown", ["release_id": releaseID])
        case let .whatsNewRemoteModeChosen(choice, releaseID):
            return ("whats_new_remote_mode_chosen", ["choice": choice, "release_id": releaseID])
        case let .remoteControlStyleChanged(style, source):
            return ("remote_control_style_changed", ["style": style, "source": source])
        case let .aiBookRecommended(mood, groundedInHistory, candidatePoolSize):
            return ("ai_book_recommended", ["mood": mood, "grounded_in_history": String(groundedInHistory), "candidate_pool_size": String(candidatePoolSize)])
        case let .aiBookRecommendationAction(action, mood):
            return ("ai_book_recommendation_action", ["action": action, "mood": mood])
        case let .readingSessionInsightIntent(destination, source):
            return ("reading_session_insight_intent", ["destination": destination.rawValue, "source": source.rawValue])
        case .proUpgradeIntent(let source):
            return ("pro_upgrade_intent", ["source": source.rawValue])
        case .statsScopeChanged(let scope):
            return ("stats_scope_changed", ["scope": scope])
        case .onboardingViewed(let platform):
            return ("onboarding_viewed", ["platform": platform])
        case .onboardingTourSkipped(let page):
            return ("onboarding_tour_skipped", ["page": String(page)])
        case .onboardingImportStarted(let source):
            return ("onboarding_import_started", ["source": source])
        case .onboardingImportSucceeded(let source):
            return ("onboarding_import_succeeded", ["source": source])
        case let .onboardingImportFailed(source, error):
            return ("onboarding_import_failed", ["source": source, "error": error])
        case .onboardingReaderOpened(let source):
            return ("onboarding_reader_opened", ["source": source])
        case .onboardingDismissed(let step):
            return ("onboarding_dismissed", ["step": step])
        case .onboardingWatchGuideShown(let availability):
            return ("onboarding_watch_guide_shown", ["availability": availability])
        case .onboardingWatchGuideCollapsed:
            return ("onboarding_watch_guide_collapsed", [:])
        case .onboardingWatchGuideDismissed(let availability):
            return ("onboarding_watch_guide_dismissed", ["availability": availability])
        case let .onboardingWatchGuideFallbackSelected(availability, fallback):
            return ("onboarding_watch_guide_fallback_selected", ["availability": availability, "fallback": fallback])
        case .onboardingWatchActivationCompleted:
            return ("onboarding_watch_activation_completed", [:])
        case let .rescueOfferShown(productID, referenceProductID, savingsPercent, source):
            return ("rescue_offer_shown", ["product_id": productID, "reference_product_id": referenceProductID, "savings_percent": String(savingsPercent), "source": source])
        case let .rescueOfferAccepted(productID, savingsPercent, source):
            return ("rescue_offer_accepted", ["product_id": productID, "savings_percent": String(savingsPercent), "source": source])
        case let .rescueOfferDismissed(productID, source):
            return ("rescue_offer_dismissed", ["product_id": productID, "source": source])
        case let .retentionOfferShown(productID, kind, savingsPercent):
            return ("retention_offer_shown", ["product_id": productID, "kind": kind, "savings_percent": String(savingsPercent)])
        case let .retentionOfferAccepted(productID, kind, savingsPercent):
            return ("retention_offer_accepted", ["product_id": productID, "kind": kind, "savings_percent": String(savingsPercent)])
        case .manageSubscriptionOpened(let source):
            return ("manage_subscription_opened", ["source": source])
        case let .notificationPermissionAnswered(granted, source):
            return ("notification_permission_answered", ["granted": String(granted), "source": source])
        case .notificationOpened(let kind):
            return ("notification_opened", ["kind": kind])
        case let .readingSessionQualified(durationSeconds, bookFormat, turnMethod, qualifiedSessionCount, isSecondCoreAction):
            return ("reading_session_qualified", [
                "duration_seconds": String(durationSeconds), "book_format": bookFormat, "turn_method": turnMethod,
                "qualified_session_count": String(qualifiedSessionCount), "is_second_core_action": String(isSecondCoreAction),
            ])
        case let .dailyGoalReached(goalMinutes, todayMinutes):
            return ("daily_goal_reached", ["goal_minutes": String(goalMinutes), "today_minutes": String(todayMinutes)])
        case .streakExtended(let streakDays):
            return ("streak_extended", ["streak_days": String(streakDays)])
        case let .streakRecovered(gapDays, previousStreakDays):
            return ("streak_recovered", ["gap_days": String(gapDays), "previous_streak_days": String(previousStreakDays)])
        case let .quotePostcardShared(channel, theme, hasNote):
            return ("quote_postcard_shared", ["channel": channel, "theme": theme, "has_note": String(hasNote)])
        }
    }
}

final class Analytics {
    static let shared = Analytics()
    private init() {}

    func log(_ event: AnalyticsEvent) {
        let name = event.name
        let parameters = event.parameters
        var userInfo: [String: Any] = ["event_name": name]
        if !parameters.isEmpty { userInfo["parameters"] = parameters }
        NotificationCenter.default.post(name: .analyticsEventLogged, object: nil, userInfo: userInfo)
        #if DEBUG
        print("[Analytics] \(name)\(parameters.isEmpty ? "" : " \(parameters)")")
        #endif
    }
}

extension Notification.Name {
    static let analyticsEventLogged = Notification.Name("analyticsEventLogged")
}

/// Evaluates and deduplicates core-loop retention analytics events.
final class ReadingRetentionAnalyticsTracker {
    static let shared = ReadingRetentionAnalyticsTracker()
    static let minimumQualifiedSessionSeconds = ReadingStatsStore.minimumStreakDaySeconds

    private enum Keys {
        static let qualifiedSessionCount = "pagepilot.analytics.qualified_session_count"
        static let lastQualifiedDayKey = "pagepilot.analytics.last_qualified_day_key"
        static let lastStreakDays = "pagepilot.analytics.last_streak_days"
        static let lastStreakEventDayKey = "pagepilot.analytics.last_streak_event_day_key"
        static let lastGoalReachedDayKey = "pagepilot.analytics.last_goal_reached_day_key"
    }

    private let defaults: UserDefaults
    private let calendar: Calendar
    private let lock = NSLock()

    init(
        defaults: UserDefaults = .standard,
        calendar: Calendar = {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .autoupdatingCurrent
            return cal
        }()
    ) {
        self.defaults = defaults
        self.calendar = calendar
    }

    @discardableResult
    func evaluateFinishedSession(
        sessionDurationSeconds: Int,
        bookFormat: String,
        turnMethod: String,
        todaySeconds: Int,
        goalMinutes: Int,
        currentStreakDays: Int,
        now: Date = Date()
    ) -> [AnalyticsEvent] {
        lock.lock()
        defer { lock.unlock() }

        var events: [AnalyticsEvent] = []
        let todayKey = dayKey(for: now)

        if sessionDurationSeconds >= Self.minimumQualifiedSessionSeconds {
            let newCount = defaults.integer(forKey: Keys.qualifiedSessionCount) + 1
            defaults.set(newCount, forKey: Keys.qualifiedSessionCount)
            events.append(.readingSessionQualified(
                durationSeconds: sessionDurationSeconds, bookFormat: bookFormat, turnMethod: turnMethod,
                qualifiedSessionCount: newCount, isSecondCoreAction: newCount == 2
            ))
        }

        if todaySeconds >= ReadingStatsStore.minimumStreakDaySeconds,
           defaults.string(forKey: Keys.lastStreakEventDayKey) != todayKey {
            let previousStreak = defaults.integer(forKey: Keys.lastStreakDays)
            let effectiveStreak = max(1, currentStreakDays)
            if let previousDayKey = defaults.string(forKey: Keys.lastQualifiedDayKey),
               let daysBetween = calendarDaysBetween(fromKey: previousDayKey, toKey: todayKey),
               daysBetween >= 2 {
                events.append(.streakRecovered(gapDays: daysBetween - 1, previousStreakDays: max(1, previousStreak)))
            }
            events.append(.streakExtended(streakDays: effectiveStreak))
            defaults.set(todayKey, forKey: Keys.lastStreakEventDayKey)
            defaults.set(todayKey, forKey: Keys.lastQualifiedDayKey)
            defaults.set(effectiveStreak, forKey: Keys.lastStreakDays)
        }

        if ReadingGoalPolicy.goalReached(todaySeconds: todaySeconds, goalMinutes: goalMinutes),
           defaults.string(forKey: Keys.lastGoalReachedDayKey) != todayKey {
            defaults.set(todayKey, forKey: Keys.lastGoalReachedDayKey)
            events.append(.dailyGoalReached(goalMinutes: goalMinutes, todayMinutes: todaySeconds / 60))
        }
        return events
    }

    func recordFinishedSession(
        sessionDurationSeconds: Int,
        bookFormat: String,
        turnMethod: String,
        todaySeconds: Int,
        goalMinutes: Int,
        currentStreakDays: Int,
        now: Date = Date()
    ) {
        let events = evaluateFinishedSession(
            sessionDurationSeconds: sessionDurationSeconds, bookFormat: bookFormat, turnMethod: turnMethod,
            todaySeconds: todaySeconds, goalMinutes: goalMinutes, currentStreakDays: currentStreakDays, now: now
        )
        events.forEach(Analytics.shared.log)
    }

    private func dayKey(for date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    private func date(fromKey key: String) -> Date? {
        let p = key.split(separator: "-")
        guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: m, day: d))
    }

    private func calendarDaysBetween(fromKey: String, toKey: String) -> Int? {
        guard let fromDate = date(fromKey: fromKey), let toDate = date(fromKey: toKey) else { return nil }
        return calendar.dateComponents([.day], from: fromDate, to: toDate).day
    }
}
