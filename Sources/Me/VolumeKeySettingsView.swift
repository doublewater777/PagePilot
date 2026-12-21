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
            toggleCard
            if volumeKeyEnabled {
                mappingCard.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: volumeKeyEnabled)
        .sheet(isPresented: $showEducation) {
            VolumeKeyEducationView {
                educationSeen = true
                volumeKeyEnabled = true
                showEducation = false
                meImpact()
            }
        }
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

            Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)

            if volumeKeyEnabled {
                Toggle(isOn: $allowHeadphonePlayback) {
                    Text(meL10n("volume_key_headphone_playback")).font(.subheadline.weight(.semibold))
                }
                .tint(AppColors.actionFill)
                .frame(minHeight: 44)
            }

            Text(meL10n(volumeKeyEnabled ? "settings_volume_key_explanation" : "settings_volume_key_enabled_footer"))
                .font(.system(size: 13))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .meElevatedCard(highlight: volumeKeyEnabled ? AppColors.accentBlue : nil)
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

// MARK: - First-Enable Education

struct VolumeKeyEducationView: View {
    let onConfirm: () -> Void
    private let points: [(icon: String, key: String)] = [
        ("book.fill", "volume_key_edu_point_reading"),
        ("speaker.wave.2.fill", "volume_key_edu_point_tts"),
        ("speaker.slash.fill", "volume_key_edu_point_hud"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text(meL10n("volume_key_edu_title"))
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(AppColors.primaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 12)

            VStack(spacing: 10) {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .top, spacing: 14) {
                        MeIconBadge(icon: point.icon, tint: AppColors.accentBlue, size: 34, iconSize: 16, cornerRadius: 9, fillOpacity: 0.11)
                        Text(meL10n(point.key))
                            .font(.system(size: 14.5))
                            .foregroundStyle(AppColors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)

            Spacer(minLength: 16)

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
            .padding(.bottom, 24)
        }
        .background(AppColors.background.ignoresSafeArea())
        .environment(\.locale, AppAppearancePreferences.locale)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
