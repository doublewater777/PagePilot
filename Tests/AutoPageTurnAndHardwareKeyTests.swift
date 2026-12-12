//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import UIKit
import XCTest
@testable import PagePilot

final class AutoPageTurnAndHardwareKeyTests: XCTestCase {

    // MARK: - Adaptive Reading Pace Tracker

    func testAdaptivePaceLearnsSmoothedDwellAndIgnoresOutliers() {
        var tracker = AdaptiveReadingPaceTracker()
        XCTAssertNil(tracker.suggestedIntervalSeconds)

        // First manual turn seeds the baseline timestamp.
        tracker.recordManualPageTurn(at: 100.0)
        XCTAssertEqual(tracker.sampleCount, 0)

        // Too fast skim (1.5s) is ignored as an outlier.
        tracker.recordManualPageTurn(at: 101.5)
        XCTAssertEqual(tracker.sampleCount, 0)
        XCTAssertNil(tracker.suggestedIntervalSeconds)

        // Valid 16s dwell establishes initial pace.
        tracker.recordManualPageTurn(at: 117.5)
        XCTAssertEqual(tracker.sampleCount, 1)
        XCTAssertEqual(tracker.suggestedIntervalSeconds, 16.0)

        // Second valid 22s dwell smooths via EMA: 16 * 0.65 + 22 * 0.35 = 18.1 -> 18s.
        tracker.recordManualPageTurn(at: 139.5)
        XCTAssertEqual(tracker.sampleCount, 2)
        XCTAssertEqual(tracker.suggestedIntervalSeconds, 18.0)

        // Long idle distraction (120s) is ignored so it doesn't corrupt pace.
        tracker.recordManualPageTurn(at: 259.5)
        XCTAssertEqual(tracker.sampleCount, 2)
        XCTAssertEqual(tracker.suggestedIntervalSeconds, 18.0)
    }

    // MARK: - Auto-Turn State Machine

    func testAutoTurnProgressTurnsPageAndResetsFilament() {
        var machine = AutoPageTurnStateMachine(intervalSeconds: 10.0, sleepTimer: .off)
        XCTAssertFalse(machine.isActive)
        XCTAssertFalse(machine.shouldKeepScreenAwake)

        machine.start()
        XCTAssertTrue(machine.isActive)
        XCTAssertTrue(machine.shouldKeepScreenAwake)
        XCTAssertEqual(machine.progress, 0.0, accuracy: 0.001)

        // Halfway through page.
        XCTAssertEqual(machine.tick(dt: 5.0), .none)
        XCTAssertEqual(machine.progress, 0.5, accuracy: 0.001)

        // Pausing stops advancement and releases screen-awake requirement.
        machine.togglePause()
        XCTAssertFalse(machine.shouldKeepScreenAwake)
        XCTAssertEqual(machine.tick(dt: 10.0), .none)
        XCTAssertEqual(machine.progress, 0.5, accuracy: 0.001)

        // Resuming and reaching interval triggers page turn and resets filament to 0.
        machine.togglePause()
        XCTAssertTrue(machine.shouldKeepScreenAwake)
        XCTAssertEqual(machine.tick(dt: 5.0), .turnNextPage)
        XCTAssertEqual(machine.progress, 0.0, accuracy: 0.001)
    }

    func testAutoTurnSleepTimerExpiresAndStopsCleanly() {
        var machine = AutoPageTurnStateMachine(intervalSeconds: 20.0, sleepTimer: .minutes15)
        machine.start()
        XCTAssertEqual(machine.sleepRemainingSeconds, 900.0)

        // Manual page turn resets current page filament without clearing sleep timer.
        XCTAssertEqual(machine.tick(dt: 10.0), .none)
        machine.resetPageProgress()
        XCTAssertEqual(machine.progress, 0.0, accuracy: 0.001)
        XCTAssertEqual(machine.sleepRemainingSeconds, 890.0)

        // Crossing sleep timer stops Auto-Turn completely.
        XCTAssertEqual(machine.tick(dt: 895.0), .sleepTimerExpired)
        XCTAssertFalse(machine.isActive)
        XCTAssertFalse(machine.shouldKeepScreenAwake)
        XCTAssertNil(machine.sleepRemainingSeconds)
    }

    func testAutoTurnIntervalClampingAndManualAdjustment() {
        var machine = AutoPageTurnStateMachine(intervalSeconds: 3.0)
        XCTAssertEqual(machine.intervalSeconds, AutoPageTurnStateMachine.minInterval)

        machine.adjustInterval(by: -10.0)
        XCTAssertEqual(machine.intervalSeconds, AutoPageTurnStateMachine.minInterval)

        machine.setInterval(120.0)
        XCTAssertEqual(machine.intervalSeconds, AutoPageTurnStateMachine.maxInterval)
    }

