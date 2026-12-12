//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import UIKit

/// Mapping presets for Bluetooth page-turn rings, HID mini-clickers, and external keyboards.
enum HardwareKeyDirectionPreset: String, CaseIterable, Identifiable {
    /// Standard: Right / Down / PageDown / Space / Enter / J / N -> Next; Left / Up / PageUp / Shift+Space / K / P -> Prev.
    case standard
    /// Inverted: swaps arrow & PageUp/PageDown polarity for upside-down Bluetooth rings and TikTok clickers.
    case inverted
    /// Single-button ring: every supported directional/shutter key advances to the next page.
    case singleButtonNext

    var id: String { rawValue }

    var localizedTitleKey: String {
        switch self {
        case .standard: return "hardware_key_preset_standard"
        case .inverted: return "hardware_key_preset_inverted"
        case .singleButtonNext: return "hardware_key_preset_single_next"
        }
    }

    var localizedDetailKey: String {
        switch self {
        case .standard: return "hardware_key_preset_standard_detail"
        case .inverted: return "hardware_key_preset_inverted_detail"
        case .singleButtonNext: return "hardware_key_preset_single_next_detail"
        }
    }
}

/// Normalized hardware HID key tokens emitted by Bluetooth page-turn rings & external keyboards.
enum HardwarePageTurnKey: Equatable {
    case leftArrow
    case rightArrow
    case upArrow
    case downArrow
    case pageUp
    case pageDown
    case space
    case shiftSpace
    case returnKey
    case character(String)

    init?(input: String, modifiers: UIKeyModifierFlags) {
        // Ignore Command/Control/Alternate shortcuts so system & reader shortcuts stay untouched.
        let blockingModifiers: UIKeyModifierFlags = [.command, .control, .alternate]
        guard modifiers.intersection(blockingModifiers).isEmpty else { return nil }

        switch input {
        case UIKeyCommand.inputLeftArrow:
            self = .leftArrow
        case UIKeyCommand.inputRightArrow:
            self = .rightArrow
        case UIKeyCommand.inputUpArrow:
            self = .upArrow
        case UIKeyCommand.inputDownArrow:
            self = .downArrow
        case UIKeyCommand.inputPageUp:
            self = .pageUp
        case UIKeyCommand.inputPageDown:
            self = .pageDown
        case " ":
            self = modifiers.contains(.shift) ? .shiftSpace : .space
        case "\r", "\n":
            self = .returnKey
        default:
            let lower = input.lowercased()
            if ["j", "k", "n", "p"].contains(lower) && modifiers.isEmpty {
                self = .character(lower)
            } else {
                return nil
            }
        }
    }

    var displaySymbol: String {
        switch self {
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        case .space: return "Space"
        case .shiftSpace: return "⇧ Space"
        case .returnKey: return "Enter ↩"
        case .character(let ch): return ch.uppercased()
        }
    }
}

/// Pure, unit-testable key-to-page-command resolver for Bluetooth page-turn rings & keyboards.
enum HardwareKeyTurnPolicy {
    static func resolve(
        key: HardwarePageTurnKey,
        preset: HardwareKeyDirectionPreset,
        isEnabled: Bool
    ) -> PageCommand? {
        guard isEnabled else { return nil }

        switch preset {
        case .singleButtonNext:
            return .next

        case .standard:
            switch key {
            case .rightArrow, .downArrow, .pageDown, .space, .returnKey, .character("j"), .character("n"):
                return .next
            case .leftArrow, .upArrow, .pageUp, .shiftSpace, .character("k"), .character("p"):
                return .prev
            case .character:
                return nil
            }

        case .inverted:
            switch key {
            case .leftArrow, .upArrow, .pageUp, .space, .returnKey, .character("k"), .character("p"):
                return .next
            case .rightArrow, .downArrow, .pageDown, .shiftSpace, .character("j"), .character("n"):
                return .prev
            case .character:
                return nil
            }
        }
    }
}

/// Shared observable settings for Bluetooth page-turn rings and external keyboard page turns.
final class HardwareKeyTurnSettings: ObservableObject {
    static let shared = HardwareKeyTurnSettings()

    static let enabledKey = "pagepilot.hardware_key_turn.enabled"
    static let presetKey = "pagepilot.hardware_key_turn.preset"

    /// Defaults to `true` so pairing any Bluetooth page-turn ring or keyboard works immediately.
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
        }
    }

    @Published var preset: HardwareKeyDirectionPreset {
        didSet {
            UserDefaults.standard.set(preset.rawValue, forKey: Self.presetKey)
        }
    }

    private init() {
        if UserDefaults.standard.object(forKey: Self.enabledKey) != nil {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        } else {
            self.isEnabled = true
        }
        self.preset = UserDefaults.standard.string(forKey: Self.presetKey)
            .flatMap(HardwareKeyDirectionPreset.init(rawValue:)) ?? .standard
    }

    func resolve(input: String, modifiers: UIKeyModifierFlags = []) -> PageCommand? {
        guard let key = HardwarePageTurnKey(input: input, modifiers: modifiers) else { return nil }
        return HardwareKeyTurnPolicy.resolve(key: key, preset: preset, isEnabled: isEnabled)
    }

    func resolve(key: HardwarePageTurnKey) -> PageCommand? {
        HardwareKeyTurnPolicy.resolve(key: key, preset: preset, isEnabled: isEnabled)
    }
}
