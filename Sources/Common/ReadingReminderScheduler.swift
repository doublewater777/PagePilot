import Foundation
import UserNotifications

/// Pure decision logic for the reading reminder, testable without
/// `UNUserNotificationCenter`.
enum ReadingReminderPolicy {
    /// Stable identifier for the scheduled reminder request.
    static let identifier = "pagepilot.reading.reminder"

    /// The daily repeating trigger components for the given time.
    static func triggerComponents(hour: Int, minute: Int) -> DateComponents {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        return components
    }
}

/// Pure decision logic for scheduling a local notification shortly before a
/// free trial ends, keeping users confident they will never be surprised by renewal.
enum TrialEndingReminderPolicy {
    static let identifier = "pagepilot.trial.ending.reminder"

    /// Approximates trial length in whole days for advance reminder scheduling.
    static func totalDays(for period: PaywallTrialPeriod) -> Int {
        switch period.unit {
        case .day: return period.totalValue
        case .week: return period.totalValue * 7
        case .month: return period.totalValue * 30
        case .year: return period.totalValue * 365
        }
    }

    /// Days before trial expiration to fire the reminder (2 days for >=4-day trials, 1 day otherwise).
    static func leadDays(for period: PaywallTrialPeriod) -> Int {
        let days = totalDays(for: period)
        return days >= 4 ? 2 : 1
    }

    /// 1-based day index on which the reminder fires (e.g. Day 5 for a 7-day / 1-week trial).
    static func reminderDayNumber(for period: PaywallTrialPeriod) -> Int {
        let days = totalDays(for: period)
        return max(1, days - leadDays(for: period))
    }

    /// Computes the morning fire date (10:00 local) `leadDays` before trial expiry.
    static func fireDate(
        for period: PaywallTrialPeriod,
        from startDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        let days = totalDays(for: period)
        guard days >= 2 else { return nil }
        let offsetDays = max(1, days - leadDays(for: period))
        guard let targetDay = calendar.date(byAdding: .day, value: offsetDays, to: startDate) else {
            return nil
        }
        var components = calendar.dateComponents([.year, .month, .day], from: targetDay)
        components.hour = 10
        components.minute = 0
        return calendar.date(from: components) ?? targetDay
    }
}

/// Schedules and cancels the daily reading-reminder local notification.
///
/// The testable logic lives in `ReadingReminderPolicy`; this type only owns the
/// `UNUserNotificationCenter` I/O.
final class ReadingReminderScheduler {
    static let shared = ReadingReminderScheduler()

    private init() {}

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    /// Requests notification authorization. Returns whether the user granted it.
    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    /// Requests authorization on launch, but only when the reminder is enabled
    /// AND the status is still `notDetermined`. Already-authorized or
    /// already-denied states are left alone so we never re-prompt. Without
    /// this, a fresh install defaults the reminder to on yet never prompts,
    /// so the scheduled notification silently fails.
    func requestAuthorizationIfNeededOnLaunch() async {
        guard ReadingPreferences.reminderEnabled else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .notDetermined else { return }
        _ = await requestAuthorization()
    }

    /// Reschedules the daily reminder from `ReadingPreferences`, or cancels it when
    /// disabled. Safe to call on every launch and on every setting change.
    func reschedule() async {
        guard ReadingPreferences.reminderEnabled else {
            cancelAll()
            return
        }

        cancelAll()

        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("reminder_title", comment: "")
        content.body = NSLocalizedString("reminder_body", comment: "")
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(
            dateMatching: ReadingReminderPolicy.triggerComponents(
                hour: ReadingPreferences.reminderHour,
                minute: ReadingPreferences.reminderMinute
            ),
            repeats: true
        )
        let request = UNNotificationRequest(
            identifier: ReadingReminderPolicy.identifier,
            content: content,
            trigger: trigger
        )
        try? await center.add(request)
    }

    func cancelAll() {
        center.removePendingNotificationRequests(withIdentifiers: [ReadingReminderPolicy.identifier])
    }

    /// Schedules a one-shot local reminder before the user's free trial renews.
    /// Returns whether the reminder request was scheduled.
    @discardableResult
    func scheduleTrialEndingReminder(
        trialPeriod: PaywallTrialPeriod,
        startDate: Date = Date()
    ) async -> Bool {
        guard let fireDate = TrialEndingReminderPolicy.fireDate(for: trialPeriod, from: startDate) else {
            return false
        }

        let settings = await center.notificationSettings()
        let authorized: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorized = true
        case .notDetermined:
            authorized = await requestAuthorization()
        case .denied:
            authorized = false
        @unknown default:
            authorized = false
        }
        guard authorized else { return false }

        cancelTrialEndingReminder()

        let leadDays = TrialEndingReminderPolicy.leadDays(for: trialPeriod)
        let content = UNMutableNotificationContent()
        content.title = String(
            format: NSLocalizedString("paywall_trial_reminder_notif_title", comment: ""),
            leadDays
        )
        content.body = NSLocalizedString("paywall_trial_reminder_notif_body", comment: "")
        content.sound = .default

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(
            identifier: TrialEndingReminderPolicy.identifier,
            content: content,
            trigger: trigger
        )
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    func cancelTrialEndingReminder() {
        center.removePendingNotificationRequests(withIdentifiers: [TrialEndingReminderPolicy.identifier])
    }
}
