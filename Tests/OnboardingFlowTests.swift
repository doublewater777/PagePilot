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
            "paywall_ended_title", "paywall_success_title", "rescue_offer_title", "welcome_offer_title",
            "paywall_ai_picker_title", "add_content_sheet_title",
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
            "remote_find_line", "remote_found_line", "remote_none_line", "remote_lost_line", "remote_book_line", "remote_restore_line",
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
        let suiteName = "OnboardingFlowTests.Language.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("fr", forKey: AppAppearancePreferences.Keys.language)
        AppAppearancePreferences.configureLocalization(defaults: defaults)
        XCTAssertNil(
            defaults.string(forKey: AppAppearancePreferences.Keys.language),
            "configureLocalization should clear legacy in-app language override so Apple's native per-app language governs."
        )

        XCTAssertEqual(
            AppAppearancePreferences.resolvedLanguage(preferredLocalizations: ["zh-Hans"], fallbackLanguages: ["en-US"]),
            .simplifiedChinese
        )
        XCTAssertEqual(
            AppAppearancePreferences.resolvedLanguage(preferredLocalizations: ["en"], fallbackLanguages: ["zh-Hans-CN"]),
            .english
        )
        XCTAssertEqual(
            AppAppearancePreferences.resolvedLanguage(preferredLocalizations: ["fr-FR"], fallbackLanguages: ["en-US"]),
            .french
        )
        XCTAssertEqual(
            AppAppearancePreferences.resolvedLanguage(preferredLocalizations: ["de-DE"], fallbackLanguages: ["en-US"]),
            .german
        )
        XCTAssertEqual(
            AppAppearancePreferences.resolvedLanguage(preferredLocalizations: ["es-MX"], fallbackLanguages: ["en-US"]),
            .spanish
        )
    }

    func testPageTurnAutoTurnShortcutsAndHistoryCopyAreLocalizedInAllLanguages() throws {
        let keys = [
            "settings_language",
            "reader_bar_auto_turn",
            "turn_auto_adaptive",
            "turn_auto_hint",
            "turn_auto_line",
            "auto_turn_sleep_timer",
            "auto_turn_sleep_off",
            "auto_turn_sleep_minutes_format",
            "auto_turn_seconds_per_page_format",
            "settings_shortcuts_title",
            "shortcuts_guide_headline",
            "shortcuts_guide_subtitle",
            "shortcuts_guide_section_ideas",
            "shortcuts_idea_continue_title",
            "shortcuts_idea_bedtime_title",
            "shortcuts_idea_quotes_title",
            "shortcuts_guide_footer",
            "reading_history_title",
            "reading_history_empty_title",
            "reading_history_watch_turns",
            "reading_history_watch_none",
            "reading_pace_estimate_title",
            "reading_pace_remaining_format",
            "quote_postcard_kicker",
        ]
        for language in ["en", "zh-Hans", "de", "es", "fr"] {
            let bundleURL = try XCTUnwrap(Bundle.main.url(forResource: language, withExtension: "lproj"))
            let bundle = try XCTUnwrap(Bundle(url: bundleURL))
            for key in keys {
                let localized = bundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertNotEqual(localized, key, "Missing translation for \(key) in \(language)")
                XCTAssertFalse(localized.isEmpty, "Empty translation for \(key) in \(language)")
            }
            if language == "zh-Hans" {
                XCTAssertNotEqual(
                    bundle.localizedString(forKey: "quote_postcard_kicker", value: nil, table: nil),
                    "EXCERPT · PAGEPILOT"
                )
            }
        }
    }

    func testZhHansSampleBookCopyContainsNoOPDSOrPublicLibraryMention() throws {
        let bundleURL = try XCTUnwrap(Bundle.main.url(forResource: "zh-Hans", withExtension: "lproj"))
        let bundle = try XCTUnwrap(Bundle(url: bundleURL))
        for key in [
            "onboarding_sample_title",
            "onboarding_sample_chapter1_body",
            "onboarding_sample_chapter2_body",
            "onboarding_sample_chapter3_body",
            "onboarding_sample_chapter4_body",
        ] {
            let text = bundle.localizedString(forKey: key, value: nil, table: "Onboarding")
            XCTAssertFalse(text.localizedCaseInsensitiveContains("opds"), "\(key) in zh-Hans must not mention OPDS")
            XCTAssertFalse(text.contains("公开书库"), "\(key) in zh-Hans must not mention 公开书库")
        }
        let chapter3 = bundle.localizedString(forKey: "onboarding_sample_chapter3_body", value: nil, table: "Onboarding")
        XCTAssertTrue(chapter3.contains("WebDAV"))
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

    func testInitialSampleSeedPreSeedsOnFreshInstallAndSkipsExistingUsers() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("SeedTest_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = try PagePilot.Database(file: tmpDir.appendingPathComponent("seed.db"))
        let repo = BookRepository(db: db)

        // 1. Existing v2.0.3 upgrading user who deleted all books (`hasSeenOnboarding == true`, empty DB): must NOT seed!
        let existingSuite = "OnboardingFlowTests.Existing.\(UUID().uuidString)"
        let existingDefaults = UserDefaults(suiteName: existingSuite)!
        defer { existingDefaults.removePersistentDomain(forName: existingSuite) }
        existingDefaults.set(true, forKey: OnboardingSamplePublication.hasSeenOnboardingKey)

        var existingSeedCalls = 0
        await OnboardingSamplePublication.seedInitialSampleBookIfNeeded(
            books: repo,
            defaults: existingDefaults,
            lastReadIds: []
        ) { _ in
            existingSeedCalls += 1
        }
        XCTAssertEqual(existingSeedCalls, 0)
        XCTAssertTrue(existingDefaults.bool(forKey: OnboardingSamplePublication.initialSeedDoneKey))

        // 2. Genuine fresh install (`!hasSeenOnboarding`, empty DB, empty `lastReadIds`): seeds once and is idempotent!
        let freshSuite = "OnboardingFlowTests.Fresh.\(UUID().uuidString)"
        let freshDefaults = UserDefaults(suiteName: freshSuite)!
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }

        var freshSeedCalls = 0
        await OnboardingSamplePublication.seedInitialSampleBookIfNeeded(
            books: repo,
            defaults: freshDefaults,
            lastReadIds: []
        ) { url in
            freshSeedCalls += 1
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            _ = try await repo.add(
                Book(
                    identifier: OnboardingSamplePublication.identifier,
                    title: OnboardingSamplePublication.currentLocalizedTitle,
                    type: "application/epub+zip",
                    url: AnyURL(string: "sample.epub")!
                )
            )
        }
        XCTAssertEqual(freshSeedCalls, 1)
        XCTAssertTrue(freshDefaults.bool(forKey: OnboardingSamplePublication.initialSeedDoneKey))
        XCTAssertTrue(freshDefaults.bool(forKey: OnboardingSamplePublication.migratedV3Key))

        await OnboardingSamplePublication.seedInitialSampleBookIfNeeded(
            books: repo,
            defaults: freshDefaults,
            lastReadIds: []
        ) { _ in
            freshSeedCalls += 1
        }
        XCTAssertEqual(freshSeedCalls, 1)
    }

    func testLegacySampleBookMigrationUpdatesTitleAndEPUBPreservingUserProgressAndNotes() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("MigrateV3_\(UUID().uuidString)")
        let docsDir = tmpDir.appendingPathComponent("Documents", isDirectory: true)
        let coversDir = tmpDir.appendingPathComponent("Covers", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let oldEPUB = docsDir.appendingPathComponent("PagePilot-Sample-Old.epub")
        try Data("legacy-v2-epub".utf8).write(to: oldEPUB)

        let db = try PagePilot.Database(file: tmpDir.appendingPathComponent("migrate.db"))
        let repo = BookRepository(db: db)
        let bookmarksRepo = BookmarkRepository(db: db)
        let highlightsRepo = HighlightRepository(db: db)

        let locator = try XCTUnwrap(Locator(
            href: AnyURL(string: "OEBPS/chapter2.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: 0.5, totalProgression: 0.42)
        ))
        let originalCreated = Date(timeIntervalSince1970: 1_700_000_000)
        let originalUpdated = Date(timeIntervalSince1970: 1_700_050_000)
        let legacyBook = Book(
            identifier: OnboardingSamplePublication.identifier,
            title: "PagePilot 样书",
            authors: "Unknown",
            type: "application/epub+zip",
            url: AnyURL(string: "PagePilot-Sample-Old.epub")!,
            locator: locator,
            created: originalCreated,
            syncID: "book-legacy-sample-sync-id",
            updatedAt: originalUpdated,
            needsSync: false,
            contentNeedsSync: false
        )
        let bookId = try await repo.add(legacyBook)
        _ = try await bookmarksRepo.add(Bookmark(bookId: bookId, locator: locator))
        _ = try await highlightsRepo.add(Highlight(bookId: bookId, locator: locator, color: .yellow))

        let suite = "OnboardingFlowTests.MigrateV3.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        await OnboardingSamplePublication.migrateLegacySampleBookIfNeeded(
            books: repo,
            documentsDirectory: FileURL(url: docsDir)!,
            coversDirectory: FileURL(url: coversDir)!,
            defaults: defaults
        )

        XCTAssertTrue(defaults.bool(forKey: OnboardingSamplePublication.migratedV3Key))
        let migratedRow = try await repo.get(bookId)
        let migrated = try XCTUnwrap(migratedRow)
        XCTAssertEqual(migrated.id, bookId)
        XCTAssertEqual(migrated.title, OnboardingSamplePublication.currentLocalizedTitle)
        XCTAssertNotEqual(migrated.title, "PagePilot 样书")
        XCTAssertEqual(migrated.syncID, "book-legacy-sample-sync-id")
        XCTAssertEqual(migrated.progression, 0.42, accuracy: 0.0001)
        XCTAssertEqual(migrated.locator?.locations.totalProgression ?? 0, 0.42, accuracy: 0.0001)
        XCTAssertEqual(migrated.created.timeIntervalSince1970, originalCreated.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(migrated.updatedAt.timeIntervalSince1970, originalUpdated.timeIntervalSince1970, accuracy: 0.001)

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldEPUB.path), "Old v2.0.3 EPUB file should be replaced")
        let relative = try XCTUnwrap(RelativeURL(string: migrated.url))
        let newEPUB = try XCTUnwrap(FileURL(url: docsDir)?.resolve(relative)?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: newEPUB.path), "New v3 EPUB file should exist in Documents")
        XCTAssertGreaterThan(try Data(contentsOf: newEPUB).count, 100)

        let savedBookmarkCount = try await bookmarksRepo.count(for: bookId)
        let savedHighlights = try await highlightsRepo.allOnce(for: bookId)
        XCTAssertEqual(savedBookmarkCount, 1)
        XCTAssertEqual(savedHighlights.count, 1)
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

    func testDidFinishTourArmsFirstReaderActivationOnBothPlatforms() {
        for platform in [OnboardingFlow.Platform.iPhone, .iPad] {
            var flow = OnboardingFlow(platform: platform)
            flow.didFinishTour()

            XCTAssertEqual(flow.step, .reader)
            XCTAssertNil(flow.publication)
            XCTAssertNil(flow.controlTarget)
            XCTAssertFalse(flow.isWatchSetupComplete)
        }

        // On iPhone, arming `.reader` ensures WatchGuidePresentationPolicy greets paired Watch users on first read.
        var phone = OnboardingFlow(platform: .iPhone)
        phone.didFinishTour()
        for availability in [WatchAvailability.ready, .unreachable, .appNotInstalled] {
            XCTAssertTrue(
                WatchGuidePresentationPolicy.shouldShow(
                    isPhone: true,
                    onboardingStep: phone.step,
                    availability: availability,
                    installReminderDismissed: false
                ),
                "Expected Watch activation guide for \(availability) after tour finishes"
            )
        }
        XCTAssertFalse(
            WatchGuidePresentationPolicy.shouldShow(
                isPhone: true,
                onboardingStep: phone.step,
                availability: .unpaired,
                installReminderDismissed: false
            )
        )
    }

    func testDidFinishTourDoesNotRevertCompletedFlow() {
        var flow = OnboardingFlow(platform: .iPhone)
        flow.didCompleteWatchPageTurn()
        XCTAssertEqual(flow.step, .completed)

        flow.didFinishTour()

        XCTAssertEqual(flow.step, .completed)
        XCTAssertTrue(flow.isWatchSetupComplete)
    }

    func testOnboardingViewCompletesTourIntoReaderActivationWhileKeepingAutoDismissCompleted() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile.deletingLastPathComponent().deletingLastPathComponent()
        let onboardingViewURL = repoRoot.appendingPathComponent("iPhone/OnboardingView.swift")
        let source = try String(contentsOf: onboardingViewURL, encoding: .utf8)

        XCTAssertTrue(source.contains("flow.didFinishTour()"))
        XCTAssertTrue(
            source.contains(#"PostHogAnalytics.shared.capture("onboarding_tour_completed""#),
            "Expected tour completion analytics call"
        )
        let tourCompletedRange = try XCTUnwrap(source.range(of: #"PostHogAnalytics.shared.capture("onboarding_tour_completed""#))
        let completeTourAfterAnalytics = source.range(of: "completeTour()", range: tourCompletedRange.upperBound..<source.endIndex)
        XCTAssertNotNil(completeTourAfterAnalytics, "Completing the tour must arm first-reader activation via completeTour()")

        let autoDismissRange = try XCTUnwrap(source.range(of: #"-AutoDismissOnboarding"#))
        let finishAfterAutoDismiss = source.range(of: "finish()", range: autoDismissRange.upperBound..<source.endIndex)
        XCTAssertNotNil(finishAfterAutoDismiss, "-AutoDismissOnboarding must keep calling finish() to suppress reader hints in UI tests")
    }

    func testLibraryErrorProvidesLocalizedDescriptionInsteadOfRawFoundationFallback() {
        let errors: [LibraryError] = [
            .publicationIsNotValid,
            .bookNotFound,
            .bookDeletionFailed(nil),
            .importFailed(URLError(.cannotOpenFile)),
            .importsFailed(["Sample.epub"]),
            .publicationIsRestricted(URLError(.noPermissionsToReadFile)),
            .openFailed(URLError(.cannotDecodeRawData)),
            .downloadFailed(URLError(.timedOut)),
            .bookLimitReached,
        ]

        for error in errors {
            let description = (error as Error).localizedDescription
            XCTAssertEqual(description, error.userError().message)
            XCTAssertFalse(description.isEmpty)
            XCTAssertFalse(
                description.contains("PagePilot.LibraryError"),
                "LibraryError.localizedDescription fell back to raw NSError bridging: \(description)"
            )
        }
    }

    func testLibraryErrorAnalyticsCodePreservesSpecificFailureWithoutPaths() {
        let permissionError = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileReadNoPermissionError,
            userInfo: [NSFilePathErrorKey: "/private/var/mobile/SecretBook.epub"]
        )
        let importCode = LibraryError.analyticsCode(for: LibraryError.importFailed(permissionError))
        XCTAssertEqual(importCode, "import_failed:\(NSCocoaErrorDomain).\(NSFileReadNoPermissionError)")
        XCTAssertFalse(importCode.contains("SecretBook"))

        XCTAssertEqual(LibraryError.analyticsCode(for: LibraryError.bookLimitReached), "book_limit_reached")
        XCTAssertEqual(LibraryError.analyticsCode(for: LibraryError.publicationIsNotValid), "publication_not_valid")
        XCTAssertEqual(
            LibraryError.analyticsCode(for: LibraryError.downloadFailed(URLError(.timedOut))),
            "download_failed:\(NSURLErrorDomain).\(URLError.timedOut.rawValue)"
        )
        XCTAssertEqual(
            LibraryError.analyticsCode(for: TXTToEPUBConverter.ConversionError.invalidOutputURL),
            "ConversionError"
        )
    }
}
