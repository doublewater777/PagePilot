//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Volume Key Page Turn settings — unified Apple HIG elevated card layout.
struct VolumeKeySettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey) private var volumeKeyEnabled = false
    @AppStorage(VolumeKeyService.volumeKeyMappingKey) private var volumeKeyMapping = VolumeKeyService.defaultVolumeKeyMapping.rawValue
    @AppStorage(VolumeKeyService.headphonePlaybackKey) private var allowHeadphonePlayback = false
    @AppStorage(Self.educationSeenKey) private var educationSeen = false
    @State private var showEducation = false

    static let educationSeenKey = "volume_key_education_seen"

    var body: some View {
        MeCardScrollPage(titleKey: "settings_volume_key_turn_page") {
            volumeDiagramCard
            toggleCard
            if volumeKeyEnabled {
                mappingCard.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: volumeKeyEnabled)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: volumeKeyMapping)
        .sheet(isPresented: $showEducation) {
            VolumeKeyEducationView {
                educationSeen = true
                volumeKeyEnabled = true
                showEducation = false
                meImpact()
            }
        }
    }

    private var volumeDiagramCard: some View {
        VStack(spacing: 14) {
            VolumeKeyPhoneDiagram(
                mapping: currentMapping,
                isActive: volumeKeyEnabled
            )
            HStack(spacing: 8) {
                behaviorPill(icon: "book.fill", text: meL10n("vol_pill_reading"), tint: AppColors.accentBlue)
                behaviorPill(icon: "speaker.wave.2.fill", text: meL10n("vol_pill_tts"), tint: AppColors.accentTeal)
                behaviorPill(
                    icon: "headphones",
                    text: meL10n(allowHeadphonePlayback ? "vol_pill_headphone_on" : "vol_pill_headphone_off"),
                    tint: allowHeadphonePlayback ? .orange : AppColors.secondaryText
                )
            }
        }
        .meElevatedCard(cornerRadius: 20, highlight: volumeKeyEnabled ? AppColors.accentBlue : nil)
    }

    private func behaviorPill(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            tint.opacity(colorScheme == .dark ? 0.16 : 0.09),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private var toggleCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                MeIconBadge(
                    icon: "speaker.wave.2.fill",
                    tint: volumeKeyEnabled ? AppColors.accentBlue : .orange,
                    size: 42, iconSize: 18, cornerRadius: 12,
                    fillOpacity: colorScheme == .dark ? 0.22 : 0.12
                )
                Toggle(isOn: volumeKeyEnabledBinding) {
                    Text(meL10n("settings_volume_key_turn_page"))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                }
                .tint(AppColors.actionFill)
            }

            if volumeKeyEnabled {
                Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)
                Toggle(isOn: $allowHeadphonePlayback) {
                    HStack(spacing: 8) {
                        Image(systemName: "headphones")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppColors.accentBlue)
                        Text(meL10n("volume_key_headphone_playback"))
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .tint(AppColors.actionFill)
                .frame(minHeight: 44)
            }
        }
        .meElevatedCard()
    }

    private var mappingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            MeSectionCaption(text: meL10n("settings_volume_key_mapping_title"), fontSize: 12.5)
            VStack(spacing: 0) {
                ForEach(Array(VolumeKeyMapping.allCases.enumerated()), id: \.element.id) { index, mapping in
                    let isSelected = currentMapping == mapping
                    Button {
                        meImpact()
                        volumeKeyMapping = mapping.rawValue
                    } label: {
                        HStack(spacing: 12) {
                            Text(mapping.localizedName)
                                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(AppColors.primaryText)
                            Spacer()
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.secondaryText.opacity(0.4))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < VolumeKeyMapping.allCases.count - 1 {
                        Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.35 : 0.6)
                    }
                }
            }
            .meElevatedCard(padding: nil)
        }
    }

    private var currentMapping: VolumeKeyMapping { VolumeKeyMapping(rawValue: volumeKeyMapping) ?? .downForwardUpBackward }

    private var volumeKeyEnabledBinding: Binding<Bool> {
        Binding(get: { volumeKeyEnabled }, set: { newValue in
            if newValue, !educationSeen { showEducation = true; return }
            volumeKeyEnabled = newValue
        })
    }
}

// MARK: - Interactive iPhone Volume Side-Button Diagram

private struct VolumeKeyPhoneDiagram: View {
    @Environment(\.colorScheme) private var colorScheme
    let mapping: VolumeKeyMapping
    let isActive: Bool

