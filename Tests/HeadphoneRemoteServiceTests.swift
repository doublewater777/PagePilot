//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Foundation
import XCTest
@testable import PagePilot

final class HeadphoneRemoteServiceTests: XCTestCase {

    // MARK: - AirPods Head Motion Detector

    func testHeadMotionYawTurnTriggersWithHysteresisAndNoReturnBounce() {
        var detector = HeadMotionGestureDetector()

        // First sample establishes neutral baseline (yaw = 0, pitch = 0).
        let initOut = detector.process(yaw: 0, pitch: 0, angularSpeed: 0.05, timestamp: 1.0, axis: .yawTurn, sensitivity: .standard)
        XCTAssertNil(initOut.triggeredCommand)
        XCTAssertEqual(detector.state, .armed)

        // Turning head right yields negative yaw -> triggers .next once threshold (~0.35 rad) is crossed.
        let rightOut = detector.process(yaw: -0.42, pitch: 0.02, angularSpeed: 1.2, timestamp: 1.2, axis: .yawTurn, sensitivity: .standard)
        XCTAssertEqual(rightOut.triggeredCommand, .next)
        XCTAssertEqual(detector.state, .waitingReturn(triggered: .pageTurn(.next)))

        // Holding head turned right does NOT re-trigger.
        let holdOut = detector.process(yaw: -0.45, pitch: 0.01, angularSpeed: 0.1, timestamp: 2.5, axis: .yawTurn, sensitivity: .standard)
        XCTAssertNil(holdOut.triggeredCommand)
        XCTAssertEqual(detector.state, .waitingReturn(triggered: .pageTurn(.next)))

        // Returning back through center re-arms WITHOUT firing .prev.
        let returnOut = detector.process(yaw: -0.05, pitch: 0.0, angularSpeed: 0.8, timestamp: 2.8, axis: .yawTurn, sensitivity: .standard)
        XCTAssertNil(returnOut.triggeredCommand)
        XCTAssertEqual(detector.state, .armed)

        // Turning head left yields positive yaw -> triggers .prev after cooldown.
        let leftOut = detector.process(yaw: 0.42, pitch: 0.0, angularSpeed: 1.1, timestamp: 3.1, axis: .yawTurn, sensitivity: .standard)
        XCTAssertEqual(leftOut.triggeredCommand, .prev)
        XCTAssertEqual(detector.state, .waitingReturn(triggered: .pageTurn(.prev)))
    }

    func testHeadMotionDualAxisNodAndTiltRespectsEnableFlagAndCrossAxisGuard() {
        var detector = HeadMotionGestureDetector()
        _ = detector.process(yaw: 0, pitch: 0, angularSpeed: 0.02, timestamp: 1.0, axis: .yawTurn, sensitivity: .standard, enableNodDown: false, enableTiltUp: false)

        // Disabled by default: nodding down does NOT trigger anything or consume cooldown.
        let ignoredNod = detector.process(yaw: 0.02, pitch: -0.45, angularSpeed: 0.9, timestamp: 1.3, axis: .yawTurn, sensitivity: .standard, enableNodDown: false, enableTiltUp: true)
        XCTAssertNil(ignoredNod.triggeredGesture)
        XCTAssertEqual(detector.state, .armed)

        // Diagonal movement (similar yaw and pitch) is rejected by cross-axis dominance guard.
        let diagonal = detector.process(yaw: -0.38, pitch: -0.36, angularSpeed: 1.0, timestamp: 1.5, axis: .yawTurn, sensitivity: .standard, enableNodDown: true, enableTiltUp: true)
        XCTAssertNil(diagonal.triggeredGesture)
        XCTAssertEqual(detector.state, .armed)

        // Clean downward nod with nodDown enabled -> fires .nodDown.
        let nod = detector.process(yaw: 0.03, pitch: -0.42, angularSpeed: 1.0, timestamp: 1.7, axis: .yawTurn, sensitivity: .standard, enableNodDown: true, enableTiltUp: false)
        XCTAssertEqual(nod.triggeredGesture, .nodDown)
        XCTAssertNil(nod.triggeredCommand)
        XCTAssertEqual(detector.state, .waitingReturn(triggered: .nodDown))

        // Return to neutral -> re-arms without bounce.
        let recentered = detector.process(yaw: 0.0, pitch: -0.04, angularSpeed: 0.5, timestamp: 2.0, axis: .yawTurn, sensitivity: .standard, enableNodDown: true, enableTiltUp: true)
        XCTAssertNil(recentered.triggeredGesture)
        XCTAssertEqual(detector.state, .armed)

        // Clean upward tilt after cooldown -> fires .tiltUp.
        let tilt = detector.process(yaw: 0.02, pitch: 0.42, angularSpeed: 1.0, timestamp: 3.1, axis: .yawTurn, sensitivity: .standard, enableNodDown: false, enableTiltUp: true)
        XCTAssertEqual(tilt.triggeredGesture, .tiltUp)
        XCTAssertEqual(detector.state, .waitingReturn(triggered: .tiltUp))
    }

