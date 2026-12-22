import SwiftUI
import UIKit
import XCTest
@testable import PagePilot

final class WatchInstallReminderPolicyTests: XCTestCase {
    func testActivationDoesNotReportUnpairedOrConnectedBeforeWatchStateIsAvailable() {
        for state in [WatchAvailability.checking, .connectionFailed] {
            XCTAssertFalse(shouldShow(step: .reader, availability: state))
            XCTAssertFalse(shouldShow(step: .completed, availability: state))
            XCTAssertFalse(state.hasKnownInstallation)
        }
        XCTAssertEqual(WatchAvailability.resolve(
            activation: .notActivated, pending: true, paired: false, installed: false, reachable: false
        ), .checking)
        XCTAssertEqual(WatchAvailability.resolve(
            activation: .inactive, pending: false, paired: true, installed: true, reachable: true
        ), .checking)
        XCTAssertEqual(WatchAvailability.resolve(
            activation: .notActivated, pending: false, paired: false, installed: false, reachable: false
        ), .connectionFailed)
        XCTAssertTrue(WatchGuideActionPolicy.showsReconnectAction(for: .connectionFailed))
        XCTAssertFalse(WatchGuideActionPolicy.showsReconnectAction(for: .checking))
    }

    func testActivatedSessionTracksPairingInstallationAndLiveReachability() {
        for (paired, installed, reachable, expected) in [
            (false, false, false, WatchAvailability.unpaired),
            (true, false, false, .appNotInstalled),
            (true, true, false, .unreachable),
            (true, true, true, .ready),
            (true, true, false, .unreachable)
        ] {
            let state = WatchAvailability.resolve(
                activation: .activated, pending: false, paired: paired, installed: installed, reachable: reachable
            )
            XCTAssertEqual(state, expected)
            XCTAssertTrue(state.hasKnownInstallation)
        }
    }

    func testFirstReaderOnboardingShowsAllWatchActivationStates() {
        let step = OnboardingFlow.Step.reader

        XCTAssertFalse(shouldShow(step: step, availability: .unpaired))
        XCTAssertTrue(shouldShow(step: step, availability: .appNotInstalled))
        XCTAssertTrue(shouldShow(step: step, availability: .unreachable))
        XCTAssertTrue(shouldShow(step: step, availability: .ready))
        XCTAssertFalse(shouldShow(step: step, availability: .unsupported))
    }

    func testCompletedOnboardingOnlyShowsMissingWatchAppReminder() {
        let step = OnboardingFlow.Step.completed

        XCTAssertFalse(shouldShow(step: step, availability: .unpaired))
        XCTAssertTrue(shouldShow(step: step, availability: .appNotInstalled))
        XCTAssertFalse(shouldShow(step: step, availability: .unreachable))
        XCTAssertFalse(shouldShow(step: step, availability: .ready))
        XCTAssertFalse(shouldShow(step: step, availability: .unsupported))
    }

    func testDismissedMissingAppReminderStaysHidden() {
        XCTAssertFalse(
            WatchGuidePresentationPolicy.shouldShow(
                isPhone: true,
                onboardingStep: .completed,
                availability: .appNotInstalled,
                installReminderDismissed: true
            )
        )
    }

    func testEffectiveInstalledOverridesStaleFalseWhenWatchReachableOrTrafficSeen() {
        XCTAssertFalse(WatchAvailability.effectiveInstalled(
            reportedInstalled: false,
            reachable: false,
            hasReceivedLiveWatchTraffic: false
        ))
        XCTAssertTrue(WatchAvailability.effectiveInstalled(
            reportedInstalled: false,
            reachable: true,
            hasReceivedLiveWatchTraffic: false
        ))
        XCTAssertTrue(WatchAvailability.effectiveInstalled(
            reportedInstalled: false,
            reachable: false,
            hasReceivedLiveWatchTraffic: true
        ))
        XCTAssertTrue(WatchAvailability.effectiveInstalled(
            reportedInstalled: true,
            reachable: false,
            hasReceivedLiveWatchTraffic: false
        ))
    }