    @MainActor
    func testAutoTurnControllerPreservesUserIntervalAndSystemSuspendState() {
        let defaults = UserDefaults.standard
        let savedInterval = defaults.object(forKey: AutoPageTurnPreferences.intervalKey)
        let savedSleep = defaults.object(forKey: AutoPageTurnPreferences.sleepTimerKey)
        defer {
            if let savedInterval { defaults.set(savedInterval, forKey: AutoPageTurnPreferences.intervalKey) }
            else { defaults.removeObject(forKey: AutoPageTurnPreferences.intervalKey) }
            if let savedSleep { defaults.set(savedSleep, forKey: AutoPageTurnPreferences.sleepTimerKey) }
            else { defaults.removeObject(forKey: AutoPageTurnPreferences.sleepTimerKey) }
        }

        // User explicitly sets 12s interval.
        let controller = AutoPageTurnController()
        controller.setInterval(12.0)

        // Learning a slower manual pace (30s) should NOT overwrite the explicit 12s setting on start.
        controller.recordManualPageTurn(at: Date(timeIntervalSince1970: 1000))
        controller.recordManualPageTurn(at: Date(timeIntervalSince1970: 1030))
        XCTAssertEqual(controller.suggestedPaceSeconds, 30.0)

        controller.start()
        XCTAssertEqual(controller.intervalSeconds, 12.0)
        XCTAssertTrue(controller.shouldKeepScreenAwake)

        // Opening chrome/sheet suspends screen-awake & ticker without altering user's pause toggle.
        controller.setSystemSuspended(true)
        XCTAssertTrue(controller.isActive)
        XCTAssertFalse(controller.isPaused)
        XCTAssertFalse(controller.shouldKeepScreenAwake)

        controller.setSystemSuspended(false)
        XCTAssertTrue(controller.shouldKeepScreenAwake)

        // Explicitly applying learned pace updates interval to 30s.
        controller.applyLearnedPace()
        XCTAssertEqual(controller.intervalSeconds, 30.0)
        controller.stop()
    }

    // MARK: - Bluetooth Ring & Keyboard Key Mapping Policy

    func testHardwareKeyStandardPresetResolvesAllSupportedKeys() {
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .rightArrow, preset: .standard, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .downArrow, preset: .standard, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .pageDown, preset: .standard, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .space, preset: .standard, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .returnKey, preset: .standard, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .character("j"), preset: .standard, isEnabled: true), .next)

        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .leftArrow, preset: .standard, isEnabled: true), .prev)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .upArrow, preset: .standard, isEnabled: true), .prev)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .pageUp, preset: .standard, isEnabled: true), .prev)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .shiftSpace, preset: .standard, isEnabled: true), .prev)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .character("k"), preset: .standard, isEnabled: true), .prev)
    }

    func testHardwareKeyInvertedAndSingleButtonPresetsAndDisabledState() {
        // Inverted swaps arrows & PageUp/Down while keeping Space forward.
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .upArrow, preset: .inverted, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .leftArrow, preset: .inverted, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .downArrow, preset: .inverted, isEnabled: true), .prev)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .rightArrow, preset: .inverted, isEnabled: true), .prev)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .space, preset: .inverted, isEnabled: true), .next)

        // Single-button ring maps all supported keys to .next.
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .upArrow, preset: .singleButtonNext, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .leftArrow, preset: .singleButtonNext, isEnabled: true), .next)
        XCTAssertEqual(HardwareKeyTurnPolicy.resolve(key: .returnKey, preset: .singleButtonNext, isEnabled: true), .next)

        // Disabled returns nil for everything.
        XCTAssertNil(HardwareKeyTurnPolicy.resolve(key: .rightArrow, preset: .standard, isEnabled: false))
        XCTAssertNil(HardwareKeyTurnPolicy.resolve(key: .space, preset: .singleButtonNext, isEnabled: false))
    }

    func testHardwareKeyTokenizerIgnoresCommandShortcuts() {
        XCTAssertNil(HardwarePageTurnKey(input: "j", modifiers: .command))
        XCTAssertNil(HardwarePageTurnKey(input: UIKeyCommand.inputRightArrow, modifiers: .command))
        XCTAssertEqual(HardwarePageTurnKey(input: UIKeyCommand.inputDownArrow, modifiers: []), .downArrow)
        XCTAssertEqual(HardwarePageTurnKey(input: " ", modifiers: .shift), .shiftSpace)
        XCTAssertEqual(HardwarePageTurnKey(input: "\r", modifiers: []), .returnKey)
    }

    // MARK: - Localization Completeness (5 Locales)

    func testAllAutoTurnAndHardwareKeyLocalizationKeysExistAcrossAllLocales() throws {
        let requiredKeys = [
            "reader_bar_auto_turn",
            "auto_turn_sleep_off",
            "auto_turn_sleep_minutes_format",
            "auto_turn_match_pace_format",
            "auto_turn_resume",
            "auto_turn_pause",
            "auto_turn_seconds_per_page_format",
            "auto_turn_sleep_timer",
            "auto_turn_stop",
            "auto_turn_sleep_finished_toast",
            "hardware_key_settings_title",
            "remote_hub_bluetooth_key_sub",
            "hardware_key_enable_toggle",
            "hardware_key_enable_subtitle",
            "hardware_key_preset_section",
            "hardware_key_preset_standard",
            "hardware_key_preset_standard_detail",
            "hardware_key_preset_inverted",
            "hardware_key_preset_inverted_detail",
            "hardware_key_preset_single_next",
            "hardware_key_preset_single_next_detail",
            "hardware_key_tester_section",
            "hardware_key_tester_waiting",
            "hardware_key_tester_detected_format",
            "hardware_key_tester_hint",
            "hardware_key_tips_section",
            "hardware_key_tip_pairing",
            "hardware_key_tip_volume_ring",
            "sc_next_page",
            "sc_prev_page",
        ]

        let bundle = Bundle(for: AppDelegate.self)
        let locales = ["zh-Hans", "en", "de", "fr", "es"]
        for locale in locales {
            guard let path = bundle.path(forResource: locale, ofType: "lproj"),
                  let locBundle = Bundle(path: path) else {
                XCTFail("Missing locale bundle for \(locale)")
                continue
            }
            for key in requiredKeys {
                let value = locBundle.localizedString(forKey: key, value: "__MISSING__", table: nil)
                XCTAssertNotEqual(value, "__MISSING__", "Missing key '\(key)' in \(locale).lproj")
                XCTAssertFalse(value.isEmpty, "Empty value for '\(key)' in \(locale).lproj")
            }
        }
    }
}
