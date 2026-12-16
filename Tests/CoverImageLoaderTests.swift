//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumNavigator
import XCTest
@testable import PagePilot

final class CoverImageLoaderTests: XCTestCase {

    // MARK: - Helpers

    private var tmpDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoverImageLoaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmpDir)
        tmpDir = nil
        try super.tearDownWithError()
    }

    /// Writes a minimal 1×1 PNG to a temp file and returns its URL.
    private func makeImageFile(named name: String = "cover.png") throws -> URL {
        let url = tmpDir.appendingPathComponent(name)
        let image = UIImage(systemName: "book")!
        let data = image.pngData()!
        try data.write(to: url)
        return url
    }

    // MARK: - Cycle 1: returns image for valid URL

    func testLoadsImageFromDisk() async throws {
        let url = try makeImageFile()
        let loader = CoverImageLoader()

        let image = await loader.load(url: url, bookId: 1)

        XCTAssertNotNil(image, "Expected a UIImage for a valid cover file")
    }

    // MARK: - Cycle 2: cache hit — second call returns same object, no extra I/O

    func testSecondLoadReturnsCachedImage() async throws {
        let url = try makeImageFile()
        let loader = CoverImageLoader()

        let first = await loader.load(url: url, bookId: 42)
        // Delete the file — a cache miss would now return nil
        try FileManager.default.removeItem(at: url)

        let second = await loader.load(url: url, bookId: 42)

        XCTAssertNotNil(second, "Expected cached image even after the file is deleted")
        XCTAssertTrue(first === second, "Expected the exact same UIImage instance from cache")
    }

    // MARK: - Cycle 3: missing file returns nil gracefully

    func testMissingFileReturnsNil() async {
        let missingURL = tmpDir.appendingPathComponent("does_not_exist.png")
        let loader = CoverImageLoader()

        let image = await loader.load(url: missingURL, bookId: 99)

        XCTAssertNil(image, "Expected nil for a file that does not exist")
    }

    func testLargeCoverIsDownsampledBeforeReturningThumbnail() async throws {
        let url = tmpDir.appendingPathComponent("large-cover.png")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 2100))
        let data = renderer.pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1500, height: 2100))
        }
        try data.write(to: url)

        let loader = CoverImageLoader()
        let image = await loader.load(url: url, bookId: 100, maxPixelSize: 160)

        XCTAssertNotNil(image, "Expected the large cover to decode as a thumbnail")
        let pixelWidth = image.map { $0.size.width * $0.scale } ?? 0
        let pixelHeight = image.map { $0.size.height * $0.scale } ?? 0
        XCTAssertLessThanOrEqual(
            max(pixelWidth, pixelHeight),
            160,
            "Notes thumbnails must not retain a full-resolution cover in memory"
        )
    }

    func testChangedCoverURLDoesNotReuseCachedImageForSameBook() async throws {
        let firstURL = try makeImageFile(named: "first.png")
        let secondURL = tmpDir.appendingPathComponent("second.png")
        let secondImage = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        try secondImage.pngData()!.write(to: secondURL)

        let loader = CoverImageLoader()
        let first = await loader.load(url: firstURL, bookId: 101)
        let second = await loader.load(url: secondURL, bookId: 101)

        XCTAssertFalse(first === second, "A changed cover URL must not return the stale cached thumbnail")
    }

    func testTruncatedCoverReturnsNil() async throws {
        let url = tmpDir.appendingPathComponent("truncated.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)

        let image = await CoverImageLoader().load(url: url, bookId: 102)

        XCTAssertNil(image, "A malformed cover must fail without retaining a partial image")
    }

    func testGeneratedBookCoverPaletteIsDeterministicAndRendersImage() {
        let first = GeneratedBookCover.palette(for: "The Great Gatsby")
        let second = GeneratedBookCover.palette(for: "The Great Gatsby")
        XCTAssertEqual(first, second)

        let image = GeneratedBookCover.renderImage(
            title: "The Great Gatsby",
            author: "F. Scott Fitzgerald",
            size: CGSize(width: 120, height: 175)
        )
        XCTAssertEqual(image.size.width, 120, accuracy: 0.5)
        XCTAssertEqual(image.size.height, 175, accuracy: 0.5)
    }

    func testReaderThemeAppearanceResolvesThemesAndDarkSurface() {
        let sepia = ReaderThemeAppearance.resolve(
            preferences: EPUBPreferences(theme: .sepia),
            systemStyle: .light
        )
        XCTAssertFalse(sepia.isDarkSurface)
        XCTAssertEqual(sepia.backgroundColor, AppColors.readerSepiaBackground)

        let dark = ReaderThemeAppearance.resolve(
            preferences: EPUBPreferences(theme: .dark),
            systemStyle: .light
        )
        XCTAssertTrue(dark.isDarkSurface)
        XCTAssertEqual(dark.backgroundColor, AppColors.readerDarkBackground)

        let lightInDarkSystem = ReaderThemeAppearance.resolve(
            preferences: EPUBPreferences(theme: .light),
            systemStyle: .dark
        )
        XCTAssertFalse(lightInDarkSystem.isDarkSurface)
    }

    func testBrandColorsKeepBlueActionsLegibleOnPaperAndDarkSurfaces() throws {
        func luminance(_ color: UIColor) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: nil))
            func linear(_ channel: CGFloat) -> CGFloat {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }

        let tint = try XCTUnwrap(UIColor(named: "AccentColor"))
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection(traitsFrom: [
                    UITraitCollection(userInterfaceStyle: style),
                    UITraitCollection(accessibilityContrast: contrast),
                ])
                // Catalog colors can come from different trait environments in a hosted test.
                let blue = AppColors.uiAccentBlue.resolvedColor(with: traits)
                XCTAssertEqual(blue, tint.resolvedColor(with: traits))
                var green: CGFloat = 0, blueChannel: CGFloat = 0
                XCTAssertTrue(blue.getRed(nil, green: &green, blue: &blueChannel, alpha: nil))
                XCTAssertGreaterThan(blueChannel, green)
                let foreground = luminance(blue)
                for surface in [AppColors.uiBackground, AppColors.uiCardBackground] {
                    let background = luminance(surface.resolvedColor(with: traits))
                    let ratio = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5)
                }
            }
        }
        for fill in AppColors.bindingCGColors {
            XCTAssertGreaterThanOrEqual(1.05 / (luminance(UIColor(cgColor: fill)) + 0.05), 4.5)
        }
    }

    func testBundledEditorialAssetsExist() {
        XCTAssertNotNil(UIImage(named: "SampleBookCover"), "SampleBookCover must be bundled in Assets.xcassets")
        XCTAssertNotNil(UIImage(named: "EmptyLibraryArt"), "EmptyLibraryArt must be bundled in Assets.xcassets")
        XCTAssertNotNil(UIImage(named: "PaywallHeroArt"), "PaywallHeroArt must be bundled in Assets.xcassets")
        for name in ["OnboardingHeroArt", "PilotLibrary", "PilotSync", "PilotJourney"] {
            let light = UIImage(named: name, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: .light))
            let dark = UIImage(named: name, in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: .dark))
            XCTAssertNotNil(light, name)
            XCTAssertNotNil(dark, name)
            XCTAssertEqual(light?.size, dark?.size, name)
            XCTAssertNotEqual(light?.pngData(), dark?.pngData(), name)
        }
    }

    func testMinimalEPUBPackagerOPFIncludesCoverWhenEnabled() {
        let chapters = [MinimalEPUBPackager.Chapter(title: "Ch1", bodyHTML: "<p>Hello</p>")]
        let withoutCover = MinimalEPUBPackager.buildOPF(title: "Book", language: "en", chapters: chapters, hasCover: false)
        XCTAssertFalse(withoutCover.contains("cover-image"))

        let withCover = MinimalEPUBPackager.buildOPF(title: "Book", language: "en", chapters: chapters, hasCover: true)
        XCTAssertTrue(withCover.contains("properties=\"cover-image\""))
        XCTAssertTrue(withCover.contains("<meta name=\"cover\" content=\"cover-image\"/>"))
    }
}
