//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Settings & interactive test screen for AirPods Head Motion (primary, zero audio hijack)
/// and optional Headphone Stem Button remote — strictly focused on reading (local Reader & nearby iPad / Mac).
struct HeadphoneRemoteSettingsView: View {
    @ObservedObject private var headphone = HeadphoneRemoteService.shared
    @State private var lastMotionFeedback: String?
    @State private var lastVerticalFeedback: String?
    @State private var lastButtonFeedback: String?

    var body: some View {
        List {
            statusCardSection
            headMotionSection
            if headphone.headMotionAxis == .yawTurn {
                verticalReadingActionsSection
            }
            buttonRemoteSection
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .scrollContentBackground(.hidden)
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(NSLocalizedString("headphone_remote_title", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            headphone.refreshConnectedHeadphoneName()
            headphone.beginHeadMotionPreview()
        }
        .onDisappear {
            headphone.endHeadMotionPreview()
        }
    }

    // MARK: - Live Status Card (4 Clear States + Single Active Target)

    private var statusCardSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                headphone.isAnyHeadphoneModeEnabled
                                    ? AppColors.accentTeal.opacity(0.16)
                                    : Color.primary.opacity(0.06)
                            )
                            .frame(width: 44, height: 44)
                        Image(systemName: headphone.isHeadMotionEnabled ? "airpodspro" : "headphones")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(headphone.isAnyHeadphoneModeEnabled ? AppColors.accentTeal : AppColors.secondaryText)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayStateTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 5) {
                            Image(systemName: activeDestinationIcon)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(activeDestinationIconColor)
                            Text(activeTargetSubtitle)
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppColors.secondaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 4)

                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 9, height: 9)
                }

                if PagePilotNearbySelectionStore.selectedTarget() != nil || headphone.targetPreference != .auto {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(NSLocalizedString("headphone_remote_scope_label", comment: ""))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                        Picker(NSLocalizedString("headphone_remote_scope_label", comment: ""), selection: $headphone.targetPreference) {
                            Text(NSLocalizedString("headphone_remote_scope_auto", comment: ""))
                                .tag(HeadphoneTargetPreference.auto)
                            Text(NSLocalizedString("headphone_remote_scope_local", comment: ""))
                                .tag(HeadphoneTargetPreference.localOnly)
                            Text(NSLocalizedString("headphone_remote_scope_nearby", comment: ""))
                                .tag(HeadphoneTargetPreference.nearbyDevice)
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var displayStateTitle: String {
        switch headphone.displayState {
        case .disabled:
            return NSLocalizedString("headphone_remote_state_disabled", comment: "")
        case .waitingForHeadphones:
            return NSLocalizedString("headphone_remote_state_waiting", comment: "")
        case .ready(let deviceName):
            return String(format: NSLocalizedString("headphone_remote_state_ready_format", comment: ""), deviceName)
        case .yieldedToAudio:
            return NSLocalizedString("headphone_remote_state_yielded", comment: "")
        }
    }

    private var statusDotColor: Color {
        switch headphone.displayState {
        case .disabled:
            return .gray.opacity(0.5)
        case .waitingForHeadphones, .yieldedToAudio:
            return .orange
        case .ready:
            return AppColors.accentTeal
        }
    }

    private var localDeviceIconName: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }

    private var activeDestinationIcon: String {
        switch headphone.targetPreference {
        case .localOnly:
            return localDeviceIconName
        case .nearbyDevice:
            return PagePilotNearbySelectionStore.selectedTarget() != nil ? "laptopcomputer.and.ipad" : "circle.dashed"
        case .auto:
            if headphone.isPhoneControlVisible && headphone.phoneControlDestination == .nearbyDevice && PagePilotNearbySelectionStore.selectedTarget() != nil {
                return "laptopcomputer.and.ipad"
            }
            return localDeviceIconName
        }
    }

    private var activeDestinationIconColor: Color {
        switch headphone.targetPreference {
        case .nearbyDevice where PagePilotNearbySelectionStore.selectedTarget() == nil:
            return AppColors.secondaryText
        default:
            return AppColors.accentTeal
        }
    }

    private var activeTargetSubtitle: String {
        let isLocalOpen = headphone.isLocalReaderVisible || WatchPageTurnService.shared.isReaderReady
        let nearbyName = PagePilotNearbySelectionStore.selectedTarget()?.name

        switch headphone.targetPreference {
        case .localOnly:
            if isLocalOpen {
                return String(
                    format: NSLocalizedString("headphone_remote_active_target_format", comment: ""),
                    NSLocalizedString("headphone_remote_target_local", comment: "")
                )
            }
            return NSLocalizedString("headphone_remote_local_ready_hint", comment: "")

        case .nearbyDevice:
            if let nearbyName {
                return String(format: NSLocalizedString("headphone_remote_active_target_format", comment: ""), nearbyName)
            }
            return NSLocalizedString("headphone_remote_standby_hint", comment: "")

        case .auto:
            if headphone.isPhoneControlVisible && headphone.phoneControlDestination == .nearbyDevice, let nearbyName {
                return String(format: NSLocalizedString("headphone_remote_active_target_format", comment: ""), nearbyName)
            }
            if isLocalOpen {
                return String(
                    format: NSLocalizedString("headphone_remote_active_target_format", comment: ""),
                    NSLocalizedString("headphone_remote_target_local", comment: "")
                )
            }
            if let nearbyName {
                return String(format: NSLocalizedString("headphone_remote_auto_both_hint_format", comment: ""), nearbyName)
            }
            return NSLocalizedString("headphone_remote_local_ready_hint", comment: "")
        }
    }

    // MARK: - Section 1: AirPods Head Motion (Primary · Zero Audio Hijack)

    private var headMotionSection: some View {
        Section {
            Toggle(isOn: $headphone.isHeadMotionEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(NSLocalizedString("headphone_motion_enable_toggle", comment: ""))
                        .font(.system(size: 15, weight: .semibold))
                    Text(NSLocalizedString("headphone_motion_enable_subtitle", comment: ""))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(AppColors.accentTeal)

            VStack(alignment: .leading, spacing: 8) {
                Text(NSLocalizedString("headphone_motion_axis_label", comment: ""))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
                Picker(NSLocalizedString("headphone_motion_axis_label", comment: ""), selection: $headphone.headMotionAxis) {
                    Text(NSLocalizedString("headphone_motion_axis_yaw", comment: ""))
                        .tag(HeadMotionAxis.yawTurn)
                    Text(NSLocalizedString("headphone_motion_axis_pitch", comment: ""))
                        .tag(HeadMotionAxis.pitchNod)
                }
                .pickerStyle(.segmented)
            }
            .padding(.vertical, 2)
            .opacity(headphone.isHeadMotionEnabled ? 1.0 : 0.45)
            .disabled(!headphone.isHeadMotionEnabled)

            VStack(alignment: .leading, spacing: 8) {
                Text(NSLocalizedString("headphone_motion_sensitivity_label", comment: ""))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
                Picker(NSLocalizedString("headphone_motion_sensitivity_label", comment: ""), selection: $headphone.headMotionSensitivity) {
                    Text(NSLocalizedString("headphone_motion_sensitivity_gentle", comment: ""))
                        .tag(HeadMotionSensitivity.gentle)
                    Text(NSLocalizedString("headphone_motion_sensitivity_standard", comment: ""))
                        .tag(HeadMotionSensitivity.standard)
                    Text(NSLocalizedString("headphone_motion_sensitivity_firm", comment: ""))
                        .tag(HeadMotionSensitivity.firm)
                }
                .pickerStyle(.segmented)
            }
            .padding(.vertical, 2)
            .opacity(headphone.isHeadMotionEnabled ? 1.0 : 0.45)
            .disabled(!headphone.isHeadMotionEnabled)

            if headphone.isHeadMotionEnabled {
                headMotionLiveGauge
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        lastMotionFeedback = headphone.triggerHeadMotionCommand(.prev, source: "head_motion_test")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: headphone.headMotionAxis == .yawTurn ? "arrow.turn.up.left" : "arrow.up")
                                .font(.system(size: 12, weight: .semibold))
                            Text(NSLocalizedString(
                                headphone.headMotionAxis == .yawTurn ? "headphone_motion_test_left" : "headphone_motion_test_up",
                                comment: ""
                            ))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(AppColors.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 40)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        lastMotionFeedback = headphone.triggerHeadMotionCommand(.next, source: "head_motion_test")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: headphone.headMotionAxis == .yawTurn ? "arrow.turn.up.right" : "arrow.down")
                                .font(.system(size: 12, weight: .semibold))
                            Text(NSLocalizedString(
                                headphone.headMotionAxis == .yawTurn ? "headphone_motion_test_right" : "headphone_motion_test_down",
                                comment: ""
                            ))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(AppColors.accentTeal)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 40)
                        .background(AppColors.accentTeal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if let feedback = lastMotionFeedback {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(AppColors.accentTeal)
                        Text(feedback)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AppColors.primaryText)
                    }
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text(NSLocalizedString("headphone_motion_section_title", comment: ""))
        } footer: {
            Text(NSLocalizedString("headphone_motion_section_footer", comment: ""))
        }
    }

    private var headMotionLiveGauge: some View {
        let activeDeg = headphone.headMotionAxis == .yawTurn
            ? -headphone.liveHeadYawDegrees
            : -headphone.liveHeadPitchDegrees
        let displayDeg = abs(activeDeg) < 0.5 ? 0.0 : activeDeg
        let thresholdDeg = headphone.headMotionSensitivity.thresholdRadians * 180.0 / .pi
        let normalized = max(-1.0, min(1.0, activeDeg / max(1.0, thresholdDeg * 1.4)))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(NSLocalizedString("headphone_motion_live_posture", comment: ""))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AppColors.secondaryText)
                Spacer()
                Text(displayDeg == 0 ? "0°" : String(format: "%+.0f°", displayDeg))
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(abs(activeDeg) >= thresholdDeg ? AppColors.accentTeal : AppColors.secondaryText)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    headphone.recenterHeadMotion()
                } label: {
                    Text(NSLocalizedString("headphone_motion_recenter", comment: ""))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(AppColors.accentBlue.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            GeometryReader { geo in
                let width = geo.size.width
                let center = width * 0.5
                let indicatorX = center + CGFloat(normalized) * (width * 0.44)
                let triggerOffset = CGFloat(1.0 / 1.4) * (width * 0.44)

                ZStack {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 8)

                    // Trigger threshold markers
                    Rectangle()
                        .fill(AppColors.accentTeal.opacity(0.45))
                        .frame(width: 2, height: 14)
                        .position(x: center - triggerOffset, y: geo.size.height / 2)
                    Rectangle()
                        .fill(AppColors.accentTeal.opacity(0.45))
                        .frame(width: 2, height: 14)
                        .position(x: center + triggerOffset, y: geo.size.height / 2)

                    // Center line
                    Rectangle()
                        .fill(AppColors.secondaryText.opacity(0.35))
                        .frame(width: 1.5, height: 12)
                        .position(x: center, y: geo.size.height / 2)

                    // Live head angle dot
                    Circle()
                        .fill(abs(activeDeg) >= thresholdDeg ? AppColors.accentTeal : AppColors.accentBlue)
                        .frame(width: 14, height: 14)
                        .position(x: indicatorX, y: geo.size.height / 2)
                        .animation(.easeOut(duration: 0.08), value: indicatorX)
                }
            }
            .frame(height: 18)

            if headphone.isMotionAuthorizationDenied {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.orange)
                    Text(NSLocalizedString("headphone_motion_permission_denied", comment: ""))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                    Spacer(minLength: 4)
                    Button(NSLocalizedString("headphone_motion_open_settings", comment: "")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .buttonStyle(.plain)
                }
            } else if !headphone.isHeadMotionAvailable {
                Text(NSLocalizedString("headphone_motion_unavailable_hint", comment: ""))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppColors.secondaryText)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Section 1B: Optional Dual-Axis Reading Gestures (Nod Down / Tilt Up — Off by Default)

    private var verticalReadingActionsSection: some View {
        Section {
            Picker(selection: $headphone.nodDownAction) {
                ForEach(HeadMotionVerticalAction.allCases) { action in
                    Text(verticalActionTitle(action)).tag(action)
                }
            } label: {
                Label {
                    Text(NSLocalizedString("headphone_vertical_nod_down_label", comment: ""))
                        .font(.system(size: 14.5, weight: .semibold))
                } icon: {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(AppColors.accentTeal)
                }
            }
            .opacity(headphone.isHeadMotionEnabled ? 1.0 : 0.45)
            .disabled(!headphone.isHeadMotionEnabled)

            Picker(selection: $headphone.tiltUpAction) {
                ForEach(HeadMotionVerticalAction.allCases) { action in
                    Text(verticalActionTitle(action)).tag(action)
                }
            } label: {
                Label {
                    Text(NSLocalizedString("headphone_vertical_tilt_up_label", comment: ""))
                        .font(.system(size: 14.5, weight: .semibold))
                } icon: {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundStyle(AppColors.accentBlue)
                }
            }
            .opacity(headphone.isHeadMotionEnabled ? 1.0 : 0.45)
            .disabled(!headphone.isHeadMotionEnabled)

            if headphone.isHeadMotionEnabled && (headphone.nodDownAction != .off || headphone.tiltUpAction != .off) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if headphone.nodDownAction != .off {
                            Button {
                                lastVerticalFeedback = headphone.triggerReadingAction(headphone.nodDownAction)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: headphone.nodDownAction.iconName)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(verticalActionTitle(headphone.nodDownAction))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(AppColors.accentTeal)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 38)
                                .background(AppColors.accentTeal.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if headphone.tiltUpAction != .off {
                            Button {
                                lastVerticalFeedback = headphone.triggerReadingAction(headphone.tiltUpAction)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: headphone.tiltUpAction.iconName)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(verticalActionTitle(headphone.tiltUpAction))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(AppColors.accentBlue)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 38)
                                .background(AppColors.accentBlue.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let feedback = lastVerticalFeedback, !feedback.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppColors.accentTeal)
                            Text(feedback)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(AppColors.primaryText)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(NSLocalizedString("headphone_vertical_section_title", comment: ""))
        } footer: {
            Text(NSLocalizedString("headphone_vertical_section_footer", comment: ""))
        }
    }

    private func verticalActionTitle(_ action: HeadMotionVerticalAction) -> String {
        switch action {
        case .off:
            return NSLocalizedString("headphone_vertical_action_off", comment: "")
        case .toggleBookmark:
            return NSLocalizedString("headphone_vertical_action_bookmark", comment: "")
        case .toggleTTS:
            return NSLocalizedString("headphone_vertical_action_tts", comment: "")
        case .cyclePaperTheme:
            return NSLocalizedString("headphone_vertical_action_theme", comment: "")
        case .nextChapter:
            return NSLocalizedString("headphone_vertical_action_next_chapter", comment: "")
        }
    }

    // MARK: - Section 2: Optional Headphone Stem Buttons

    private var buttonRemoteSection: some View {
        Section {
            Toggle(isOn: $headphone.isButtonRemoteEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(NSLocalizedString("headphone_remote_enable_toggle", comment: ""))
                        .font(.system(size: 15, weight: .semibold))
                    Text(NSLocalizedString("headphone_remote_enable_subtitle", comment: ""))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(AppColors.accentTeal)

            ForEach(HeadphoneGestureMapping.allCases) { preset in
                let isSelected = headphone.mapping == preset
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    headphone.mapping = preset
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mappingTitle(preset))
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(AppColors.primaryText)
                            Text(mappingDescription(preset))
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(isSelected ? AppColors.accentTeal : AppColors.secondaryText.opacity(0.45))
                            .padding(.top, 2)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
                .opacity(headphone.isButtonRemoteEnabled ? 1.0 : 0.45)
                .disabled(!headphone.isButtonRemoteEnabled)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    buttonTestControl(
                        title: NSLocalizedString("headphone_remote_test_single", comment: ""),
                        event: .singlePress
                    )
                    buttonTestControl(
                        title: NSLocalizedString("headphone_remote_test_double", comment: ""),
                        event: .doublePress
                    )
                    buttonTestControl(
                        title: NSLocalizedString("headphone_remote_test_triple", comment: ""),
                        event: .triplePress
                    )
                }

                if let feedback = lastButtonFeedback {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(AppColors.accentTeal)
                        Text(feedback)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AppColors.primaryText)
                    }
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text(NSLocalizedString("headphone_remote_gesture_section", comment: ""))
        } footer: {
            Text(NSLocalizedString("headphone_remote_compatibility_note", comment: ""))
        }
    }

    private func mappingTitle(_ preset: HeadphoneGestureMapping) -> String {
        switch preset {
        case .systemConsistent:
            return NSLocalizedString("headphone_remote_preset_system_title", comment: "")
        case .singlePressNext:
            return NSLocalizedString("headphone_remote_preset_single_title", comment: "")
        case .trackSkip:
            return NSLocalizedString("headphone_remote_preset_skip_title", comment: "")
        }
    }

    private func mappingDescription(_ preset: HeadphoneGestureMapping) -> String {
        switch preset {
        case .systemConsistent:
            return NSLocalizedString("headphone_remote_preset_system_desc", comment: "")
        case .singlePressNext:
            return NSLocalizedString("headphone_remote_preset_single_desc", comment: "")
        case .trackSkip:
            return NSLocalizedString("headphone_remote_preset_skip_desc", comment: "")
        }
    }

    private func buttonTestControl(title: String, event: HeadphoneButtonEvent) -> some View {
        Button {
            lastButtonFeedback = headphone.handleButtonEvent(event, source: "headphone_test")
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 40)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
