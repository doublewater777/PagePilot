//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumShared
import UIKit
import XCTest
@testable import PagePilot

final class OnboardingFlowTests: XCTestCase {
    func testTourPagesRespectDeviceAndSavedProgress() {
        var phone = OnboardingFlow(platform: .iPhone)
        XCTAssertEqual(Array(phone.tourPages), [0, 1, 2])
        phone.didFinishWatchIntro()
        XCTAssertEqual(Array(phone.tourPages), [2])
        XCTAssertEqual(Array(OnboardingFlow(platform: .iPad).tourPages), [0, 1, 2])
    }

    func testFinishingTheTourDoesNotChooseABook() {
        for platform in [OnboardingFlow.Platform.iPhone, .iPad] {
            var flow = OnboardingFlow(platform: platform)
            flow.finish()
            XCTAssertNil(flow.publication)
            XCTAssertEqual(flow.step, .completed)
        }
    }

    func testWatchIsFirstOnBothPlatforms() {
        let controls = TourControl.options(for: .iPad)
        XCTAssertEqual(TourControl.options(for: .iPhone), [.watch, .phone, .volume, .clicker])
        XCTAssertEqual(Set(controls), Set(TourControl.allCases))
        XCTAssertEqual(controls.count, TourControl.allCases.count)
        XCTAssertEqual(controls.first, .watch)
        XCTAssertEqual(TourControl.watch.hint(for: .iPad), "tour_tablet_watch")
        XCTAssertEqual(TourControl.phone.hint(for: .iPad), "tour_tablet_phone")
    }

    func testTourNamesProOnlyWhereItIsNeeded() {
        XCTAssertNil(TourControl.watch.proNote(for: .iPhone))
        XCTAssertNotNil(TourControl.watch.proNote(for: .iPad))
        for platform in [OnboardingFlow.Platform.iPhone, .iPad] {
            XCTAssertNotNil(TourControl.phone.proNote(for: platform))
            XCTAssertNil(TourControl.volume.proNote(for: platform))
            XCTAssertNil(TourControl.clicker.proNote(for: platform))
        }
    }

    func testEveryPaintingIsBundled() {
        let turning = [OnboardingFlow.Platform.iPhone, .iPad].flatMap { platform in
            TourControl.allCases.map { $0.painting(for: platform) }
        }
        for name in ["TourBed", "TourBedPad", "TourDays", "DeskWelcome", "DeskStand", "ShelfBoard", "LibraryGarden",
                     "JournalWall", "StatsDesk", "PaywallStudy", "ImportParcel"] + turning {
            XCTAssertNotNil(UIImage(named: name), name)
        }
    }

