//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Apple HIG elevated-card settings & live HID tester for Bluetooth page-turn rings,
/// presentation clickers, and external keyboards.
struct BluetoothRemoteSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var settings = HardwareKeyTurnSettings.shared

    @State private var lastDetectedKey: String?
    @State private var lastDetectedDirection: PageCommand?
    @State private var testPulseID = UUID()

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                toggleCard

                if settings.isEnabled {
                    presetCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    liveTesterCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                tipsCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: settings.isEnabled)
        }
        .background(AppColors.background.ignoresSafeArea())
        .background(
            HardwareKeyCaptureRepresentable(isActive: settings.isEnabled) { key, command in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                lastDetectedKey = key.displaySymbol
                lastDetectedDirection = command
                testPulseID = UUID()
            }
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        )
        .navigationTitle(NSLocalizedString("turn_device_keys", comment: ""))
        .environment(\.locale, AppAppearancePreferences.locale)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Card 1: Master Enable

    private var toggleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(
                                settings.isEnabled
                                    ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.22 : 0.12)
                                    : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
                            )
                            .frame(width: 46, height: 46)
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(settings.isEnabled ? AppColors.accentBlue : AppColors.secondaryText)
                    }

                    Toggle(isOn: $settings.isEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(NSLocalizedString("hardware_key_enable_toggle", comment: ""))
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(AppColors.primaryText)
                            Text(NSLocalizedString("hardware_key_enable_subtitle", comment: ""))
                                .font(.system(size: 12.5))
                                .foregroundStyle(AppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(AppColors.actionFill)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        settings.isEnabled
                            ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.42 : 0.28)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                        lineWidth: settings.isEnabled ? 1.15 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
        }
    }

    // MARK: - Card 2: Direction Mapping Preset

    private var presetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionCaption(NSLocalizedString("hardware_key_preset_section", comment: ""))

            VStack(alignment: .leading, spacing: 14) {
                Picker(NSLocalizedString("hardware_key_preset_section", comment: ""), selection: $settings.preset) {
                    ForEach(HardwareKeyDirectionPreset.allCases) { preset in
                        Text(NSLocalizedString(preset.localizedTitleKey, comment: ""))
                            .tag(preset)
                    }
                }
                .pickerStyle(.segmented)

                Text(NSLocalizedString(settings.preset.localizedDetailKey, comment: ""))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .opacity(colorScheme == .dark ? 0.35 : 0.6)

                VStack(alignment: .leading, spacing: 8) {
                    mappingLegendRow(
                        label: NSLocalizedString("sc_next_page", comment: ""),
                        keys: nextKeyChips,
                        tint: AppColors.accentTeal
                    )
                    if settings.preset != .singleButtonNext {
                        mappingLegendRow(
                            label: NSLocalizedString("sc_prev_page", comment: ""),
                            keys: prevKeyChips,
                            tint: AppColors.accentBlue
                        )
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
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 54, alignment: .leading)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(keys, id: \.self) { token in
                        Text(token)
                            .font(.system(size: 11.5, weight: .semibold).monospaced())
                            .foregroundStyle(AppColors.primaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                }
            }
        }
    }

    // MARK: - Card 3: Live HID Key Test

    private var liveTesterCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionCaption(NSLocalizedString("hardware_key_tester_section", comment: ""))

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(
                            (lastDetectedKey != nil ? AppColors.accentTeal : AppColors.accentBlue)
                                .opacity(colorScheme == .dark ? 0.22 : 0.12)
                        )
                        .frame(width: 42, height: 42)
                    Image(systemName: lastDetectedKey != nil ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(lastDetectedKey != nil ? AppColors.accentTeal : AppColors.accentBlue)
                }

                VStack(alignment: .leading, spacing: 3) {
                    if let key = lastDetectedKey, let direction = lastDetectedDirection {
                        let actionName = NSLocalizedString(
                            direction == .next ? "sc_next_page" : "sc_prev_page",
                            comment: ""
                        )
                        Text(String(format: NSLocalizedString("hardware_key_tester_detected_format", comment: ""), key, actionName))
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .id(testPulseID)
                    } else {
                        Text(NSLocalizedString("hardware_key_tester_waiting", comment: ""))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                    }
                    Text(NSLocalizedString("hardware_key_tester_hint", comment: ""))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        lastDetectedKey != nil
                            ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.28)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                        lineWidth: lastDetectedKey != nil ? 1.15 : 0.75
                    )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
        }
    }

    // MARK: - Card 4: Bluetooth Shutter Ring Tip

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionCaption(NSLocalizedString("hardware_key_tips_section", comment: ""))

            VStack(alignment: .leading, spacing: 10) {
                tipRow(icon: "circle.dashed", text: NSLocalizedString("hardware_key_tip_pairing", comment: ""))
                if UIDevice.current.userInterfaceIdiom == .phone {
                    tipRow(icon: "speaker.wave.2.fill", text: NSLocalizedString("hardware_key_tip_volume_ring", comment: ""))
                    NavigationLink {
                        VolumeKeySettingsView()
                    } label: {
                        Label(NSLocalizedString("settings_volume_key_turn_page", comment: ""), systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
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
        }
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.accentBlue)
                .frame(width: 20, height: 20)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sectionCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppColors.secondaryText)
            .padding(.horizontal, 4)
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

    func updateUIViewController(_ uiViewController: HardwareKeyCaptureViewController, context: Context) {
        uiViewController.onDetected = onDetected
        if isActive {
            if !uiViewController.isFirstResponder {
                uiViewController.becomeFirstResponder()
            }
        } else if uiViewController.isFirstResponder {
            uiViewController.resignFirstResponder()
        }
    }
}

private final class HardwareKeyCaptureViewController: UIViewController {
    var onDetected: ((HardwarePageTurnKey, PageCommand) -> Void)?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isFirstResponder {
            becomeFirstResponder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isFirstResponder {
            resignFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        let specs: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, []),
            (UIKeyCommand.inputRightArrow, []),
            (UIKeyCommand.inputUpArrow, []),
            (UIKeyCommand.inputDownArrow, []),
            (UIKeyCommand.inputPageUp, []),
            (UIKeyCommand.inputPageDown, []),
            (" ", []),
            (" ", .shift),
            ("\r", []),
            ("j", []),
            ("k", []),
            ("n", []),
            ("p", []),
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
              let resolved = HardwareKeyTurnSettings.shared.resolve(key: key) else {
            return
        }
        onDetected?(key, resolved)
    }
}
