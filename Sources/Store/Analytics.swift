//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

enum ReadingSessionAnalytics {
    enum Destination: String {
        case history
        case prediction
    }

    enum Source: String {
        case sessionSummary = "reading_session_summary"
        case readingHistoryPreview = "reading_history_preview"
        case readingPredictionPreview = "reading_prediction_preview"
    }
}

/// Lightweight analytics wrapper for tracking Pro and onboarding funnels.
/// Uses NotificationCenter so multiple observers can subscribe.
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
    case readingSessionInsightIntent(
        destination: ReadingSessionAnalytics.Destination,
        source: ReadingSessionAnalytics.Source
    )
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
    case readingSessionQualified(
        durationSeconds: Int,
        bookFormat: String,
        turnMethod: String,
        qualifiedSessionCount: Int,
        isSecondCoreAction: Bool
    )
    case dailyGoalReached(goalMinutes: Int, todayMinutes: Int)
    case streakExtended(streakDays: Int)
    case streakRecovered(gapDays: Int, previousStreakDays: Int)
    case quotePostcardShared(channel: String, theme: String, hasNote: Bool)

    var name: String {
        switch self {
        case .paywallViewed: return "paywall_viewed"
        case .paywallDismissed: return "paywall_dismissed"
        case .purchaseStarted: return "purchase_started"
        case .purchaseSucceeded: return "purchase_succeeded"
        case .purchaseFailed: return "purchase_failed"
        case .purchaseCancelled: return "purchase_cancelled"
        case .purchasePending: return "purchase_pending"
        case .purchaseRestored: return "purchase_restored"
        case .proAccessGranted: return "pro_access_granted"
        case .trialActivated: return "trial_activated"
        case .trialExpired: return "trial_expired"
        case .readingSessionInsightIntent: return "reading_session_insight_intent"
        case .proUpgradeIntent: return "pro_upgrade_intent"
        case .statsScopeChanged: return "stats_scope_changed"
        case .onboardingViewed: return "onboarding_viewed"
        case .onboardingTourSkipped: return "onboarding_tour_skipped"
        case .onboardingImportStarted: return "onboarding_import_started"
        case .onboardingImportSucceeded: return "onboarding_import_succeeded"
        case .onboardingImportFailed: return "onboarding_import_failed"
        case .onboardingReaderOpened: return "onboarding_reader_opened"
        case .onboardingDismissed: return "onboarding_dismissed"
        case .onboardingWatchGuideShown: return "onboarding_watch_guide_shown"
        case .onboardingWatchGuideCollapsed: return "onboarding_watch_guide_collapsed"
        case .onboardingWatchGuideDismissed: return "onboarding_watch_guide_dismissed"
        case .onboardingWatchGuideFallbackSelected: return "onboarding_watch_guide_fallback_selected"
        case .onboardingWatchActivationCompleted: return "onboarding_watch_activation_completed"
        case .rescueOfferShown: return "rescue_offer_shown"
        case .rescueOfferAccepted: return "rescue_offer_accepted"
        case .rescueOfferDismissed: return "rescue_offer_dismissed"
        case .retentionOfferShown: return "retention_offer_shown"
        case .retentionOfferAccepted: return "retention_offer_accepted"
        case .manageSubscriptionOpened: return "manage_subscription_opened"
        case .notificationPermissionAnswered: return "notification_permission_answered"
        case .notificationOpened: return "notification_opened"
        case .readingSessionQualified: return "reading_session_qualified"
        case .dailyGoalReached: return "daily_goal_reached"
        case .streakExtended: return "streak_extended"
        case .streakRecovered: return "streak_recovered"
        case .quotePostcardShared: return "quote_postcard_shared"
        }
    }

    var parameters: [String: String] {
        switch self {
        case .paywallViewed(let source):
            return ["source": source]
        case let .paywallDismissed(source, selectedProductID, offeringID):
            var params = ["source": source]
            if !selectedProductID.isEmpty {
                params["selected_product_id"] = selectedProductID
            }
            if !offeringID.isEmpty {
                params["offering_id"] = offeringID
            }
            return params
        case let .purchaseStarted(productID, source, isTrial, offeringID),
             let .purchaseSucceeded(productID, source, isTrial, offeringID):
            var params = [
                "source": source,
                "is_trial": isTrial ? "true" : "false",
            ]
            if !productID.isEmpty {
                params["product_id"] = productID
            }
            if !offeringID.isEmpty {
                params["offering_id"] = offeringID
            }
            return params
        case let .purchaseFailed(error, productID, source):
            var params = [
                "error": error,
                "source": source,
            ]
            if !productID.isEmpty {
                params["product_id"] = productID
            }
            return params
        case let .purchaseCancelled(productID, source, offeringID):
            var params = ["source": source]
            if !productID.isEmpty {
                params["product_id"] = productID
            }
            if !offeringID.isEmpty {
                params["offering_id"] = offeringID
            }
            return params
        case let .trialActivated(productID, source, reminderEnabled, offeringID):
            var params = [
                "source": source,
                "reminder_enabled": reminderEnabled ? "true" : "false",
            ]
            if !productID.isEmpty {
                params["product_id"] = productID
            }
            if !offeringID.isEmpty {
                params["offering_id"] = offeringID
            }
            return params
        case let .readingSessionInsightIntent(destination, source):
            return [
                "destination": destination.rawValue,
                "source": source.rawValue,
            ]
        case .proUpgradeIntent(let source):
            return ["source": source.rawValue]
        case .statsScopeChanged(let scope):
            return ["scope": scope]
        case .onboardingViewed(let platform):
            return ["platform": platform]
        case .onboardingTourSkipped(let page):
            return ["page": String(page)]
        case .onboardingImportStarted(let source),
             .onboardingImportSucceeded(let source):
            return ["source": source]
        case let .onboardingImportFailed(source, error):
            return ["source": source, "error": error]
        case .onboardingReaderOpened(let source):
            return ["source": source]
        case .onboardingDismissed(let step):
            return ["step": step]
        case .onboardingWatchGuideShown(let availability),
             .onboardingWatchGuideDismissed(let availability):
            return ["availability": availability]
        case let .onboardingWatchGuideFallbackSelected(availability, fallback):
            return ["availability": availability, "fallback": fallback]
        case let .rescueOfferShown(productID, referenceProductID, savingsPercent, source):
            return [
                "product_id": productID,
                "reference_product_id": referenceProductID,
                "savings_percent": String(savingsPercent),
                "source": source,
            ]
        case let .rescueOfferAccepted(productID, savingsPercent, source):
            return [
                "product_id": productID,
                "savings_percent": String(savingsPercent),
                "source": source,
            ]
        case let .rescueOfferDismissed(productID, source):
            return ["product_id": productID, "source": source]
        case let .retentionOfferShown(productID, kind, savingsPercent),
             let .retentionOfferAccepted(productID, kind, savingsPercent):
            return [
                "product_id": productID,
                "kind": kind,
                "savings_percent": String(savingsPercent),
            ]
        case .manageSubscriptionOpened(let source):
            return ["source": source]
        case let .notificationPermissionAnswered(granted, source):
            return ["granted": granted ? "true" : "false", "source": source]
        case .notificationOpened(let kind):
            return ["kind": kind]
        case let .readingSessionQualified(durationSeconds, bookFormat, turnMethod, qualifiedSessionCount, isSecondCoreAction):
            return [
                "duration_seconds": String(durationSeconds),
                "book_format": bookFormat,
                "turn_method": turnMethod,
                "qualified_session_count": String(qualifiedSessionCount),
                "is_second_core_action": isSecondCoreAction ? "true" : "false",
            ]
        case let .dailyGoalReached(goalMinutes, todayMinutes):
            return [
                "goal_minutes": String(goalMinutes),
                "today_minutes": String(todayMinutes),
            ]
        case let .streakExtended(streakDays):
            return ["streak_days": String(streakDays)]
        case let .streakRecovered(gapDays, previousStreakDays):
            return [
                "gap_days": String(gapDays),
                "previous_streak_days": String(previousStreakDays),
            ]
        case let .quotePostcardShared(channel, theme, hasNote):
            return [
                "channel": channel,
                "theme": theme,
                "has_note": hasNote ? "true" : "false",
            ]
        default:
            return [:]
        }
    }
}