    func testCompletedWatchTurnPermanentlySuppressesAllReaderWatchPrompts() {
        for step in [OnboardingFlow.Step.watchIntro, .choosePublication, .reader, .completed] {
            for availability in [WatchAvailability.appNotInstalled, .unreachable, .ready] {
                XCTAssertFalse(
                    WatchGuidePresentationPolicy.shouldShow(
                        isPhone: true,
                        onboardingStep: step,
                        availability: availability,
                        installReminderDismissed: false,
                        hasCompletedWatchTurn: true
                    ),
                    "Should stay hidden once Watch has turned a page (\(step), \(availability))"
                )
            }
        }
    }

    func testOnboardingGuideIgnoresLongTermReminderDismissal() {
        XCTAssertTrue(
            WatchGuidePresentationPolicy.shouldShow(
                isPhone: true,
                onboardingStep: .reader,
                availability: .ready,
                installReminderDismissed: true
            )
        )
    }

    func testGuideNeverShowsOnIPad() {
        XCTAssertFalse(
            WatchGuidePresentationPolicy.shouldShow(
                isPhone: false,
                onboardingStep: .reader,
                availability: .ready,
                installReminderDismissed: false
            )
        )
    }

    func testReminderDismissalPersistsUntilReset() {
        let suiteName = "WatchInstallReminderPolicyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = WatchInstallReminderStore(defaults: defaults)
        XCTAssertFalse(store.isDismissed)

        store.dismiss()
        XCTAssertTrue(WatchInstallReminderStore(defaults: defaults).isDismissed)

        store.reset()
        XCTAssertFalse(WatchInstallReminderStore(defaults: defaults).isDismissed)
    }

    func testVisualReaderUsesOnboardingProgressAndPersistentReminderState() throws {
        let source = try Self.visualReaderSource()

        let guideEntry = try Self.requiredLine("private func reconcileOnboardingWatchGuide()", in: source)
        let progressRead = try Self.requiredLine(
            "OnboardingProgressStore().load(platform: .iPhone)",
            in: source,
            startingAfter: guideEntry
        )
        let policyCall = try Self.requiredLine(
            "WatchGuidePresentationPolicy.shouldShow(",
            in: source,
            startingAfter: progressRead
        )
        let reminderState = try Self.requiredLine(
            "installReminderDismissed: watchInstallReminderStore.isDismissed",
            in: source,
            startingAfter: policyCall
        )

        XCTAssertGreaterThan(progressRead, guideEntry)
        XCTAssertGreaterThan(policyCall, progressRead)
        XCTAssertGreaterThan(reminderState, policyCall)
    }

    func testSkippingWatchGuideCompletesOnboardingAndOnlyDismissesMissingAppReminder() throws {
        let source = try Self.visualReaderSource()

        let dismissEntry = try Self.requiredLine("private func dismissOnboardingWatchGuide()", in: source)
        let finish = try Self.requiredLine("flow.finish()", in: source, startingAfter: dismissEntry)
        let save = try Self.requiredLine("progressStore.save(flow)", in: source, startingAfter: finish)
        let missingAppCheck = try Self.requiredLine(
            "if availability == .appNotInstalled",
            in: source,
            startingAfter: save
        )
        let persistDismissal = try Self.requiredLine(
            "watchInstallReminderStore.dismiss()",
            in: source,
            startingAfter: missingAppCheck
        )

        XCTAssertGreaterThan(finish, dismissEntry)
        XCTAssertGreaterThan(save, finish)
        XCTAssertGreaterThan(missingAppCheck, save)
        XCTAssertGreaterThan(persistDismissal, missingAppCheck)
        XCTAssertNil(
            Self.range(of: "availability == .appNotInstalled || availability == .unpaired", in: source),
            "An unpaired Watch must not poison a future missing-app reminder."
        )
    }

