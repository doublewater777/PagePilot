//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Settings & interactive test screen for AirPods Head Motion (primary, zero audio hijack)
/// and optional Headphone Stem Button remote — unified Apple HIG elevated card layout
/// with progressive disclosure (controls cleanly unfold when enabled).
struct HeadphoneRemoteSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var headphone = HeadphoneRemoteService.shared
    @State private var lastMotionFeedback: String?
    @State private var lastVerticalFeedback: String?
    @State private var lastButtonFeedback: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                statusCard
                headMotionCard
                if headphone.isHeadMotionEnabled && headphone.headMotionAxis == .yawTurn {
                    verticalReadingActionsCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                buttonRemoteCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: headphone.isHeadMotionEnabled)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: headphone.isButtonRemoteEnabled)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: headphone.headMotionAxis)
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(NSLocalizedString("headphone_remote_title", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            headphone.refreshConnectedHeadphoneName()
            if headphone.isHeadMotionEnabled {
                headphone.beginHeadMotionPreview()
            }
        }
        .onChange(of: headphone.isHeadMotionEnabled) { _, enabled in
            if enabled {
                headphone.beginHeadMotionPreview()
            } else {
                headphone.endHeadMotionPreview()
            }
        }
        .onDisappear {
            headphone.endHeadMotionPreview()
        }
    }

    // MARK: - Card 1: Live Status Card

    private var statusCard: some View {
        let isReady: Bool = {
            if case .ready = headphone.displayState { return true }
            return false
        }()

        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        headphone.isAnyHeadphoneModeEnabled
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.22 : 0.12)
                            : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
                    )
                    .frame(width: 46, height: 46)
                Image(systemName: headphone.isHeadMotionEnabled ? "airpodspro" : "headphones")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(headphone.isAnyHeadphoneModeEnabled ? AppColors.accentTeal : AppColors.secondaryText)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(displayStateTitle)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Image(systemName: activeDestinationIcon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(headphone.isAnyHeadphoneModeEnabled ? AppColors.accentTeal : AppColors.secondaryText)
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
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    isReady
                        ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.28)
                        : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                    lineWidth: isReady ? 1.15 : 0.75
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
    }

    private var displayStateTitle: String {
        if !headphone.isHeadMotionEnabled && headphone.isButtonRemoteEnabled {
            switch headphone.displayState {
            case .yieldedToAudio:
                return NSLocalizedString("headphone_remote_state_yielded", comment: "")
            case .ready(let deviceName):
                return String(format: NSLocalizedString("headphone_remote_button_only_ready_format", comment: ""), deviceName)
            default:
                return NSLocalizedString("headphone_remote_button_only_waiting", comment: "")
            }
        }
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
            return .gray.opacity(0.45)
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
        if headphone.isPhoneControlVisible && headphone.phoneControlDestination == .nearbyDevice && PagePilotNearbySelectionStore.selectedTarget() != nil {
            return "laptopcomputer.and.ipad"
        }
        return localDeviceIconName
    }

    private var activeTargetSubtitle: String {
        let isLocalOpen = headphone.isLocalReaderVisible || WatchPageTurnService.shared.isReaderReady
        let nearbyName = PagePilotNearbySelectionStore.selectedTarget()?.name

        if !headphone.isHeadMotionEnabled && !headphone.isButtonRemoteEnabled {
            return NSLocalizedString("headphone_remote_standby_hint", comment: "")
        }
        if !headphone.isHeadMotionEnabled && headphone.isButtonRemoteEnabled {
            return NSLocalizedString("remote_hub_headphone_button_sub", comment: "")
        }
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

    // MARK: - Card 2: AirPods Head Motion (Primary · Progressive Disclosure)

    private var headMotionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionCaption(NSLocalizedString("headphone_motion_section_title", comment: ""))

            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $headphone.isHeadMotionEnabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(NSLocalizedString("headphone_motion_enable_toggle", comment: ""))
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(NSLocalizedString("headphone_motion_enable_subtitle", comment: ""))
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(AppColors.accentTeal)

                if headphone.isHeadMotionEnabled {
                    cardDivider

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

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center) {
                            Text(NSLocalizedString("headphone_motion_sensitivity_label", comment: ""))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(AppColors.secondaryText)
                            Spacer()
                            Text(
                                String(
                                    format: NSLocalizedString("headphone_motion_angle_badge_format", comment: ""),
                                    Int(headphone.headMotionThresholdDegrees.rounded())
                                )
                            )
                            .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(AppColors.accentTeal)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.20 : 0.11), in: Capsule())
                        }

                        // Quick presets: 3° (default), 8°, 15°
                        HStack(spacing: 8) {
                            sensitivityPresetButton(.gentle, titleKey: "headphone_motion_sensitivity_gentle")
                            sensitivityPresetButton(.standard, titleKey: "headphone_motion_sensitivity_standard")
                            sensitivityPresetButton(.firm, titleKey: "headphone_motion_sensitivity_firm")
                        }

                        // Continuous custom fine-tuning slider (3° – 25°)
                        VStack(spacing: 4) {
                            Slider(
                                value: $headphone.headMotionThresholdDegrees,
                                in: HeadphoneRemoteService.headMotionThresholdRange,
                                step: 1
                            )
                            .tint(AppColors.accentTeal)
                            .onChange(of: headphone.headMotionThresholdDegrees) { _, _ in
                                UISelectionFeedbackGenerator().selectionChanged()
                            }

                            HStack {
                                Text(NSLocalizedString("headphone_motion_slider_min", comment: ""))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(AppColors.tertiaryText)
                                Spacer()
                                Text(NSLocalizedString("headphone_motion_slider_max", comment: ""))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(AppColors.tertiaryText)
                            }
                        }
                    }

                    cardDivider

                    headMotionLiveGauge

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                lastMotionFeedback = headphone.triggerHeadMotionCommand(.prev, source: "head_motion_test")
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: headphone.headMotionAxis == .yawTurn ? "arrow.turn.up.left" : "arrow.up")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(NSLocalizedString(
                                        headphone.headMotionAxis == .yawTurn ? "headphone_motion_test_left" : "headphone_motion_test_up",
                                        comment: ""
                                    ))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(AppColors.primaryText)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(PremiumButtonStyle())

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                lastMotionFeedback = headphone.triggerHeadMotionCommand(.next, source: "head_motion_test")
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: headphone.headMotionAxis == .yawTurn ? "arrow.turn.up.right" : "arrow.down")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(NSLocalizedString(
                                        headphone.headMotionAxis == .yawTurn ? "headphone_motion_test_right" : "headphone_motion_test_down",
                                        comment: ""
                                    ))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(AppColors.accentTeal)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(AppColors.accentTeal.opacity(colorScheme == .dark ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(PremiumButtonStyle())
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
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        headphone.isHeadMotionEnabled
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.28)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                        lineWidth: headphone.isHeadMotionEnabled ? 1.15 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)

            footerCaption(NSLocalizedString("headphone_motion_section_footer", comment: ""))
        }
    }

    private func sensitivityPresetButton(_ preset: HeadMotionSensitivity, titleKey: String) -> some View {
        let isSelected = abs(headphone.headMotionThresholdDegrees - preset.thresholdDegrees) < 0.5
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            headphone.headMotionSensitivity = preset
            headphone.headMotionThresholdDegrees = preset.thresholdDegrees
        } label: {
            Text("\(NSLocalizedString(titleKey, comment: "")) · \(Int(preset.thresholdDegrees))°")
                .font(.system(size: 12.5, weight: isSelected ? .bold : .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .foregroundStyle(isSelected ? Color.white : AppColors.primaryText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 36)
                .background(
                    isSelected
                        ? AppColors.accentTeal
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(PremiumButtonStyle())
    }

    private var headMotionLiveGauge: some View {
        let activeDeg = headphone.headMotionAxis == .yawTurn
            ? -headphone.liveHeadYawDegrees
            : -headphone.liveHeadPitchDegrees
        let displayDeg = abs(activeDeg) < 0.5 ? 0.0 : activeDeg
        let thresholdDeg = max(3.0, headphone.headMotionThresholdDegrees)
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
                        .padding(.vertical, 5)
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

                    Rectangle()
                        .fill(AppColors.accentTeal.opacity(0.45))
                        .frame(width: 2, height: 14)
                        .position(x: center - triggerOffset, y: geo.size.height / 2)
                    Rectangle()
                        .fill(AppColors.accentTeal.opacity(0.45))
                        .frame(width: 2, height: 14)
                        .position(x: center + triggerOffset, y: geo.size.height / 2)

                    Rectangle()
                        .fill(AppColors.secondaryText.opacity(0.35))
                        .frame(width: 1.5, height: 12)
                        .position(x: center, y: geo.size.height / 2)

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
        .padding(.vertical, 2)
    }

    // MARK: - Card 3: Optional Dual-Axis Reading Gestures (Shown when Head Motion + Yaw active)

    private var verticalReadingActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionCaption(NSLocalizedString("headphone_vertical_section_title", comment: ""))

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label {
                        Text(NSLocalizedString("headphone_vertical_nod_down_label", comment: ""))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(AppColors.accentTeal)
                    }
                    Spacer()
                    Picker("", selection: $headphone.nodDownAction) {
                        ForEach(HeadMotionVerticalAction.allCases) { action in
                            Text(verticalActionTitle(action)).tag(action)
                        }
                    }
                    .labelsHidden()
                    .tint(AppColors.accentTeal)
                }

                cardDivider

                HStack {
                    Label {
                        Text(NSLocalizedString("headphone_vertical_tilt_up_label", comment: ""))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                    } icon: {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundStyle(AppColors.accentBlue)
                    }
                    Spacer()
                    Picker("", selection: $headphone.tiltUpAction) {
                        ForEach(HeadMotionVerticalAction.allCases) { action in
                            Text(verticalActionTitle(action)).tag(action)
                        }
                    }
                    .labelsHidden()
                    .tint(AppColors.accentBlue)
                }

                if headphone.nodDownAction != .off || headphone.tiltUpAction != .off {
                    cardDivider

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            if headphone.nodDownAction != .off {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    lastVerticalFeedback = headphone.triggerReadingAction(headphone.nodDownAction)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: headphone.nodDownAction.iconName)
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(verticalActionTitle(headphone.nodDownAction))
                                            .font(.system(size: 13, weight: .semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                    }
                                    .foregroundStyle(AppColors.accentTeal)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 42)
                                    .background(AppColors.accentTeal.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                                .buttonStyle(PremiumButtonStyle())
                            }

                            if headphone.tiltUpAction != .off {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    lastVerticalFeedback = headphone.triggerReadingAction(headphone.tiltUpAction)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: headphone.tiltUpAction.iconName)
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(verticalActionTitle(headphone.tiltUpAction))
                                            .font(.system(size: 13, weight: .semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                    }
                                    .foregroundStyle(AppColors.accentBlue)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 42)
                                    .background(AppColors.accentBlue.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                                .buttonStyle(PremiumButtonStyle())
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
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)

            footerCaption(NSLocalizedString("headphone_vertical_section_footer", comment: ""))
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

    // MARK: - Card 4: Optional Headphone Stem Buttons (Progressive Disclosure)

    private var buttonRemoteCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionCaption(NSLocalizedString("headphone_remote_gesture_section", comment: ""))

            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $headphone.isButtonRemoteEnabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(NSLocalizedString("headphone_remote_enable_toggle", comment: ""))
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(NSLocalizedString("headphone_remote_enable_subtitle", comment: ""))
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(AppColors.accentTeal)

                if headphone.isButtonRemoteEnabled {
                    cardDivider

                    VStack(spacing: 10) {
                        ForEach(Array(HeadphoneGestureMapping.allCases.enumerated()), id: \.element.id) { index, preset in
                            let isSelected = headphone.mapping == preset
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                headphone.mapping = preset
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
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
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundStyle(isSelected ? AppColors.accentTeal : AppColors.secondaryText.opacity(0.4))
                                        .padding(.top, 2)
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if index < HeadphoneGestureMapping.allCases.count - 1 {
                                cardDivider
                            }
                        }
                    }

                    cardDivider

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
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)

            footerCaption(NSLocalizedString("headphone_remote_compatibility_note", comment: ""))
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
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            lastButtonFeedback = headphone.handleButtonEvent(event, source: "headphone_test")
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.accentBlue)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 42)
                .background(AppColors.accentBlue.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PremiumButtonStyle())
    }

    private var cardDivider: some View {
        Divider()
            .opacity(colorScheme == .dark ? 0.35 : 0.6)
    }

    private func sectionCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(AppColors.secondaryText)
            .padding(.leading, 4)
    }

    private func footerCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(AppColors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}
