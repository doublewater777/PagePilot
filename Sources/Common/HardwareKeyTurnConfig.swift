//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import UIKit

enum HardwareKeyDirectionPreset: String, CaseIterable, Identifiable {
    case standard, inverted, singleButtonNext

    var id: String { rawValue }

    var localizedTitleKey: String {
        switch self {
        case .standard: return "hardware_key_preset_standard"
        case .inverted: return "hardware_key_preset_inverted"
        case .singleButtonNext: return "hardware_key_preset_single_next"
        }
    }

    var localizedDetailKey: String { "\(localizedTitleKey)_detail" }
}

enum HardwarePageTurnKey: Equatable {
    case leftArrow, rightArrow, upArrow, downArrow, pageUp, pageDown, space, shiftSpace, returnKey
    case character(String)

    init?(input: String, modifiers: UIKeyModifierFlags) {
        guard modifiers.intersection([.command, .control, .alternate]).isEmpty else { return nil }
        switch input {
        case UIKeyCommand.inputLeftArrow: self = .leftArrow
        case UIKeyCommand.inputRightArrow: self = .rightArrow
        case UIKeyCommand.inputUpArrow: self = .upArrow
        case UIKeyCommand.inputDownArrow: self = .downArrow
        case UIKeyCommand.inputPageUp: self = .pageUp
        case UIKeyCommand.inputPageDown: self = .pageDown
        case " ": self = modifiers.contains(.shift) ? .shiftSpace : .space
        case "\r", "\n": self = .returnKey
        default:
            let lower = input.lowercased()
            guard ["j", "k", "n", "p"].contains(lower), modifiers.isEmpty else { return nil }
            self = .character(lower)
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

enum HardwareKeyTurnPolicy {
    static func resolve(key: HardwarePageTurnKey, preset: HardwareKeyDirectionPreset, isEnabled: Bool) -> PageCommand? {
        guard isEnabled else { return nil }
        switch preset {
        case .singleButtonNext:
            return .next
        case .standard:
            switch key {
            case .rightArrow, .downArrow, .pageDown, .space, .returnKey, .character("j"), .character("n"): return .next
            case .leftArrow, .upArrow, .pageUp, .shiftSpace, .character("k"), .character("p"): return .prev
            case .character: return nil
            }
        case .inverted:
            switch key {
            case .leftArrow, .upArrow, .pageUp, .space, .returnKey, .character("k"), .character("p"): return .next
            case .rightArrow, .downArrow, .pageDown, .shiftSpace, .character("j"), .character("n"): return .prev
            case .character: return nil
            }
        }
    }
}

final class HardwareKeyTurnSettings: ObservableObject {
    static let shared = HardwareKeyTurnSettings()
    static let enabledKey = "pagepilot.hardware_key_turn.enabled"
    static let presetKey = "pagepilot.hardware_key_turn.preset"

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    @Published var preset: HardwareKeyDirectionPreset {
        didSet { UserDefaults.standard.set(preset.rawValue, forKey: Self.presetKey) }
    }

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        preset = UserDefaults.standard.string(forKey: Self.presetKey)
            .flatMap(HardwareKeyDirectionPreset.init(rawValue:)) ?? .standard
    }

    func resolve(input: String, modifiers: UIKeyModifierFlags = []) -> PageCommand? {
        HardwarePageTurnKey(input: input, modifiers: modifiers).flatMap(resolve(key:))
    }

    func resolve(key: HardwarePageTurnKey) -> PageCommand? {
        HardwareKeyTurnPolicy.resolve(key: key, preset: preset, isEnabled: isEnabled)
    }
}