    func testLeavingMissingAppStateResetsLongTermReminderDismissal() throws {
        let source = try Self.visualReaderSource()

        let guideEntry = try Self.requiredLine("private func reconcileOnboardingWatchGuide()", in: source)
        let stateChangeCheck = try Self.requiredLine(
            "if availability != .appNotInstalled",
            in: source,
            startingAfter: guideEntry
        )
        let reset = try Self.requiredLine(
            "watchInstallReminderStore.reset()",
            in: source,
            startingAfter: stateChangeCheck
        )

        XCTAssertGreaterThan(reset, stateChangeCheck)
    }

    func testReaderUsesDifferentDismissCopyForOnboardingAndLongTermReminder() throws {
        let source = try Self.visualReaderSource()

        let presentEntry = try Self.requiredLine("private func presentOnboardingWatchGuide()", in: source)
        let dismissTitle = try Self.requiredLine(
            "let dismissTitle: LocalizedStringKey = flow.step == .reader",
            in: source,
            startingAfter: presentEntry
        )
        let onboardingCopy = try Self.requiredLine(
            "\"onboarding_watch_skip\"",
            in: source,
            startingAfter: dismissTitle
        )
        let longTermCopy = try Self.requiredLine(
            "\"close_button\"",
            in: source,
            startingAfter: onboardingCopy
        )

        XCTAssertGreaterThan(onboardingCopy, dismissTitle)
        XCTAssertGreaterThan(longTermCopy, onboardingCopy)
    }

    func testPhoneRemoteControlsStayInTheRemoteHub() throws {
        let settings = try Self.watchSettingsSource()
        let hub = try Self.source(named: "Sources/Me/RemoteHubView.swift")
        let remote = try Self.source(named: "Sources/Me/PhoneControlView.swift")
        for action in ["NearbyIPadSelectionView(", "PhoneControlView(", "sendPhoneControlCommand("] {
            XCTAssertFalse(settings.contains(action), action)
        }
        XCTAssertTrue(hub.contains("NearbyIPadSelectionView("))
        XCTAssertTrue(hub.contains("PhoneControlView("))
        XCTAssertFalse(hub.contains("sendPhoneControlCommand("))
        XCTAssertTrue(remote.contains("sendPhoneControlCommand("))
    }

    func testWatchSettingsIsStableRecoverySurfaceForAllWatchStates() throws {
        let source = try Self.watchSettingsSource()

        let statusSection = try Self.requiredLine("private var deviceChainSection", in: source)
        let availabilitySwitch = try Self.requiredLine(
            "switch watchService.watchAvailability",
            in: source,
            startingAfter: statusSection
        )

        XCTAssertGreaterThan(availabilitySwitch, statusSection)
        for key in [
            "onboarding_watch_unpaired_title",
            "onboarding_watch_install_title",
            "onboarding_watch_open_title",
            "onboarding_watch_ready_title",
        ] {
            XCTAssertNotNil(Self.range(of: key, in: source))
        }
        XCTAssertNotNil(Self.range(of: "watchService.activate()", in: source))

        XCTAssertNil(
            Self.range(of: "watchAppURL", in: source),
            "Watch Settings must not offer a dead open-Watch-app action."
        )
    }

    func testInstallGuidanceCopyIsLocalizedForSupportedLanguages() throws {
        let expected: [String: String] = [
            "en": "Open the Watch app on your iPhone, find PagePilot under Available Apps, and install it.",
            "zh-Hans": "打开 iPhone 上的 Watch App，在「可用 App」中找到 PagePilot 并安装。",
            "de": "Öffnen Sie die Watch-App auf Ihrem iPhone und installieren Sie PagePilot unter „Verfügbare Apps“.",
            "es": "Abre la app Watch en tu iPhone e instala PagePilot desde «Apps disponibles».",
            "fr": "Ouvrez l’app Watch sur votre iPhone et installez PagePilot depuis « Apps disponibles ».",
        ]

        for (language, detail) in expected {
            let bundleURL = try XCTUnwrap(
                Bundle.main.url(forResource: language, withExtension: "lproj"),
                "Missing localization bundle for \(language)"
            )
            let bundle = try XCTUnwrap(Bundle(url: bundleURL))

            XCTAssertEqual(
                bundle.localizedString(forKey: "onboarding_watch_install_detail", value: nil, table: nil),
                detail,
                "\(language) install detail"
            )
        }
    }

