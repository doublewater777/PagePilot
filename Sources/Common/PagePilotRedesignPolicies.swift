//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import ReadiumNavigator
import SwiftUI
import UIKit

// MARK: - Curated 4-Preset Tactile Paper Themes

enum ReaderPaperPreset: String, CaseIterable, Identifiable {
    case morningPaper, sepia, eink, midnightInk

    var id: String { rawValue }
    var isDark: Bool { self == .midnightInk }
    var swiftUIBackground: SwiftUI.Color { SwiftUI.Color(uiColor: uiBackgroundColor) }
    var swiftUITextColor: SwiftUI.Color { SwiftUI.Color(uiColor: uiTextColor) }

    var localizedTitle: String {
        switch self {
        case .morningPaper: return NSLocalizedString("reader_preset_morning_paper", comment: "")
        case .sepia: return NSLocalizedString("reader_preset_sepia", comment: "")
        case .eink: return NSLocalizedString("reader_preset_eink", comment: "")
        case .midnightInk: return NSLocalizedString("reader_preset_midnight_ink", comment: "")
        }
    }

    var iconName: String {
        switch self {
        case .morningPaper: return "sun.max"
        case .sepia: return "book.pages"
        case .eink: return "doc.plaintext"
        case .midnightInk: return "moon.stars.fill"
        }
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    var uiBackgroundColor: UIColor {
        switch self {
        case .morningPaper: return Self.rgb(251, 246, 234)
        case .sepia: return AppColors.readerSepiaBackground
        case .eink: return Self.rgb(241, 241, 238)
        case .midnightInk: return Self.rgb(19, 20, 23)
        }
    }

    var uiTextColor: UIColor {
        switch self {
        case .morningPaper: return Self.rgb(42, 36, 28)
        case .sepia: return AppColors.readerSepiaText
        case .eink: return Self.rgb(14, 14, 14)
        case .midnightInk: return Self.rgb(222, 220, 213)
        }
    }

    var readiumTheme: ReadiumNavigator.Theme {
        switch self {
        case .morningPaper, .eink: return .light
        case .sepia: return .sepia
        case .midnightInk: return .dark
        }
    }

    func apply(to preferences: inout EPUBPreferences) {
        preferences.theme = readiumTheme
        preferences.backgroundColor = ReadiumNavigator.Color(color: swiftUIBackground)
        preferences.textColor = ReadiumNavigator.Color(color: swiftUITextColor)
    }

    func apply(
        theme: AnyEnumPreference<ReadiumNavigator.Theme>,
        backgroundColor: AnyPreference<ReadiumNavigator.Color>,
        textColor: AnyPreference<ReadiumNavigator.Color>
    ) {
        theme.set(readiumTheme)
        backgroundColor.set(ReadiumNavigator.Color(color: swiftUIBackground))
        textColor.set(ReadiumNavigator.Color(color: swiftUITextColor))
    }

    func next() -> ReaderPaperPreset {
        let all = Self.allCases
        return all.firstIndex(of: self).map { all[($0 + 1) % all.count] } ?? .morningPaper
    }

    static func matching(preferences: EPUBPreferences?, systemStyle: UIUserInterfaceStyle) -> ReaderPaperPreset? {
        if let customBg = preferences?.backgroundColor?.color {
            let candidate = UIColor(customBg)
            if let match = allCases.first(where: { $0.uiBackgroundColor.isClose(to: candidate) }) { return match }
            return Self.rgb(250, 249, 246).isClose(to: candidate) ? .morningPaper : nil
        }
        switch preferences?.theme {
        case .sepia: return .sepia
        case .dark: return .midnightInk
        case .light: return nil
        case nil: return systemStyle == .dark ? .midnightInk : .morningPaper
        }
    }
}

private extension UIColor {
    func isClose(to other: UIColor) -> Bool {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return false }
        return abs(r1 - r2) < 0.02 && abs(g1 - g2) < 0.02 && abs(b1 - b2) < 0.02
    }
}

extension EPUBPreferences {
    func withPaper(for style: UIUserInterfaceStyle) -> EPUBPreferences {
        guard backgroundColor == nil,
              let paper = ReaderPaperPreset.matching(preferences: self, systemStyle: style) else { return self }
        var preferences = self
        paper.apply(to: &preferences)
        preferences.textColor = textColor ?? preferences.textColor
        return preferences
    }
}

// MARK: - Hands-Free Bedside, Launch, & Remaining Time Policies

struct HandsFreeReadingState: Equatable {
    private(set) var isEnabled: Bool = false

    var shouldKeepScreenAwake: Bool { isEnabled }
    var blocksCanvasTouch: Bool { isEnabled }
    var allowsWatchPageTurn: Bool { true }
    var allowsVolumeKeyPageTurn: Bool { true }

    mutating func enable() { isEnabled = true }
    mutating func disable() { isEnabled = false }

    @discardableResult
    mutating func toggle() -> Bool {
        isEnabled.toggle()
        return isEnabled
    }
}

enum LaunchToReaderPolicy {
    static func shouldAutoOpenLastReadBook(
        hasSeenOnboarding: Bool,
        launchDirectlyEnabled: Bool,
        hasIncomingURL: Bool,
        hasDebugTabOverride: Bool,
        alreadyConsumedThisLaunch: Bool,
        hasPendingIntent: Bool = false
    ) -> Bool {
        hasSeenOnboarding && launchDirectlyEnabled && !hasIncomingURL
            && !hasDebugTabOverride && !alreadyConsumedThisLaunch && !hasPendingIntent
    }
}

enum ReadingTimeEstimator {
    static let defaultSecondsPerPosition: Double = 45

    static func remainingMinutes(
        currentPosition: Int,
        targetEndPosition: Int,
        secondsPerPosition: Double = defaultSecondsPerPosition
    ) -> Int? {
        guard targetEndPosition >= currentPosition, currentPosition > 0, secondsPerPosition > 0 else { return nil }
        let minutes = Int(ceil(Double(max(1, targetEndPosition - currentPosition + 1)) * secondsPerPosition / 60.0))
        return max(1, min(999, minutes))
    }

    static func localizedRemainingText(minutes: Int) -> String {
        if minutes >= 60 {
            let (hours, rem) = (minutes / 60, minutes % 60)
            return rem == 0
                ? String(format: NSLocalizedString("reader_remaining_hours_format", comment: ""), hours)
                : String(format: NSLocalizedString("reader_remaining_hours_minutes_format", comment: ""), hours, rem)
        }
        return String(format: NSLocalizedString("reader_remaining_minutes_format", comment: ""), max(1, minutes))
    }
}