    func testHeadMotionPitchNodTriggersNextAndPrev() {
        var detector = HeadMotionGestureDetector()
        _ = detector.process(yaw: 0, pitch: 0, angularSpeed: 0.02, timestamp: 10.0, axis: .pitchNod, sensitivity: .gentle)

        // Nodding down (negative pitch) -> .next
        let nodDown = detector.process(yaw: 0, pitch: -0.30, angularSpeed: 0.9, timestamp: 10.2, axis: .pitchNod, sensitivity: .gentle)
        XCTAssertEqual(nodDown.triggeredCommand, .next)

        // Return to neutral -> re-arms
        let backCenter = detector.process(yaw: 0, pitch: -0.02, angularSpeed: 0.5, timestamp: 10.6, axis: .pitchNod, sensitivity: .gentle)
        XCTAssertNil(backCenter.triggeredCommand)
        XCTAssertEqual(detector.state, .armed)

        // Tilting chin up (positive pitch) after cooldown -> .prev
        let tiltUp = detector.process(yaw: 0, pitch: 0.30, angularSpeed: 0.9, timestamp: 11.4, axis: .pitchNod, sensitivity: .gentle)
        XCTAssertEqual(tiltUp.triggeredCommand, .prev)
    }

    func testHeadMotionSlowPostureDriftAdaptsWithoutFalseTriggerAndRecenterWorks() {
        var detector = HeadMotionGestureDetector()
        _ = detector.process(yaw: 0, pitch: 0, angularSpeed: 0.05, timestamp: 1.0, axis: .yawTurn, sensitivity: .standard)

        // User slowly shifts pillow posture to -0.20 rad over 40 calm samples -> baseline follows, zero triggers.
        var yaw = 0.0
        for step in 1...40 {
            yaw -= 0.005
            let out = detector.process(
                yaw: yaw,
                pitch: 0,
                angularSpeed: 0.08,
                timestamp: 1.0 + Double(step) * 0.1,
                axis: .yawTurn,
                sensitivity: .standard
            )
            XCTAssertNil(out.triggeredCommand)
        }
        XCTAssertLessThan(detector.neutralYaw ?? 0, -0.05)

        // Explicit recenter clears neutral baseline & re-arms.
        detector.recenter()
        XCTAssertNil(detector.neutralYaw)
        XCTAssertEqual(detector.state, .armed)
    }