    func testWatchSuccessObserverIsScopedToGuideLifetime() throws {
        let source = try Self.visualReaderSource()

        let property = try Self.requiredLine(
            "private var onboardingWatchSuccessCancellable: AnyCancellable?",
            in: source
        )
        let subscription = try Self.requiredLine(
            "onboardingWatchSuccessCancellable = NotificationCenter.default.publisher(for: .watchPageTurnDidSucceed)",
            in: source,
            startingAfter: property
        )
        let removal = try Self.requiredLine(
            "private func removeOnboardingWatchGuide()",
            in: source
        )
        let cancellation = try Self.requiredLine(
            "onboardingWatchSuccessCancellable?.cancel()",
            in: source,
            startingAfter: removal
        )

        XCTAssertGreaterThan(subscription, property)
        XCTAssertGreaterThan(cancellation, removal)
    }

    func testReaderOpeningRejectsLateImportCompletions() throws {
        let source = try Self.source(named: "iPhone/OnboardingView.swift")

        XCTAssertGreaterThanOrEqual(
            Self.occurrences(of: "guard !hasFinished, !isOpeningReader else { return }", in: source),
            2,
            "External files and publication selection must stop once Reader opening begins."
        )
        XCTAssertGreaterThanOrEqual(
            Self.occurrences(of: "guard !Task.isCancelled, !hasFinished, !isOpeningReader else { return }", in: source),
            1,
            "Async import completions must not overwrite the publication captured for Reader opening."
        )
    }

    func testCollapsedWatchGuideDismissTargetMeetsTouchMinimum() throws {
        let source = try Self.source(named: "Sources/Reader/Common/OnboardingWatchGuideView.swift")
        let collapsedGuide = try Self.requiredLine("private var collapsedGuide", in: source)
        let dismissTarget = try Self.requiredLine(
            ".frame(width: 44, height: 44)",
            in: source,
            startingAfter: collapsedGuide
        )

        XCTAssertGreaterThan(dismissTarget, collapsedGuide)
    }

    func testPageTurnDevicesExposeThreeCleanEntriesAndCoexistingInputs() {
        XCTAssertEqual(PageTurnDevice.allCases, [.watch, .keys, .remote])
        let devices = PageTurnDevices(
            isReceiver: false,
            watch: .ready,
            keysEnabled: true,
            phoneLinked: true
        )
        XCTAssertEqual(devices.summary.count, 2)
        XCTAssertTrue(devices.summary.contains(NSLocalizedString("home_watch_ready", comment: "")))
        XCTAssertTrue(devices.summary.contains(devices.detail(for: .remote)))
        XCTAssertEqual(devices.detail(for: .keys), NSLocalizedString("turn_device_test_keys", comment: ""))

        let tablet = PageTurnDevices(
            isReceiver: true,
            watch: .unsupported,
            keysEnabled: false,
            phoneLinked: false
        )
        XCTAssertTrue(tablet.summary.isEmpty)
        XCTAssertFalse(tablet.watchReady)
        XCTAssertEqual(tablet.detail(for: .remote), NSLocalizedString("turn_device_receive", comment: ""))
        XCTAssertEqual(tablet.detail(for: .watch), NSLocalizedString("turn_device_watch_relay", comment: ""))
        XCTAssertEqual(tablet.detail(for: .keys), NSLocalizedString("settings_status_off", comment: ""))
    }

