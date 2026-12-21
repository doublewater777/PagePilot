import Foundation

enum ReadingGoalPolicy {
    static func goalReached(todaySeconds: Int, goalMinutes: Int) -> Bool {
        goalMinutes > 0 && todaySeconds >= goalMinutes * 60
    }
}

enum ReadingGoalCelebration {
    private static let dateKey = "reading_goal_celebrated_date"

    static func alreadyCelebratedToday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        UserDefaults.standard.string(forKey: dateKey) == dayKey(now, calendar: calendar)
    }

    static func markCelebratedToday(now: Date = Date(), calendar: Calendar = .current) {
        UserDefaults.standard.set(dayKey(now, calendar: calendar), forKey: dateKey)
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