    func testChineseTitlesUseTheBundledSongFace() throws {
        let font = try XCTUnwrap(UIFont(name: "PagePilotSong-ExtraBold", size: 34)) as CTFont
        let url = try XCTUnwrap(Bundle.main.url(forResource: "zh-Hans", withExtension: "lproj"))
        let bundle = try XCTUnwrap(Bundle(url: url))
        // Keep in step with TITLE_KEYS and NUMBERS in scripts/make-title-font.py.
        let titles = [
            "onboarding_tour_page1_title", "onboarding_tour_page2_title", "onboarding_tour_page3_title",
            "onboarding_activation_title", "desk_title", "desk_bookshelf_section", "public_library_tab", "public_library_headline", "remote_tab",
            "turn_watch_title", "turn_phone_title", "turn_phone_title_mac", "turn_volume_title", "turn_clicker_title", "turn_screens_title",
            "remote_find_title", "remote_found_title", "remote_none_title", "remote_connecting_title", "remote_lost_title",
            "remote_book_title", "remote_restore_title", "turn_connect_watch", "turn_connect_iphone", "ipad_page_turn_phone_linked",
            "journal_title", "journal_streak_format", "journal_month_days_format", "journal_first_day_title", "journal_quote_box_title",
            "journal_habit_under_minute", "stats_hours_minutes", "stats_minutes", "stats_hour_sentence", "stats_locked_title", "stats_empty_title",
            "paywall_title", "paywall_ipad_watch_title", "paywall_cloud_sync_title", "paywall_book_limit_title",
            "paywall_notes_limit_title", "paywall_post_reading_title", "paywall_finished_title", "paywall_days_title",
            "paywall_ended_title", "paywall_success_title", "rescue_offer_title", "add_content_sheet_title",
        ].map { bundle.localizedString(forKey: $0, value: nil, table: nil) }
        for title in titles + ["0123456789一二三四五六七八九十月凌清晨早上中下午晚点"] {
            var glyphs = [CGGlyph](repeating: 0, count: title.utf16.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font, Array(title.utf16), &glyphs, glyphs.count),
                          "\(title) has new characters, run scripts/make-title-font.py")
        }
    }

    func testInitialStepIsWatchIntroOnIPhone() {
        let flow = OnboardingFlow(platform: .iPhone)
        XCTAssertEqual(flow.step, .watchIntro)
    }

    func testInitialStepIsChoosePublicationOnIPad() {
        let flow = OnboardingFlow(platform: .iPad)
        XCTAssertEqual(flow.step, .choosePublication)
    }

    func testWatchIntroAdvancesToChoosePublicationOnIPhone() {
        var flow = OnboardingFlow(platform: .iPhone)
        XCTAssertEqual(flow.step, .watchIntro)

        flow.didFinishWatchIntro()

        XCTAssertEqual(flow.step, .choosePublication)
    }

    func testWatchIntroContinueIsIgnoredOutsideWatchIntroStep() {
        var flow = OnboardingFlow(platform: .iPad)
        XCTAssertEqual(flow.step, .choosePublication)

        flow.didFinishWatchIntro()

        XCTAssertEqual(flow.step, .choosePublication)
    }

    func testChoosingPublicationAdvancesDirectlyToReaderOnIPhone() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        XCTAssertEqual(flow.step, .choosePublication)

        flow.didChoosePublication(bookID: 42, source: .user)

        XCTAssertEqual(flow.step, .reader)
        XCTAssertEqual(flow.publication, .init(bookID: 42, source: .user))
        XCTAssertNil(flow.controlTarget)
    }

    func testSamplePublicationUsesSameAutomaticRoutingFlow() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()

        flow.didChoosePublication(bookID: 7, source: .sample)

        XCTAssertEqual(flow.step, .reader)
        XCTAssertEqual(flow.publication, .init(bookID: 7, source: .sample))
        XCTAssertNil(flow.controlTarget)
    }

    func testImportedPublicationAdvancesToReaderOnIPad() {
        var flow = OnboardingFlow(platform: .iPad)
        XCTAssertEqual(flow.step, .choosePublication)

        flow.didChoosePublication(bookID: 42, source: .user)

        XCTAssertEqual(flow.step, .reader)
    }

    func testLegacyIPhoneTargetSelectionNoLongerChangesRouting() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        flow.didChoosePublication(bookID: 42, source: .user)

        let effect = flow.didChooseControlTarget(.iPhone, hasProAccess: false)

        XCTAssertEqual(effect, .none)
        XCTAssertEqual(flow.step, .reader)
        XCTAssertNil(flow.controlTarget)
    }

    func testLegacyIPadTargetSelectionNoLongerShowsPaywall() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        flow.didChoosePublication(bookID: 42, source: .user)

        let effect = flow.didChooseControlTarget(.iPad, hasProAccess: false)

        XCTAssertEqual(effect, .none)
        XCTAssertEqual(flow.step, .reader)
        XCTAssertNil(flow.controlTarget)
    }

    func testSkippingLegacyControlTargetKeepsCollapsedWatchGuideEntry() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        flow.didChoosePublication(bookID: 42, source: .user)

        flow.skipControlTarget()

        XCTAssertEqual(flow.step, .reader)
        XCTAssertNil(flow.controlTarget)
        XCTAssertTrue(flow.shouldShowWatchGuide)
    }

    func testIPadPlatformReaderDoesNotShowWatchGuide() {
        var flow = OnboardingFlow(platform: .iPad)
        flow.didChoosePublication(bookID: 42, source: .user)

        XCTAssertEqual(flow.step, .reader)
        XCTAssertFalse(flow.shouldShowWatchGuide)
    }

    func testSuccessfulWatchPageTurnCompletesActivation() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        flow.didChoosePublication(bookID: 42, source: .user)

        flow.didCompleteWatchPageTurn()

        XCTAssertTrue(flow.isWatchSetupComplete)
        XCTAssertEqual(flow.step, .completed)
        XCTAssertTrue(
            flow.shouldShowWatchGuide,
            "Completing onboarding does not silence device-state Watch guidance."
        )
    }

    func testProgressStoreRestoresAutomaticReaderFlow() {
        let suiteName = "OnboardingFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = OnboardingProgressStore(defaults: defaults)
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        flow.didChoosePublication(bookID: 42, source: .user)

        store.save(flow)

        XCTAssertEqual(store.load(platform: .iPhone), flow)
    }

    func testNormalizedForAutomaticRoutingPreservesWatchIntro() {
        let flow = OnboardingFlow(platform: .iPhone)
        XCTAssertEqual(flow.step, .watchIntro)

        let normalized = flow.normalizedForAutomaticRouting()
        XCTAssertEqual(normalized.step, .watchIntro)
    }

    func testProgressStoreRestoresWatchIntroStepOnRelaunch() {
        let suiteName = "OnboardingFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = OnboardingProgressStore(defaults: defaults)
        let flow = OnboardingFlow(platform: .iPhone)
        XCTAssertEqual(flow.step, .watchIntro)

        store.save(flow)

        let restored = store.load(platform: .iPhone)
        XCTAssertEqual(restored.step, .watchIntro)
    }

    func testProgressStoreRestoresChoosePublicationStepOnRelaunch() {
        let suiteName = "OnboardingFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = OnboardingProgressStore(defaults: defaults)
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        XCTAssertEqual(flow.step, .choosePublication)

        store.save(flow)

        let restored = store.load(platform: .iPhone)
        XCTAssertEqual(restored.step, .choosePublication)
    }

    func testWatchIntroCopyIsLocalizedForSupportedLanguages() throws {
        let expectedKeys = [
            "onboarding_tour_page1_title", "onboarding_tour_page1_desc",
            "onboarding_tour_page2_title", "onboarding_tour_page3_title", "onboarding_tour_page3_desc",
            "tour_start", "tour_read_sample", "tour_watch_pro_note", "remote_receive_read",
            "onboarding_activation_title", "onboarding_activation_subtitle",
            "remote_find_line", "remote_found_line", "remote_lost_line", "remote_book_line", "remote_restore_line",
            "onboarding_watch_intro_title",
            "onboarding_watch_intro_subtitle",
            "onboarding_watch_intro_point1_title",
            "onboarding_watch_intro_point1_detail",
            "onboarding_watch_intro_point2_title",
            "onboarding_watch_intro_point2_detail",
            "onboarding_watch_intro_point3_title",
            "onboarding_watch_intro_point3_detail",
            "onboarding_watch_intro_cta",
        ] + TourControl.allCases.flatMap { [$0.hint(for: .iPhone), $0.hint(for: .iPad), $0.shortLabelKey] } + [
            "guide_reader_floating_hint",
        ]
        for language in ["en", "zh-Hans", "de", "es", "fr"] {
            let bundleURL = try XCTUnwrap(Bundle.main.url(forResource: language, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: bundleURL))
            for key in expectedKeys {
                let localized = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(localized, key, "Missing translation for \(key) in \(language)")
                XCTAssertFalse(localized.isEmpty, "Empty translation for \(key) in \(language)")
            }
        }
    }

    func testOnboardingAndRemoteLocalizationFollowsSelectedAppLanguage() {
        let previous = AppAppearancePreferences.language
        defer { AppAppearancePreferences.language = previous }
        AppAppearancePreferences.configureLocalization()

        AppAppearancePreferences.language = .simplifiedChinese
        XCTAssertEqual(NSLocalizedString("onboarding_tour_skip", comment: ""), "跳过")
        XCTAssertEqual(NSLocalizedString("tour_control_label_volume", comment: ""), "音量键")
        XCTAssertEqual(AppAppearancePreferences.locale.identifier, "zh-Hans")

        AppAppearancePreferences.language = .french
        XCTAssertEqual(NSLocalizedString("onboarding_tour_skip", comment: ""), "Passer")
        XCTAssertEqual(NSLocalizedString("tour_control_label_clicker", comment: ""), "Télécommande")
        XCTAssertEqual(AppAppearancePreferences.locale.identifier, "fr")

        AppAppearancePreferences.language = .english
        XCTAssertEqual(NSLocalizedString("onboarding_tour_skip", comment: ""), "Skip")
    }

    func testExplicitFinishEndsTheFlowWithoutWatchActivation() {
        var flow = OnboardingFlow(platform: .iPhone)

        flow.finish()

        XCTAssertEqual(flow.step, .completed)
        XCTAssertFalse(flow.isWatchSetupComplete)
    }

    func testResetRemovesSavedProgress() {
        let suiteName = "OnboardingFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = OnboardingProgressStore(defaults: defaults)
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didFinishWatchIntro()
        flow.didChoosePublication(bookID: 42, source: .user)
        store.save(flow)

        store.reset()

        XCTAssertEqual(store.load(platform: .iPhone).step, .watchIntro)
        XCTAssertEqual(store.load(platform: .iPad).step, .choosePublication)
    }

    func testSamplePublicationCreatesMultiChapterEPUB() async throws {
        let url = try await OnboardingSamplePublication.makeURL()
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(url.pathExtension, "epub")
        XCTAssertGreaterThan(OnboardingSamplePublication.chapterCount, 1)
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 0)
    }

    func testSampleBookDetectionDistinguishesSampleFromUserBooks() throws {
        let sampleURL = try XCTUnwrap(AnyURL(string: "file:///tmp/sample.epub"))
        let userURL = try XCTUnwrap(AnyURL(string: "file:///tmp/user.epub"))
        let sampleBook = Book(
            identifier: OnboardingSamplePublication.identifier,
            title: "PagePilot Sample",
            type: "application/epub+zip",
            url: sampleURL
        )
        let userBook = Book(
            identifier: "urn:uuid:user-book-1",
            title: "Dune",
            type: "application/epub+zip",
            url: userURL
        )

        XCTAssertTrue(OnboardingSamplePublication.isSampleBook(sampleBook))
        XCTAssertFalse(OnboardingSamplePublication.isSampleBook(userBook))
        XCTAssertFalse(OnboardingSamplePublication.hasRealUserBook(in: []))
        XCTAssertFalse(OnboardingSamplePublication.hasRealUserBook(in: [sampleBook]))
        XCTAssertTrue(OnboardingSamplePublication.hasRealUserBook(in: [sampleBook, userBook]))
    }

    func testOnboardingAppIconAssetIsFullBleedWithoutWhiteCorners() throws {
        let image = try XCTUnwrap(UIImage(named: "PagePilotAppIcon"))
        let cgImage = try XCTUnwrap(image.cgImage)
        XCTAssertGreaterThanOrEqual(cgImage.width, 64)
        XCTAssertEqual(cgImage.width, cgImage.height)

        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(
            CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let corners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: cgImage.width - 1, y: 0),
            CGPoint(x: 0, y: cgImage.height - 1),
            CGPoint(x: cgImage.width - 1, y: cgImage.height - 1),
        ]
        for corner in corners {
            context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
            if let cropped = cgImage.cropping(to: CGRect(origin: corner, size: CGSize(width: 1, height: 1))) {
                context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertEqual(pixel[3], 255, "Corner \(corner) should be opaque")
            XCTAssertFalse(
                pixel[0] > 200 && pixel[1] > 200 && pixel[2] > 200,
                "Corner \(corner) should not be white, got RGB(\(pixel[0]), \(pixel[1]), \(pixel[2]))"
            )
        }
    }
}
