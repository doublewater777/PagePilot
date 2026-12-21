//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import MetalKit
import ReadiumShared
import UIKit
import ReadiumNavigator
import XCTest
@testable import PagePilot

final class PageTurnAnimationTests: XCTestCase {
    func testReduceMotionDegradesCurlAndSlideToFade() {
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .curl, reduceMotion: false), .curl)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .slide, reduceMotion: false), .slide)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .curl, reduceMotion: true), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .slide, reduceMotion: true), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .fade, reduceMotion: true), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.effectiveStyle(requested: .scroll, reduceMotion: true), .scroll)
    }

    func testLegacyInstantAndPerBookScrollPreferences() {
        XCTAssertEqual(PageTurnAnimationStyle.savedPaginationStyle(nil), .slide)
        XCTAssertEqual(PageTurnAnimationStyle.savedPaginationStyle("curl"), .curl)
        XCTAssertEqual(PageTurnAnimationStyle.savedPaginationStyle("none"), .fade)
        XCTAssertEqual(PageTurnAnimationStyle.savedPaginationStyle("scroll"), .slide)
        XCTAssertEqual(PageTurnAnimationStyle.savedPaginationStyle("slide"), .slide)
    }

    @MainActor
    private func withPDFReader(_ body: @MainActor (PDFNavigatorViewController) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 500))
        try renderer.writePDF(to: file) { context in
            for number in 1...3 {
                context.beginPage()
                ("Page \(number)" as NSString).draw(at: CGPoint(x: 32, y: 40), withAttributes: nil)
            }
        }
        let readium = Readium()
        let asset = try await readium.assetRetriever.retrieve(url: XCTUnwrap(file.anyURL.absoluteURL)).get()
        let publication = try await readium.publicationOpener.open(asset: asset, allowUserInteraction: false).get()
        let navigator = try PDFNavigatorViewController(publication: publication, initialLocation: nil,
            config: .init(preferences: .init(scroll: false, spread: .never)))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigator
        window.isHidden = false
        defer { window.isHidden = true }

        for _ in 0..<400 where navigator.currentLocation == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await body(navigator)
    }

    @MainActor
    func testOverlappingWatchTurnsInPDFReader() async throws {
        try await withPDFReader { navigator in
            let service = WatchPageTurnService.shared
            let previous = service.activeNavigator
            let defaults = UserDefaults.standard
            let styleKey = PageTurnAnimationStyle.userDefaultsKey
            let savedStyle = defaults.object(forKey: styleKey)
            let savedCount = defaults.object(forKey: "review_watchPageTurnCount")
            defer {
                service.activeNavigator = previous
                defaults.set(savedStyle, forKey: styleKey)
                defaults.set(savedCount, forKey: "review_watchPageTurnCount")
            }
            defaults.set(PageTurnAnimationStyle.fade.rawValue, forKey: styleKey)
            service.activeNavigator = navigator
            let replies = self.expectation(description: "Both Watch taps replied")
            replies.expectedFulfillmentCount = 2
            var results: [Bool] = []
            for _ in 0..<2 {
                service.handleCommand(.next) { payload in
                    results.append(payload["didTurnPage"] as? Bool == true)
                    replies.fulfill()
                }
            }
            await self.fulfillment(of: [replies], timeout: 4)
            XCTAssertEqual(results, [true, true])
            XCTAssertEqual(navigator.pdfView?.currentPage, navigator.pdfView?.document?.page(at: 2))

            // Even reopening the same reader must invalidate its old queued tap.
            let reopened = self.expectation(description: "Queued turn discarded on reader change")
            reopened.expectedFulfillmentCount = 2
            service.handleCommand(.prev) { payload in
                XCTAssertEqual(payload["didTurnPage"] as? Bool, true)
                service.activeNavigator = nil
                service.activeNavigator = navigator
                reopened.fulfill()
            }
            service.handleCommand(.prev) { payload in
                XCTAssertEqual(payload["didTurnPage"] as? Bool, false)
                reopened.fulfill()
            }
            await self.fulfillment(of: [reopened], timeout: 4)
            XCTAssertEqual(navigator.pdfView?.currentPage, navigator.pdfView?.document?.page(at: 1))
        }
    }

    @MainActor
    func testCurlCancellationAndCompletionInPDFNavigator() async throws {
        try await withPDFReader { navigator in
            let first = try XCTUnwrap(navigator.pdfView?.currentPage)
            let defaults = UserDefaults.standard
            let key = PageTurnAnimationStyle.userDefaultsKey
            let saved = defaults.object(forKey: key)
            defer { defaults.set(saved, forKey: key) }
            for _ in 0..<3 {
                defaults.set(PageTurnAnimationStyle.slide.rawValue, forKey: key)
                let slid = await PageTurnAnimator.turn(navigator: navigator, direction: .right, reduceMotion: false)
                XCTAssertTrue(slid)
                defaults.set(PageTurnAnimationStyle.curl.rawValue, forKey: key)
                let curledBack = await PageTurnAnimator.turn(navigator: navigator, direction: .left, reduceMotion: false)
                XCTAssertTrue(curledBack)
                XCTAssertEqual(navigator.pdfView?.currentPage, first)
            }
            let drag = PageCurlDrag()
            drag.fraction = 0.35
            drag.finish(commit: false)
            let cancelled = await PageTurnAnimator.turn(navigator: navigator, direction: .right, style: .curl, drag: drag, reduceMotion: false)
            XCTAssertFalse(cancelled)
            XCTAssertEqual(navigator.pdfView?.currentPage, first)
            let completed = await PageTurnAnimator.turn(navigator: navigator, direction: .right, style: .curl, reduceMotion: false)
            XCTAssertTrue(completed)
            XCTAssertEqual(navigator.pdfView?.currentPage, navigator.pdfView?.document?.page(at: 1))
            let returned = await PageTurnAnimator.turn(navigator: navigator, direction: .left, style: .fade)
            XCTAssertTrue(returned)
            XCTAssertEqual(navigator.pdfView?.currentPage, first)
        }
    }

    @MainActor
    func testHeldEPUBCurlCanReverseAcrossChapters() async throws {
        let text = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try "Chapter 1\nFirst page.\nChapter 2\nSecond page.".write(to: text, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: text) }
        let file = try await TXTToEPUBConverter.convert(from: text)
        defer { try? FileManager.default.removeItem(at: file) }
        let readium = Readium()
        let asset = try await readium.assetRetriever.retrieve(url: XCTUnwrap(file.anyURL.absoluteURL)).get()
        let publication = try await readium.publicationOpener.open(asset: asset, allowUserInteraction: false).get()
        let navigator = try EPUBNavigatorViewController(publication: publication, initialLocation: nil,
            config: .init(preferences: .init(scroll: false, spread: .never)))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigator
        window.isHidden = false
        defer { window.isHidden = true }
        func hasSheet(_ view: UIView) -> Bool {
            view is MTKView || view.subviews.contains(where: hasSheet)
        }
        for _ in 0..<400 where navigator.currentLocation == nil { try await Task.sleep(for: .milliseconds(50)) }
        let first = try XCTUnwrap(navigator.currentLocation?.href)
        let drag = PageCurlDrag()
        drag.fraction = 0.85
        let turning = Task {
            await PageTurnAnimator.turn(navigator: navigator, direction: .forward, style: .curl, drag: drag, reduceMotion: false)
        }
        for _ in 0..<100 where !hasSheet(window) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(hasSheet(window))
        drag.tilt = -0.25
        drag.fraction = 0.62
        try await Task.sleep(for: .milliseconds(150))
        let capture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        capture.name = "Partially turned EPUB page"
        capture.lifetime = .keepAlways
        add(capture)
        drag.finish(commit: false)
        let committed = await turning.value
        XCTAssertFalse(committed)
        // Readium delivers EPUB location updates after the visible spread settles.
        for _ in 0..<40 where navigator.currentLocation?.href != first { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(navigator.currentLocation?.href, first)
        XCTAssertFalse(hasSheet(window))
        let advanced = await PageTurnAnimator.turn(navigator: navigator, direction: .forward, style: .curl, reduceMotion: false)
        XCTAssertTrue(advanced)
        for _ in 0..<40 where navigator.currentLocation?.href == first { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotEqual(navigator.currentLocation?.href, first)
    }

    func testVisualForwardPolarityHandlesLTRAndRTL() {
        XCTAssertTrue(PageTurnDirection.forward.isVisuallyForward(readingProgression: .ltr))
        XCTAssertFalse(PageTurnDirection.backward.isVisuallyForward(readingProgression: .ltr))
        XCTAssertTrue(PageTurnDirection.right.isVisuallyForward(readingProgression: .ltr))
        XCTAssertFalse(PageTurnDirection.left.isVisuallyForward(readingProgression: .ltr))

        // In RTL books, tapping the left edge advances forward.
        XCTAssertTrue(PageTurnDirection.left.isVisuallyForward(readingProgression: .rtl))
        XCTAssertFalse(PageTurnDirection.right.isVisuallyForward(readingProgression: .rtl))
    }

    func testCuratedFontFamiliesHaveCleanUnquotedCSSNames() {
        assertCleanCSSFont(FontFamily.songti)
        assertCleanCSSFont(FontFamily.pingFang)
        assertCleanCSSFont(FontFamily.kaiti)
        assertCleanCSSFont(FontFamily.yuanti)
        assertCleanCSSFont(FontFamily.literata)
        assertCleanCSSFont(FontFamily.georgia)
        assertCleanCSSFont(FontFamily.palatino)
        assertCleanCSSFont(FontFamily.baskerville)
    }

    private func assertCleanCSSFont(_ family: FontFamily) {
        let name: String = family.rawValue
        XCTAssertFalse(name.isEmpty)
        XCTAssertFalse(name.contains("\""))
        XCTAssertFalse(name.contains(","))
    }

    @MainActor
    func testSampledPaperColorDetectsMidnightDarkPageEvenWithWhiteFallback() throws {
        let darkColor = UIColor(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 24.0 / 255.0, alpha: 1.0)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 300))
        let image = renderer.image { ctx in
            darkColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        }
        let cgImage = try XCTUnwrap(image.cgImage)

        let sampled = PageTurnAnimator.sampledPaperColor(from: cgImage, fallback: .white)
        XCTAssertTrue(PageTurnAnimator.isPerceptuallyDark(sampled))

        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(sampled.getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertLessThan(r, 0.15)
        XCTAssertLessThan(g, 0.15)
        XCTAssertLessThan(b, 0.15)
    }

    @MainActor
    func testMidnightCurlMidFrameHasNoBrightWhiteStrip() throws {
        let darkColor = UIColor(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 24.0 / 255.0, alpha: 1.0)
        let size = CGSize(width: 180, height: 260)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let pageImage = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            darkColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let cgPage = try XCTUnwrap(pageImage.cgImage)
        let front = CIImage(cgImage: cgPage)
        let filter = CIFilter.pageCurlTransition()
        PageTurnAnimator.configureDarkCurlFilter(filter, front: front, beneath: front, paperColor: darkColor)
        filter.time = 0.5
        filter.angle = Float(.pi - 0.16)
        filter.radius = Float(size.width * 0.10)

        let ciContext = CIContext()
        let outCI = try XCTUnwrap(filter.outputImage)
        let outCG = try XCTUnwrap(ciContext.createCGImage(outCI, from: front.extent))

        // Inspect rendered pixels across the entire mid-curl frame: no daytime-white strip!
        let w = outCG.width
        let h = outCG.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(outCG, in: CGRect(x: 0, y: 0, width: w, height: h))

        var maxLuminance = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let lum = (0.299 * Double(pixels[i]) + 0.587 * Double(pixels[i + 1]) + 0.114 * Double(pixels[i + 2])) / 255.0
            if lum > maxLuminance { maxLuminance = lum }
        }
        XCTAssertLessThan(maxLuminance, 0.35, "Midnight page curl produced a bright glare strip (maxLuminance=\(maxLuminance))")
    }

    @MainActor
    func testEPUBDestinationCaptureUpdatesImmediatelyForForwardAndBackwardCurl() async throws {
        let page1Text = String(repeating: "ALPHA ONE FIRST PAGE CONTENT. ", count: 90)
        let page2Text = String(repeating: "OMEGA TWO SECOND PAGE CONTENT. ", count: 90)
        let text = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try "Chapter 1\n\(page1Text)\nChapter 2\n\(page2Text)".write(to: text, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: text) }
        let file = try await TXTToEPUBConverter.convert(from: text)
        defer { try? FileManager.default.removeItem(at: file) }

        let readium = Readium()
        let asset = try await readium.assetRetriever.retrieve(url: XCTUnwrap(file.anyURL.absoluteURL)).get()
        let publication = try await readium.publicationOpener.open(asset: asset, allowUserInteraction: false).get()
        let navigator = try EPUBNavigatorViewController(
            publication: publication,
            initialLocation: nil,
            config: .init(preferences: .init(scroll: false, spread: .never))
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigator
        window.isHidden = false
        defer { window.isHidden = true }

        for _ in 0..<400 where navigator.currentLocation == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let host = try XCTUnwrap(navigator.view)
        let beforeForward = await PageTurnAnimator.captureDestination(of: host, previousPage: nil)
        let beforeForwardCG = try XCTUnwrap(beforeForward.cgImage)

        let wentForward = await navigator.goForward(options: .init(animated: false))
        XCTAssertTrue(wentForward)
        let afterForward = await PageTurnAnimator.captureDestination(of: host, previousPage: beforeForwardCG)
        let afterForwardCG = try XCTUnwrap(afterForward.cgImage)
        XCTAssertFalse(
            PageTurnAnimator.imagesAppearVisuallyIdentical(beforeForwardCG, afterForwardCG),
            "Forward curl destination capture must already show the next page before animation starts"
        )

        let wentBackward = await navigator.goBackward(options: .init(animated: false))
        XCTAssertTrue(wentBackward)
        let afterBackward = await PageTurnAnimator.captureDestination(of: host, previousPage: afterForwardCG)
        let afterBackwardCG = try XCTUnwrap(afterBackward.cgImage)
        XCTAssertFalse(
            PageTurnAnimator.imagesAppearVisuallyIdentical(afterForwardCG, afterBackwardCG),
            "Backward curl destination capture must already show the previous page before animation starts"
        )
    }
}