    @MainActor
    func testDevicePickerFitsNarrowWindowsAndIncludesLightAndDarkArtwork() {
        for asset in PageTurnDevice.allCases.map(\.image) {
            for style: UIUserInterfaceStyle in [.light, .dark] {
                XCTAssertNotNil(UIImage(named: asset, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: style)), asset)
            }
        }
        for size: DynamicTypeSize in [.large, .accessibility2] {
            let host = UIHostingController(rootView: PageTurnDeviceList { _ in }.dynamicTypeSize(size))
            for width: CGFloat in [284, 339, 544] {
                let measured = host.sizeThatFits(in: CGSize(width: width, height: 4000))
                XCTAssertLessThanOrEqual(measured.width, width + 1)
                XCTAssertGreaterThanOrEqual(measured.height, 44 * 3)
            }
        }
    }

    func testGuideTopicsAndLocalizationKeysExistAcrossAllLocales() {
        XCTAssertEqual(PageTurnGuideTopic.allCases, [.watch, .remoteControl, .accessories, .readerGestures])
        let requiredKeys = [
            "done_button",
            "settings_status_off",
            "turn_devices_title",
            "turn_devices_hint",
            "turn_device_keys",
            "turn_device_remote",
            "turn_device_remote_linked",
            "turn_device_receive",
            "remote_tab",
            "guide_sheet_title",
            "guide_tab_watch",
            "guide_tab_remote",
            "guide_tab_accessories",
            "guide_tab_gestures",
            "guide_settings_row_subtitle",
            "guide_remote_step3_title",
            "guide_remote_step3_detail",
            "guide_accessories_title",
            "guide_accessories_subtitle",
            "guide_accessories_step1_title",
            "guide_accessories_step2_title",
            "guide_accessories_step3_title",
            "guide_gestures_excerpt_3",
            "guide_gestures_step3_detail",
        ]
        let bundle = Bundle(for: WatchPageTurnService.self)
        for locale in ["en", "zh-Hans", "de", "es", "fr"] {
            guard let path = bundle.path(forResource: "Localizable", ofType: "strings", inDirectory: "\(locale).lproj"),
                  let dict = NSDictionary(contentsOfFile: path) as? [String: String] else {
                XCTFail("Missing Localizable.strings for \(locale)")
                continue
            }
            for key in requiredKeys {
                XCTAssertNotNil(dict[key], "Missing key \(key) in \(locale)")
                XCTAssertFalse(dict[key]?.isEmpty ?? true, "Empty key \(key) in \(locale)")
            }
        }
    }

    private func shouldShow(
        step: OnboardingFlow.Step,
        availability: WatchAvailability
    ) -> Bool {
        WatchGuidePresentationPolicy.shouldShow(
            isPhone: true,
            onboardingStep: step,
            availability: availability,
            installReminderDismissed: false
        )
    }

    private static func visualReaderSource() throws -> String {
        try Self.source(named: "Sources/Reader/Common/VisualReaderViewController.swift")
    }

    private static func watchSettingsSource() throws -> String {
        try Self.source(named: "Sources/Me/WatchSettingsView.swift")
    }

    private static func source(named path: String) throws -> String {
        let repositoryURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repositoryURL.appendingPathComponent(path),
            encoding: .utf8
        )
    }

    private static func occurrences(of substring: String, in source: String) -> Int {
        var count = 0
        var searchStart = source.startIndex
        while let match = source.range(of: substring, range: searchStart..<source.endIndex) {
            count += 1
            searchStart = match.upperBound
        }
        return count
    }

    private static func requiredLine(
        _ line: String,
        in source: String,
        startingAfter offset: Int = 0,
        file: StaticString = #filePath,
        lineNumber: UInt = #line
    ) throws -> Int {
        guard let position = self.range(of: line, in: source, startingAfter: offset) else {
            XCTFail("Required source boundary is missing: \(line)", file: file, line: lineNumber)
            return offset
        }
        return position
    }

    private static func range(of line: String, in source: String, startingAfter offset: Int = 0) -> Int? {
        guard offset <= source.utf16.count else { return nil }
        let start = String.Index(utf16Offset: offset, in: source)
        guard let match = source.range(of: line, range: start..<source.endIndex) else {
            return nil
        }
        let position = match.lowerBound.utf16Offset(in: source)
        return position > offset ? position : nil
    }
}