final class Analytics {
    static let shared = Analytics()

    private init() {}

    /// Logs an analytics event via NotificationCenter for any subscriber to consume.
    func log(_ event: AnalyticsEvent) {
        var userInfo: [String: Any] = ["event_name": event.name]
        if !event.parameters.isEmpty {
            userInfo["parameters"] = event.parameters
        }
        NotificationCenter.default.post(name: .analyticsEventLogged, object: nil, userInfo: userInfo)

        // Also print to console for development/debugging
        #if DEBUG
        let params = event.parameters.isEmpty ? "" : " \(event.parameters)"
        print("[Analytics] \(event.name)\(params)")
        #endif
    }
}

extension Notification.Name {
    static let analyticsEventLogged = Notification.Name("analyticsEventLogged")
}

/// Evaluates and deduplicates core-loop retention analytics events
/// (`reading_session_qualified`, `daily_goal_reached`, `streak_extended`,
/// `streak_recovered`) so PostHog cohorts measure real reading value rather
/// than vanity app opens.
final class ReadingRetentionAnalyticsTracker {
    static let shared = ReadingRetentionAnalyticsTracker()

    /// Minimum active reading duration (in seconds) for a session to count as a
    /// qualified core-loop value event.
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

    /// Evaluates a finished reading session against today's committed stats,
    /// updates persistent milestone cursors, and returns the exact events to emit.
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
            events.append(
                .readingSessionQualified(
                    durationSeconds: sessionDurationSeconds,
                    bookFormat: bookFormat,
                    turnMethod: turnMethod,
                    qualifiedSessionCount: newCount,
                    isSecondCoreAction: newCount == 2
                )
            )
        }

        if todaySeconds >= ReadingStatsStore.minimumStreakDaySeconds,
           defaults.string(forKey: Keys.lastStreakEventDayKey) != todayKey {
            let previousDayKey = defaults.string(forKey: Keys.lastQualifiedDayKey)
            let previousStreak = defaults.integer(forKey: Keys.lastStreakDays)
            let effectiveStreak = max(1, currentStreakDays)

            if let previousDayKey,
               let daysBetween = calendarDaysBetween(fromKey: previousDayKey, toKey: todayKey),
               daysBetween >= 2 {
                let missedDays = daysBetween - 1
                events.append(
                    .streakRecovered(
                        gapDays: missedDays,
                        previousStreakDays: max(1, previousStreak)
                    )
                )
            }

            events.append(.streakExtended(streakDays: effectiveStreak))
            defaults.set(todayKey, forKey: Keys.lastStreakEventDayKey)
            defaults.set(todayKey, forKey: Keys.lastQualifiedDayKey)
            defaults.set(effectiveStreak, forKey: Keys.lastStreakDays)
        }

        if ReadingGoalPolicy.goalReached(todaySeconds: todaySeconds, goalMinutes: goalMinutes),
           defaults.string(forKey: Keys.lastGoalReachedDayKey) != todayKey {
            defaults.set(todayKey, forKey: Keys.lastGoalReachedDayKey)
            events.append(
                .dailyGoalReached(
                    goalMinutes: goalMinutes,
                    todayMinutes: todaySeconds / 60
                )
            )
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
            sessionDurationSeconds: sessionDurationSeconds,
            bookFormat: bookFormat,
            turnMethod: turnMethod,
            todaySeconds: todaySeconds,
            goalMinutes: goalMinutes,
            currentStreakDays: currentStreakDays,
            now: now
        )
        for event in events {
            Analytics.shared.log(event)
        }
    }

    private func dayKey(for date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    private func date(fromKey key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else {
            return nil
        }
        return calendar.date(from: DateComponents(year: y, month: m, day: d))
    }

    private func calendarDaysBetween(fromKey: String, toKey: String) -> Int? {
        guard let fromDate = date(fromKey: fromKey),
              let toDate = date(fromKey: toKey) else {
            return nil
        }
        return calendar.dateComponents([.day], from: fromDate, to: toDate).day
    }
}
