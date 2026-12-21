//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PagePilotReadingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingLiveActivityAttributes.self) { context in
            ReadingLiveActivityContent(context: context)
                .activityBackgroundTint(ReadingLiveActivityPalette.surface)
                .activitySystemActionForegroundColor(.white.opacity(0.85))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ReadingProgressRing(
                        progression: context.state.progression,
                        size: 40,
                        lineWidth: 3.5,
                        fontSize: 11,
                        dimmed: false
                    )
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(context.state.title)
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(ReadingLiveActivityCopy.readingNow)
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(ReadingLiveActivityPalette.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "book.closed")
                    .font(.caption)
                    .foregroundStyle(ReadingLiveActivityPalette.accentRing)
            } compactTrailing: {
                Text(percentText(context.state.progression))
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.92))
            } minimal: {
                ReadingProgressRing(
                    progression: context.state.progression,
                    size: 20,
                    lineWidth: 2.2,
                    fontSize: 0,
                    dimmed: false
                )
            }
            .keylineTint(ReadingLiveActivityPalette.accentRing)
        }
        .pagePilotSupplementalActivityFamilies()
    }
}

private extension ActivityConfiguration {
    func pagePilotSupplementalActivityFamilies() -> some WidgetConfiguration {
        if #available(iOSApplicationExtension 18.0, *) { return supplementalActivityFamilies([.small]) }
        return self
    }
}

// MARK: - Design Tokens (Direction 2: Minimal Progress Ring)

private enum ReadingLiveActivityPalette {
    static let surface = Color(red: 0.055, green: 0.063, blue: 0.082)
    static let accentRing = Color(red: 0.431, green: 0.573, blue: 0.769)
    static let secondaryText = Color(red: 0.52, green: 0.55, blue: 0.61)
}

private enum ReadingLiveActivityCopy {
    private static var languageCode: String {
        Locale.preferredLanguages.first?.lowercased() ?? "en"
    }

    static var tapToTurnPages: String {
        let lang = languageCode
        if lang.hasPrefix("zh") { return "轻点打开翻页" }
        if lang.hasPrefix("es") { return "Toca para pasar página" }
        if lang.hasPrefix("fr") { return "Toucher pour tourner" }
        if lang.hasPrefix("de") { return "Tippen zum Blättern" }
        return "Tap to turn pages"
    }

    static var readingNow: String {
        let lang = languageCode
        if lang.hasPrefix("zh") { return "正在阅读 · PagePilot" }
        if lang.hasPrefix("es") { return "Leyendo · PagePilot" }
        if lang.hasPrefix("fr") { return "En lecture · PagePilot" }
        if lang.hasPrefix("de") { return "Liest gerade · PagePilot" }
        return "Reading · PagePilot"
    }
}

// MARK: - Views

private struct ReadingLiveActivityContent: View {
    let context: ActivityViewContext<ReadingLiveActivityAttributes>

    var body: some View {
        if #available(iOSApplicationExtension 18.0, *) {
            ReadingLiveActivityAdaptiveContent(context: context)
        } else {
            ReadingLiveActivityMediumView(context: context)
        }
    }
}

@available(iOSApplicationExtension 18.0, *)
private struct ReadingLiveActivityAdaptiveContent: View {
    @Environment(\.activityFamily) private var activityFamily
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    let context: ActivityViewContext<ReadingLiveActivityAttributes>

    var body: some View {
        switch activityFamily {
        case .small:
            // Apple Watch Smart Stack — Direction 2: Minimal Progress Ring
            HStack(alignment: .center, spacing: 11) {
                ReadingProgressRing(
                    progression: context.state.progression,
                    size: 40,
                    lineWidth: 3.4,
                    fontSize: 11,
                    dimmed: isLuminanceReduced
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(context.state.title)
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.55 : 0.96))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 3) {
                        Text(ReadingLiveActivityCopy.tapToTurnPages)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(ReadingLiveActivityPalette.secondaryText.opacity(isLuminanceReduced ? 0.55 : 1.0))
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        case .medium:
            ReadingLiveActivityMediumView(context: context)
        @unknown default:
            ReadingLiveActivityMediumView(context: context)
        }
    }
}

private struct ReadingLiveActivityMediumView: View {
    let context: ActivityViewContext<ReadingLiveActivityAttributes>

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ReadingProgressRing(
                progression: context.state.progression,
                size: 44,
                lineWidth: 3.8,
                fontSize: 12,
                dimmed: false
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(context.state.title)
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(ReadingLiveActivityCopy.readingNow)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(ReadingLiveActivityPalette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ReadingLiveActivityPalette.secondaryText.opacity(0.75))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}

private struct ReadingProgressRing: View {
    let progression: Double
    let size: CGFloat
    let lineWidth: CGFloat
    let fontSize: CGFloat
    let dimmed: Bool

    private var value: Double { clamped(progression) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(dimmed ? 0.10 : 0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(value, 0.02))
                .stroke(
                    ReadingLiveActivityPalette.accentRing.opacity(dimmed ? 0.48 : 1.0),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            if fontSize > 0 {
                Text(percentText(value))
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(dimmed ? 0.55 : 0.94))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .padding(.horizontal, 3)
            }
        }
        .frame(width: size, height: size)
    }
}

private func clamped(_ value: Double) -> Double { min(max(value, 0.0), 1.0) }
private func percentText(_ value: Double) -> String { String(format: "%.0f%%", clamped(value) * 100) }