    func testHeadMotionMicroTurnTriggersEffortlesslyAcrossSensitivities() {
        // Default ultra-sensitive (~3 deg = 0.0524 rad): a tiny 3.5 deg (~0.061 rad) shift triggers immediately.
        var gentleDetector = HeadMotionGestureDetector()
        _ = gentleDetector.process(yaw: 0, pitch: 0, angularSpeed: 0.02, timestamp: 1.0, axis: .yawTurn, sensitivity: .gentle)
        let gentleMicroTurn = gentleDetector.process(yaw: -0.061, pitch: 0.005, angularSpeed: 0.35, timestamp: 1.25, axis: .yawTurn, sensitivity: .gentle)
        XCTAssertEqual(gentleMicroTurn.triggeredCommand, .next)
        XCTAssertEqual(gentleDetector.state, .waitingReturn(triggered: .pageTurn(.next)))

        // Returning to center re-arms without bounce-back double trigger.
        let recentered = gentleDetector.process(yaw: -0.01, pitch: 0.0, angularSpeed: 0.25, timestamp: 1.45, axis: .yawTurn, sensitivity: .gentle)
        XCTAssertNil(recentered.triggeredCommand)
        XCTAssertEqual(gentleDetector.state, .armed)

        // Custom slider angle override (12 deg = ~0.209 rad): 8 deg does not trigger, 13 deg triggers.
        var customDetector = HeadMotionGestureDetector()
        let customRad = 12.0 * .pi / 180.0
        _ = customDetector.process(yaw: 0, pitch: 0, angularSpeed: 0.02, timestamp: 1.0, axis: .yawTurn, sensitivity: .gentle, thresholdRadiansOverride: customRad)
        let tooSmall = customDetector.process(yaw: -8.0 * .pi / 180.0, pitch: 0.0, angularSpeed: 0.45, timestamp: 1.25, axis: .yawTurn, sensitivity: .gentle, thresholdRadiansOverride: customRad)
        XCTAssertNil(tooSmall.triggeredCommand)
        let crossesCustom = customDetector.process(yaw: -13.0 * .pi / 180.0, pitch: 0.0, angularSpeed: 0.50, timestamp: 1.35, axis: .yawTurn, sensitivity: .gentle, thresholdRadiansOverride: customRad)
        XCTAssertEqual(crossesCustom.triggeredCommand, .next)
    }

    // MARK: - Optional Button Mapping

