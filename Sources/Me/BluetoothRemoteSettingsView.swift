//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Elevated-card settings & live HID tester for Bluetooth page-turn rings, clickers, and keyboards.
struct BluetoothRemoteSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var settings = HardwareKeyTurnSettings.shared
    @State private var lastDetectedKey: String?
    @State private var lastDetectedDirection: PageCommand?
    @State private var testPulseID = UUID()

    var body: some View {
        MeCardScrollPage(titleKey: "turn_device_keys") {
            toggleCard
            if settings.isEnabled {
                presetCard.transition(.opacity.combined(with: .move(edge: .top)))
                liveTesterCard.transition(.opacity.combined(with: .move(edge: .top)))
            }
            tipsCard
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: settings.isEnabled)
        .background(
            HardwareKeyCaptureRepresentable(isActive: settings.isEnabled) { key, command in
                meImpact()
                lastDetectedKey = key.displaySymbol
                lastDetectedDirection = command
                testPulseID = UUID()
            }
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        )
    }

    private var toggleCard: some View {
        HStack(spacing: 14) {
            MeIconBadge(
                icon: "keyboard.chevron.compact.down",
                tint: settings.isEnabled ? AppColors.accentBlue : Color.primary,
                foreground: settings.isEnabled ? AppColors.accentBlue : AppColors.secondaryText,
                size: 46, iconSize: 20, cornerRadius: 13,
                fillOpacity: settings.isEnabled ? (colorScheme == .dark ? 0.22 : 0.12) : (colorScheme == .dark ? 0.10 : 0.06)
            )
            Toggle(isOn: $settings.isEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meL10n("hardware_key_enable_toggle")).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n("hardware_key_enable_subtitle"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(AppColors.actionFill)
        }
        .meElevatedCard(highlight: settings.isEnabled ? AppColors.accentBlue : nil)
    }

    private var presetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_preset_section"))
            VStack(alignment: .leading, spacing: 14) {
                Picker(meL10n("hardware_key_preset_section"), selection: $settings.preset) {
                    ForEach(HardwareKeyDirectionPreset.allCases) { Text(meL10n($0.localizedTitleKey)).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(meL10n(settings.preset.localizedDetailKey))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)

                VStack(alignment: .leading, spacing: 8) {
                    mappingLegendRow(label: meL10n("sc_next_page"), keys: nextKeyChips, tint: AppColors.accentTeal)
                    if settings.preset != .singleButtonNext {
                        mappingLegendRow(label: meL10n("sc_prev_page"), keys: prevKeyChips, tint: AppColors.accentBlue)
                    }
                }
            }
            .meElevatedCard()
        }
    }

    private var nextKeyChips: [String] {
        switch settings.preset {
        case .standard: return ["→", "↓", "PgDn", "Space", "Enter", "J"]
        case .inverted: return ["←", "↑", "PgUp", "Space", "Enter", "K"]
        case .singleButtonNext: return ["↑", "↓", "←", "→", "Space", "Enter"]
        }
    }

    private var prevKeyChips: [String] {
        switch settings.preset {
        case .standard: return ["←", "↑", "PgUp", "⇧Space", "K"]
        case .inverted: return ["→", "↓", "PgDn", "⇧Space", "J"]
        case .singleButtonNext: return []
        }
    }

    private func mappingLegendRow(label: String, keys: [String], tint: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint).frame(width: 54, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(keys, id: \.self) { token in
                        Text(token)
                            .font(.system(size: 11.5, weight: .semibold).monospaced())
                            .foregroundStyle(AppColors.primaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
        }
    }

    private var liveTesterCard: some View {
        let detected = lastDetectedKey != nil
        let badgeTint = detected ? AppColors.accentTeal : AppColors.accentBlue
        return VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_tester_section"))
            HStack(spacing: 12) {
                Image(systemName: detected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(badgeTint)
                    .frame(width: 42, height: 42)
                    .background(badgeTint.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    if let key = lastDetectedKey, let direction = lastDetectedDirection {
                        let actionName = meL10n(direction == .next ? "sc_next_page" : "sc_prev_page")
                        Text(meL10n("hardware_key_tester_detected_format", key, actionName))
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .id(testPulseID)
                    } else {
                        Text(meL10n("hardware_key_tester_waiting"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                    }
                    Text(meL10n("hardware_key_tester_hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .meElevatedCard(highlight: detected ? AppColors.accentTeal : nil)
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_tips_section"))
            VStack(alignment: .leading, spacing: 10) {
                tipRow(icon: "circle.dashed", text: meL10n("hardware_key_tip_pairing"))
                if UIDevice.current.userInterfaceIdiom == .phone {
                    tipRow(icon: "speaker.wave.2.fill", text: meL10n("hardware_key_tip_volume_ring"))
                    NavigationLink { VolumeKeySettingsView() } label: {
                        Label(meL10n("settings_volume_key_turn_page"), systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }
                }
            }
            .meElevatedCard()
        }
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppColors.accentBlue).frame(width: 20, height: 20)
            Text(text).font(.system(size: 13)).foregroundStyle(AppColors.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Live HID Key Capture Responder

private struct HardwareKeyCaptureRepresentable: UIViewControllerRepresentable {
    let isActive: Bool
    let onDetected: (HardwarePageTurnKey, PageCommand) -> Void

    func makeUIViewController(context: Context) -> HardwareKeyCaptureViewController {
        let vc = HardwareKeyCaptureViewController()
        vc.onDetected = onDetected
        return vc
    }

    func updateUIViewController(_ vc: HardwareKeyCaptureViewController, context: Context) {
        vc.onDetected = onDetected
        if isActive { if !vc.isFirstResponder { vc.becomeFirstResponder() } }
        else if vc.isFirstResponder { vc.resignFirstResponder() }
    }
}

private final class HardwareKeyCaptureViewController: UIViewController {
    var onDetected: ((HardwarePageTurnKey, PageCommand) -> Void)?
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isFirstResponder { becomeFirstResponder() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isFirstResponder { resignFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let specs: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, []), (UIKeyCommand.inputRightArrow, []),
            (UIKeyCommand.inputUpArrow, []), (UIKeyCommand.inputDownArrow, []),
            (UIKeyCommand.inputPageUp, []), (UIKeyCommand.inputPageDown, []),
            (" ", []), (" ", .shift), ("\r", []), ("j", []), ("k", []), ("n", []), ("p", []),
        ]
        return specs.map { input, modifiers in
            let cmd = UIKeyCommand(input: input, modifierFlags: modifiers, action: #selector(handleCapturedKey(_:)))
            cmd.wantsPriorityOverSystemBehavior = true
            return cmd
        }
    }

    @objc private func handleCapturedKey(_ command: UIKeyCommand) {
        guard let input = command.input,
              let key = HardwarePageTurnKey(input: input, modifiers: command.modifierFlags),
              let resolved = HardwareKeyTurnSettings.shared.resolve(key: key) else { return }
        onDetected?(key, resolved)
    }
}
