//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

enum TourControl: String, CaseIterable {
    case watch, phone, volume, clicker

    static func options(for platform: OnboardingFlow.Platform) -> [TourControl] {
        if platform == .iPhone { return allCases }
        // The Mac keeps its volume keys to itself.
        return PagePilotReaderHost.isMac ? [.watch, .clicker, .phone] : [.watch, .clicker, .volume, .phone]
    }

    func hint(for platform: OnboardingFlow.Platform) -> String {
        if platform == .iPad {
            if self == .watch { return "tour_tablet_watch" }
            if self == .phone { return "tour_tablet_phone" }
        }
        return "tour_method_" + rawValue
    }

    func proNote(for platform: OnboardingFlow.Platform) -> String? {
        switch self {
        case .phone: return "phone_control_pro_banner"
        case .watch where platform == .iPad: return "tour_watch_pro_note"
        default: return nil
        }
    }

    func painting(for platform: OnboardingFlow.Platform) -> String {
        "TourTurn" + rawValue.capitalized + (platform == .iPad && self != .phone ? "Pad" : "")
    }

    var icon: String {
        switch self {
        case .phone: return "iphone"
        case .watch: return "applewatch"
        case .volume: return "speaker.wave.2"
        case .clicker: return "keyboard"
        }
    }

    var shortLabelKey: String {
        "tour_control_label_" + rawValue
    }
}

/// Round buttons for the ways to turn a page. The tour and the page turn tab both use it.
struct TourControlPicker: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let platform: OnboardingFlow.Platform
    @Binding var control: TourControl

    var body: some View {
        let options = TourControl.options(for: platform)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(options, id: \.self) { option in
                        button(option, multiLine: true)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(options, id: \.self) { option in
                        button(option, multiLine: false)
                    }
                }
            }
        }
        .frame(maxWidth: 420)
    }

    private func button(_ option: TourControl, multiLine: Bool) -> some View {
        let isSelected = control == option
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { control = option }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: option.icon)
                    .font(.title3.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(isSelected ? .white : AppColors.primaryText)
                    .background(isSelected ? AppColors.actionFill : AppColors.cardBackground, in: Circle())
                    .overlay(
                        Circle()
                            .stroke(Color.primary.opacity(isSelected ? 0 : 0.08), lineWidth: 0.75)
                    )
                Text(LocalizedStringKey(option.shortLabelKey))
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? AppColors.accentBlue : .primary.opacity(0.62))
                    // Four labels in a row stop growing early, like those of a tab bar.
                    .dynamicTypeSize(...(multiLine ? DynamicTypeSize.accessibility5 : .xLarge))
                    .lineLimit(multiLine ? 2 : 1)
                    .minimumScaleFactor(0.7)
                    .allowsTightening(true)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(option.shortLabelKey)))
        .accessibilityHint(Text(LocalizedStringKey(option.hint(for: platform))))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.tourControl." + option.rawValue)
    }
}

/// The painting of one tour page.
struct OnboardingStage: View {
    let page: Int
    let control: TourControl
    let platform: OnboardingFlow.Platform
    let layout: PaintedLayout

    var body: some View {
        let tall = layout.size.height / layout.size.width >= 1.6
        let focus = UnitPoint(x: layout.isWide ? 0.46 : (tall ? 0.44 : 0.5), y: page == 2 ? 0.5 : 0.6)
        ZStack {
            switch page {
            case 0:
                Painting(name: platform == .iPad ? "TourBedPad" : "TourBed", focus: focus)
            case 1:
                // Two half-transparent paintings would let the paper shine through. Adding them up does not.
                Painting(name: control.painting(for: platform), focus: focus)
                    .id(control)
                    .transition(.opacity)
                    .blendMode(.plusLighter)
            default:
                Painting(name: "TourDays", focus: focus)
            }
        }
        .compositingGroup()
        .paintedEdges(layout)
        .accessibilityHidden(true)
    }
}