    func testSystemConsistentMappingMatchesLockScreenIcons() {
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .singlePress, mapping: .systemConsistent, destination: .localReader),
            .turn(.next)
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .doublePress, mapping: .systemConsistent, destination: .nearbyDevice),
            .turn(.next)
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .triplePress, mapping: .systemConsistent, destination: .nearbyDevice),
            .turn(.prev)
        )
    }

    func testSinglePressMappingResolvesCorrectlyAcrossTargets() {
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .singlePress, mapping: .singlePressNext, destination: .localReader),
            .turn(.next)
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .doublePress, mapping: .singlePressNext, destination: .localReader),
            .turn(.prev)
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .triplePress, mapping: .singlePressNext, destination: .nearbyDevice),
            .turn(.prev)
        )
    }

    func testTrackSkipMappingResolvesReadingActionsAcrossTargets() {
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .singlePress, mapping: .trackSkip, destination: .localReader),
            .toggleTTS
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .singlePress, mapping: .trackSkip, destination: .nearbyDevice),
            .turn(.next)
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .doublePress, mapping: .trackSkip, destination: .localReader),
            .turn(.next)
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveAction(for: .triplePress, mapping: .trackSkip, destination: .localReader),
            .turn(.prev)
        )
    }

    func testDestinationRoutingIsStrictlyScopedToReadingAndNeverBrowser() {
        // Even if PhoneControlView is open on the Browser tab, AirPods stays focused on reading (local reader or nearby iPad).
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: true,
                phoneControlDestination: .desktopBrowser,
                isLocalReaderReady: true,
                hasNearbyDevice: true
            ),
            .localReader
        )

        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: true,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: true,
                hasNearbyDevice: true
            ),
            .nearbyDevice
        )

        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: false,
                phoneControlDestination: .desktopBrowser,
                isLocalReaderReady: true,
                hasNearbyDevice: true
            ),
            .localReader
        )

        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: false,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: false,
                hasNearbyDevice: true
            ),
            .nearbyDevice
        )

        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: false,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: false,
                hasNearbyDevice: false
            ),
            .none
        )
    }

    func testTargetPreferenceOverridesAutomaticRouting() {
        // `.localOnly` never relays to nearby iPad even when local reader isn't open.
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: true,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: false,
                hasNearbyDevice: true,
                targetPreference: .localOnly
            ),
            .none
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: false,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: true,
                hasNearbyDevice: true,
                targetPreference: .localOnly
            ),
            .localReader
        )

        // `.nearbyDevice` targets nearby iPad even when local reader is open.
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: false,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: true,
                hasNearbyDevice: true,
                targetPreference: .nearbyDevice
            ),
            .nearbyDevice
        )
        XCTAssertEqual(
            HeadphoneRemotePolicy.resolveDestination(
                isPhoneControlVisible: false,
                phoneControlDestination: .nearbyDevice,
                isLocalReaderReady: true,
                hasNearbyDevice: false,
                targetPreference: .nearbyDevice
            ),
            .none
        )
    }

    func testSilentAndEarconWAVBuffersAreValidPlayablePCM() throws {
        let silent = HeadphoneRemotePolicy.makeSilentWAVData(durationSeconds: 1, sampleRate: 8000)
        XCTAssertEqual(silent.count, 44 + 16000)
        XCTAssertEqual(String(data: silent.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: silent[8..<12], encoding: .ascii), "WAVE")
        let silentPlayer = try AVAudioPlayer(data: silent, fileTypeHint: AVFileType.wav.rawValue)
        XCTAssertGreaterThan(silentPlayer.duration, 0.9)

        for kind in [HeadphoneEarconKind.next, .prev, .fail] {
            let cue = HeadphoneRemotePolicy.makeEarconWAVData(kind: kind)
            XCTAssertEqual(String(data: cue.prefix(4), encoding: .ascii), "RIFF")
            let player = try AVAudioPlayer(data: cue, fileTypeHint: AVFileType.wav.rawValue)
            XCTAssertGreaterThan(player.duration, 0.02)
            XCTAssertLessThan(player.duration, 0.25)
        }
    }

    func testHeadphoneLocalizationKeysExistAcrossAllLocales() {
        let requiredKeys = [
            "done_button",
            "headphone_remote_title",
            "headphone_remote_settings_subtitle",
            "headphone_remote_state_disabled",
            "headphone_remote_state_waiting",
            "headphone_remote_state_ready_format",
            "headphone_remote_state_yielded",
            "headphone_remote_active_target_format",
            "headphone_remote_target_local",
            "headphone_remote_target_nearby",
            "headphone_remote_target_browser",
            "headphone_remote_standby_hint",
            "headphone_remote_scope_label",
            "headphone_remote_scope_auto",
            "headphone_remote_scope_local",
            "headphone_remote_scope_nearby",
            "headphone_remote_local_ready_hint",
            "headphone_remote_auto_both_hint_format",
            "headphone_motion_section_title",
            "headphone_motion_section_footer",
            "headphone_motion_enable_toggle",
            "headphone_motion_enable_subtitle",
            "headphone_motion_axis_label",
            "headphone_motion_axis_yaw",
            "headphone_motion_axis_pitch",
            "headphone_motion_sensitivity_label",
            "headphone_motion_sensitivity_gentle",
            "headphone_motion_sensitivity_standard",
            "headphone_motion_sensitivity_firm",
            "headphone_motion_live_posture",
            "headphone_motion_recenter",
            "headphone_motion_unavailable_hint",
            "headphone_motion_test_left",
            "headphone_motion_test_right",
            "headphone_motion_test_up",
            "headphone_motion_test_down",
            "headphone_motion_menu_toggle",
            "headphone_motion_active_badge",
            "headphone_button_menu_toggle",
            "headphone_remote_menu_settings",
            "headphone_remote_enable_toggle",
            "headphone_remote_enable_subtitle",
            "headphone_remote_gesture_section",
            "headphone_remote_preset_system_title",
            "headphone_remote_preset_system_desc",
            "headphone_remote_preset_single_title",
            "headphone_remote_preset_single_desc",
            "headphone_remote_preset_skip_title",
            "headphone_remote_preset_skip_desc",
            "headphone_remote_test_single",
            "headphone_remote_test_double",
            "headphone_remote_test_triple",
            "headphone_remote_test_no_target",
            "headphone_remote_compatibility_note",
            "headphone_remote_toast_next",
            "headphone_remote_toast_prev",
            "headphone_remote_reader_turned_pill",
            "headphone_vertical_section_title",
            "headphone_vertical_section_footer",
            "headphone_vertical_nod_down_label",
            "headphone_vertical_tilt_up_label",
            "headphone_vertical_action_off",
            "headphone_vertical_action_bookmark",
            "headphone_vertical_action_tts",
            "headphone_vertical_action_theme",
            "headphone_vertical_action_next_chapter",
            "headphone_reading_action_local_only",
            "headphone_reading_action_unavailable",
            "headphone_action_bookmark_added",
            "headphone_action_bookmark_removed",
            "headphone_action_tts_started",
            "headphone_action_tts_paused",
            "headphone_action_theme_switched_format",
            "headphone_action_next_chapter",
            "headphone_motion_permission_denied",
            "headphone_motion_open_settings"
        ]
        let bundle = Bundle(for: HeadphoneRemoteService.self)
        for locale in ["en", "zh-Hans", "de", "es", "fr"] {
            guard let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "\(locale).lproj"),
                  let dict = NSDictionary(contentsOfFile: path) as? [String: String] else {
                XCTFail("Missing Localizable.strings for \(locale)")
                continue
            }
            for key in requiredKeys {
                XCTAssertNotNil(dict[key], "Missing key \(key) in \(locale)")
                XCTAssertFalse(dict[key]?.isEmpty ?? true, "Empty value for \(key) in \(locale)")
            }
        }
    }

    func testPageTurnGuideAndRemoteHubLocalizationKeysExistAcrossAllLocales() {
        let requiredKeys = [
            "remote_tab",
            "remote_hub_subtitle",
            "remote_hub_targets_section",
            "remote_hub_accessories_section",
            "remote_hub_more_section",
            "remote_hub_open_pad_cta",
            "remote_hub_airpods_short_title",
            "remote_hub_shortcuts_section",
            "remote_hub_watch_sync_pill",
            "add_content_sheet_title",
            "add_content_section_quick",
            "add_content_section_cloud",
            "guide_sheet_title",
            "guide_settings_row_subtitle",
            "guide_banner_title",
            "guide_banner_subtitle",
            "guide_banner_cta",
            "guide_reader_floating_hint",
            "guide_got_it",
            "guide_tab_watch",
            "guide_tab_head_motion",
            "guide_tab_remote",
            "guide_tab_gestures",
            "guide_watch_next_label",
            "guide_watch_status_ready",
            "guide_watch_status_open_app",
            "guide_watch_status_install",
            "guide_watch_status_unpaired",
            "guide_watch_title",
            "guide_watch_subtitle",
            "guide_watch_step1_title",
            "guide_watch_step1_detail",
            "guide_watch_step2_title",
            "guide_watch_step2_detail",
            "guide_watch_step3_title",
            "guide_watch_step3_detail",
            "guide_watch_cta",
            "guide_head_motion_title",
            "guide_head_motion_subtitle",
            "guide_head_motion_left_label",
            "guide_head_motion_right_label",
            "guide_head_motion_live_badge",
            "guide_head_motion_demo_badge",
            "guide_head_motion_step1_title",
            "guide_head_motion_step1_detail",
            "guide_head_motion_step2_title",
            "guide_head_motion_step2_detail",
            "guide_head_motion_step3_title",
            "guide_head_motion_step3_detail",
            "guide_head_motion_enable_now",
            "guide_head_motion_tune_cta",
            "guide_remote_title",
            "guide_remote_subtitle",
            "guide_remote_step1_title",
            "guide_remote_step1_detail",
            "guide_remote_step2_title",
            "guide_remote_step2_detail",
            "guide_remote_step3_title",
            "guide_remote_step3_detail",
            "guide_remote_cta",
            "guide_gestures_title",
            "guide_gestures_subtitle",
            "guide_gestures_demo_page",
            "guide_gestures_zone_prev",
            "guide_gestures_zone_menu",
            "guide_gestures_zone_next",
            "guide_gestures_try_hint",
            "guide_gestures_excerpt_1",
            "guide_gestures_excerpt_2",
            "guide_gestures_excerpt_3",
            "guide_gestures_step1_title",
            "guide_gestures_step1_detail",
            "guide_gestures_step2_title",
            "guide_gestures_step2_detail",
            "guide_gestures_step3_title",
            "guide_gestures_step3_detail"
        ]
        let bundle = Bundle(for: HeadphoneRemoteService.self)
        for locale in ["en", "zh-Hans", "de", "es", "fr"] {
            guard let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "\(locale).lproj"),
                  let dict = NSDictionary(contentsOfFile: path) as? [String: String] else {
                XCTFail("Missing Localizable.strings for \(locale)")
                continue
            }
            for key in requiredKeys {
                XCTAssertNotNil(dict[key], "Missing key \(key) in \(locale)")
                XCTAssertFalse(dict[key]?.isEmpty ?? true, "Empty value for \(key) in \(locale)")
            }
        }
    }
}