    private var upIsNext: Bool { mapping == .upForwardDownBackward }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .trailing, spacing: 14) {
                keyCallout(
                    symbol: "+",
                    isNext: upIsNext
                )
                keyCallout(
                    symbol: "−",
                    isNext: !upIsNext
                )
            }

            HStack(spacing: 0) {
                VStack(spacing: 9) {
                    sideButton(isNext: upIsNext)
                    sideButton(isNext: !upIsNext)
                }
                .offset(x: 1.5)

                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(colorScheme == .dark ? Color(white: 0.14) : Color(red: 0.985, green: 0.975, blue: 0.955))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(
                                    isActive ? AppColors.accentBlue.opacity(0.55) : Color.primary.opacity(0.18),
                                    lineWidth: 2
                                )
                        )

                    VStack(spacing: 5) {
                        Capsule()
                            .fill(Color.primary.opacity(0.22))
                            .frame(width: 22, height: 3)
                            .padding(.top, 8)
                        Spacer()
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach([0.75, 0.95, 0.85, 0.62], id: \.self) { ratio in
                                Capsule()
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16))
                                    .frame(width: 38 * ratio, height: 3)
                            }
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(isActive ? AppColors.accentBlue : AppColors.tertiaryText)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(isActive ? AppColors.accentTeal : AppColors.tertiaryText)
                        }
                        .padding(.bottom, 8)
                    }
                }
                .frame(width: 64, height: 102)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .opacity(isActive ? 1 : 0.62)
    }

    private func sideButton(isNext: Bool) -> some View {
        let tint = isActive ? (isNext ? AppColors.accentTeal : AppColors.accentBlue) : Color.secondary
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(tint)
            .frame(width: 4.5, height: 22)
    }

    private func keyCallout(symbol: String, isNext: Bool) -> some View {
        let tint = isActive ? (isNext ? AppColors.accentTeal : AppColors.accentBlue) : AppColors.secondaryText
        let labelKey = isNext ? "sc_next_page" : "sc_prev_page"
        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: isNext ? "chevron.right" : "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                Text(meL10n(labelKey))
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                tint.opacity(colorScheme == .dark ? 0.18 : 0.10),
                in: Capsule()
            )

            Text(symbol)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(tint, in: Circle())

            Rectangle()
                .fill(tint.opacity(0.45))
                .frame(width: 14, height: 1.5)
        }
    }
}

// MARK: - First-Enable Education

struct VolumeKeyEducationView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onConfirm: () -> Void
    private let points: [(icon: String, tint: Color, titleKey: String, subtitleKey: String)] = [
        ("book.fill", AppColors.accentBlue, "vol_pill_reading", "vol_edu_short_reading"),
        ("speaker.wave.2.fill", AppColors.accentTeal, "vol_pill_tts", "vol_edu_short_tts"),
        ("speaker.slash.fill", .orange, "vol_edu_short_hud_title", "vol_edu_short_hud"),
    ]

    var body: some View {
        VStack(spacing: 14) {
            Text(meL10n("volume_key_edu_title"))
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(AppColors.primaryText)
                .multilineTextAlignment(.center)
                .padding(.top, 22)

            VolumeKeyPhoneDiagram(mapping: VolumeKeyService.defaultVolumeKeyMapping, isActive: true)
                .padding(.vertical, 4)
                .background(
                    AppColors.cardBackground,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
                )
                .padding(.horizontal, 20)

            HStack(spacing: 8) {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    VStack(spacing: 6) {
                        MeIconBadge(icon: point.icon, tint: point.tint, size: 34, iconSize: 15, cornerRadius: 10, fillOpacity: colorScheme == .dark ? 0.20 : 0.11)
                        Text(meL10n(point.titleKey))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(meL10n(point.subtitleKey))
                            .font(.system(size: 11))
                            .foregroundStyle(AppColors.secondaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                    .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)

            Spacer(minLength: 8)

            Button(action: onConfirm) {
                Text(meL10n("volume_key_edu_confirm"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PremiumButtonStyle())
            .padding(.horizontal, 20)
            .padding(.bottom, 22)
        }
        .background(AppColors.background.ignoresSafeArea())
        .environment(\.locale, AppAppearancePreferences.locale)
        .presentationDetents([.fraction(0.62)])
        .presentationDragIndicator(.visible)
    }
}
