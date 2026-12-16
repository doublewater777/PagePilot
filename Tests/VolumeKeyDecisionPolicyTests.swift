import AVFoundation
import XCTest
@testable import PagePilot

final class VolumeKeyDecisionPolicyTests: XCTestCase {

    // MARK: - shouldIntercept (the precedence chain)

    private func state(
        enabled: Bool = true,
        keyWindow: Bool = true,
        otherAudio: Bool = false,
        behavior: VolumeKeyBehavior = .turnPage
    ) -> VolumeKeyState {
        VolumeKeyState(
            isEnabled: enabled,
            isKeyWindow: keyWindow,
            isOtherAudioPlaying: otherAudio,
            providerBehavior: behavior
        )
    }

    func testInterceptsWhenAllGatesPass() {
        XCTAssertTrue(VolumeKeyDecisionPolicy.shouldIntercept(state()))
    }

    func testDisabledFlagBlocksInterception() {
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(state(enabled: false)))
    }

    func testNotKeyWindowBlocksInterception() {
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(state(keyWindow: false)))
    }

    func testOtherAudioPlayingBlocksInterception() {
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(state(otherAudio: true)))
    }

    func testTTSPlayingBlocksInterception() {
        // The reader declares .controlVolume while TTS is speaking.
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(state(behavior: .controlVolume)))
    }

    func testDisabledTakesPrecedenceOverTTS() {
        // enabled is the first gate; it short-circuits regardless of behavior.
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(state(enabled: false, behavior: .controlVolume)))
    }

    func testHeadphonePlaybackRequiresOptInAndRespectsReaderAndCar() {
        var input = state(otherAudio: true)
        input.hasHeadphoneOutput = true
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(input))
        input.headphonePlaybackAllowed = true
        XCTAssertTrue(VolumeKeyDecisionPolicy.shouldIntercept(input))
        input.hasCarOutput = true
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(input))
        input.hasCarOutput = false
        input.hasHeadphoneOutput = false
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(input))
        var tts = state(otherAudio: true, behavior: .controlVolume)
        tts.headphonePlaybackAllowed = true
        tts.hasHeadphoneOutput = true
        XCTAssertFalse(VolumeKeyDecisionPolicy.shouldIntercept(tts))
    }

    func testSilentReadingRoamsMiddleBandWithoutWritingSliderOrBouncingBack() {
        var signal = VolumeKeySignal(level: 0.50)

        // 5 consecutive Volume Down (Next Page) presses in the middle band:
        // ZERO slider restores are scheduled -> bounce-back is mathematically impossible!
        for (idx, nextLevel) in [Float(0.4375), 0.375, 0.3125, 0.25, 0.1875].enumerated() {
            let delta = signal.receive(nextLevel, intercept: true, now: Double(idx + 1))
            XCTAssertNotNil(delta)
            XCTAssertEqual(
                VolumeKeyDecisionPolicy.direction(for: delta!, mapping: .downForwardUpBackward),
                .forward
            )
            XCTAssertNil(
                signal.recommendedRestoreTarget(isOtherAudioPlaying: false),
                "Middle-band level \(nextLevel) must not schedule a slider restore"
            )
        }

        // Pressing Volume Up (Previous Page) right after Next Page works immediately every time!
        let backDelta = signal.receive(0.25, intercept: true, now: 6.02)
        XCTAssertNotNil(backDelta)
        XCTAssertEqual(
            VolumeKeyDecisionPolicy.direction(for: backDelta!, mapping: .downForwardUpBackward),
            .backward
        )
        XCTAssertNil(signal.recommendedRestoreTarget(isOtherAudioPlaying: false))
    }

    func testRailRecenterSuppressesSlowAndQuantizedLandingWithoutBouncingBack() {
        var signal = VolumeKeySignal(level: 0.1875)

        // Step 6 hits the lower rail (0.125) -> triggers Next Page AND schedules one re-center to 0.50.
        let downDelta = signal.receive(0.125, intercept: true, now: 10.0)
        XCTAssertNotNil(downDelta)
        XCTAssertLessThan(downDelta!, 0)
        XCTAssertEqual(signal.recommendedRestoreTarget(isOtherAudioPlaying: false), VolumeKeySignal.centerLevel)

        // Re-center starts at 10.25. Even if page-curl stalls delivery for 0.70s AND MPVolumeSlider
        // quantizes 0.50 to 0.53 (followed by micro-jitter 0.533), it must NEVER bounce back to Previous Page!
        signal.beginRestore(to: VolumeKeySignal.centerLevel, isRecenter: true, at: 10.25)
        XCTAssertNil(signal.receive(0.3125, intercept: true, now: 10.50))
        XCTAssertNil(signal.receive(0.53, intercept: true, now: 10.95))
        XCTAssertNil(signal.receive(0.533, intercept: true, now: 10.98))
        XCTAssertNil(signal.restoreLevel)

        // Subsequent presses from 0.533 work cleanly in both directions.
        XCTAssertLessThan(signal.receive(0.47, intercept: true, now: 12.0) ?? 0, 0)
        XCTAssertGreaterThan(signal.receive(0.533, intercept: true, now: 12.2) ?? 0, 0)
    }

    func testUpperRailAndBoundariesRecenterToMidpointForBothDirections() {
        XCTAssertTrue(VolumeKeySignal.needsRailRecenter(for: 1.0))
        XCTAssertTrue(VolumeKeySignal.needsRailRecenter(for: 0.875))
        XCTAssertTrue(VolumeKeySignal.needsRailRecenter(for: 0.125))
        XCTAssertTrue(VolumeKeySignal.needsRailRecenter(for: 0.0))
        XCTAssertFalse(VolumeKeySignal.needsRailRecenter(for: 0.50))
        XCTAssertFalse(VolumeKeySignal.needsRailRecenter(for: 0.1875))
        XCTAssertFalse(VolumeKeySignal.needsRailRecenter(for: 0.8125))

        // Hitting upper rail (0.875) while turning Previous Page re-centers cleanly to 0.50 with zero bounce.
        var signal = VolumeKeySignal(level: 0.8125)
        XCTAssertGreaterThan(signal.receive(0.875, intercept: true, now: 20.0) ?? 0, 0)
        XCTAssertEqual(signal.recommendedRestoreTarget(isOtherAudioPlaying: false), VolumeKeySignal.centerLevel)
        signal.beginRestore(to: VolumeKeySignal.centerLevel, isRecenter: true, at: 20.25)
        XCTAssertNil(signal.receive(0.48, intercept: true, now: 20.85))
        XCTAssertNil(signal.restoreLevel)
    }

    func testHeadphoneMusicRestoreHandlesSlowAnimationAndQuantizedLandingWithoutBouncingBack() {
        var signal = VolumeKeySignal(level: 0.50)

        // User presses Volume Down (Next Page) while listening to headphone music.
        XCTAssertLessThan(signal.receive(0.4375, intercept: true, now: 30.0) ?? 0, 0)
        XCTAssertEqual(signal.recommendedRestoreTarget(isOtherAudioPlaying: true), 0.50)

        // Restore begins at 30.15; slow 0.60s animation + quantized landing at 0.515 must be suppressed!
        signal.beginRestore(to: 0.50, isRecenter: false, at: 30.15)
        XCTAssertNil(signal.receive(0.515, intercept: true, now: 30.75))
        XCTAssertNil(signal.restoreLevel)

        // After restore settles, Previous Page works cleanly.
        let upDelta = signal.receive(0.5775, intercept: true, now: 31.2)
        XCTAssertNotNil(upDelta)
        XCTAssertGreaterThan(upDelta!, 0)
    }

    func testThreeSmallStepsIgnoreRestoreAndDuplicateNotifications() {
        var signal = VolumeKeySignal(level: 0.5)
        // Step 1: Down by 0.02
        XCTAssertLessThan(signal.receive(0.48, intercept: true, now: 1.00) ?? 0, 0)
        // Duplicate KVO notification is ignored
        XCTAssertNil(signal.receive(0.48, intercept: true, now: 1.01))
        // Programmatic restore begins at 1.15 and echoes back 0.50 at 1.40
        signal.beginRestore(to: 0.50, isRecenter: false, at: 1.15)
        XCTAssertNil(signal.receive(0.50, intercept: true, now: 1.40))
        XCTAssertNil(signal.restoreLevel)

        // Rapid double-down burst before restore fires
        XCTAssertLessThan(signal.receive(0.48, intercept: true, now: 2.00) ?? 0, 0)
        XCTAssertLessThan(signal.receive(0.46, intercept: true, now: 2.02) ?? 0, 0)
        // Restore back to 0.50 with an intermediate ramp step is cleanly suppressed
        signal.beginRestore(to: 0.50, isRecenter: false, at: 2.17)
        XCTAssertNil(signal.receive(0.48, intercept: true, now: 2.25))
        XCTAssertNil(signal.receive(0.50, intercept: true, now: 2.35))
        XCTAssertNil(signal.restoreLevel)

        // Non-intercepted volume change updates anchor without triggering a turn
        XCTAssertNil(signal.receive(0.20, intercept: false, now: 3.00))
        XCTAssertGreaterThan(signal.receive(0.23, intercept: true, now: 3.50) ?? 0, 0)
        XCTAssertEqual(signal.recommendedRestoreTarget(isOtherAudioPlaying: true) ?? -1, 0.20, accuracy: 0.0001)
    }

    func testInFlightRestoreStillSuppressesDelayedEchoAfterExtraSameDirectionPress() {
        var signal = VolumeKeySignal(level: 0.1875)

        XCTAssertLessThan(signal.receive(0.125, intercept: true, now: 40.00) ?? 0, 0)
        signal.beginRestore(to: 0.50, isRecenter: true, at: 40.25)
        // Duplicate KVO while restore is pending must not clear pendingRestore.
        XCTAssertNil(signal.receive(0.125, intercept: true, now: 40.28))
        // User presses Down again (0.125 -> 0.0625) before the in-flight re-center lands.
        XCTAssertLessThan(signal.receive(0.0625, intercept: true, now: 40.30) ?? 0, 0)
        // Delayed re-center lands at 0.50 -> must still be suppressed (ZERO fake Previous Page!).
        XCTAssertNil(signal.receive(0.50, intercept: true, now: 40.65))
        XCTAssertNil(signal.restoreLevel)
    }

    func testAudioRouteExternalClassification() {
        for port: AVAudioSession.Port in [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE] {
            XCTAssertTrue(VolumeKeyAudioRoute.isBluetooth(port))
            XCTAssertTrue(VolumeKeyAudioRoute.isExternalAudio(port))
        }
        for port: AVAudioSession.Port in [.headphones, .usbAudio] {
            XCTAssertFalse(VolumeKeyAudioRoute.isBluetooth(port))
            XCTAssertTrue(VolumeKeyAudioRoute.isExternalAudio(port))
        }
        XCTAssertFalse(VolumeKeyAudioRoute.isBluetooth(.builtInSpeaker))
        XCTAssertFalse(VolumeKeyAudioRoute.isExternalAudio(.builtInSpeaker))
    }

    @MainActor
    func testRapidPressesAreProcessedInOrder() async {
        let queue = VolumeKeyTurns()
        let done = expectation(description: "Three consecutive turns")
        done.expectedFulfillmentCount = 3
        var completed: [VolumeKeyAction] = []
        for action in [VolumeKeyAction.forward, .forward, .backward] {
            queue.enqueue(action) { direction in
                await Task.yield()
                completed.append(direction)
                done.fulfill()
            }
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(completed, [.forward, .forward, .backward])
    }

    // MARK: - direction

    func testDownForwardMappingVolumeDownIsForward() {
        XCTAssertEqual(
            VolumeKeyDecisionPolicy.direction(for: -0.2, mapping: .downForwardUpBackward),
            .forward
        )
    }

    func testDownForwardMappingVolumeUpIsBackward() {
        XCTAssertEqual(
            VolumeKeyDecisionPolicy.direction(for: 0.2, mapping: .downForwardUpBackward),
            .backward
        )
    }

    func testUpForwardMappingVolumeUpIsForward() {
        XCTAssertEqual(
            VolumeKeyDecisionPolicy.direction(for: 0.2, mapping: .upForwardDownBackward),
            .forward
        )
    }

    func testUpForwardMappingVolumeDownIsBackward() {
        XCTAssertEqual(
            VolumeKeyDecisionPolicy.direction(for: -0.2, mapping: .upForwardDownBackward),
            .backward
        )
    }
}
