//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CoreGraphics
import PDFKit
import SwiftUI
import UIKit
import XCTest
@testable import PagePilot

final class DuoLayoutPolicyTests: XCTestCase {
    func testShelfHasFourCoversInARowOnAPhoneAndUpToSixOnAnIPad() {
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 240), 3)
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 335), 4)
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 362), 4)
        XCTAssertEqual(DuoLayoutPolicy.bookshelfColumnCount(for: 900), 6)
    }

    func testTwoPagesMeetAtTheFold() {
        let bar = UIEdgeInsets(top: 29, left: 0, bottom: 29, right: 84)
        let unfolded = DuoLayoutPolicy.pageFrame(in: CGRect(x: 0, y: 0, width: 951, height: 669), insets: bar)
        XCTAssertEqual(unfolded, CGRect(x: 73.5, y: 29, width: 804, height: 611))
        XCTAssertEqual(unfolded.midX, 475.5)

        // The outer screen has no room for two.
        let outer = DuoLayoutPolicy.pageFrame(in: CGRect(x: 0, y: 0, width: 466, height: 678), insets: bar)
        XCTAssertEqual(outer, CGRect(x: 0, y: 29, width: 382, height: 620))
    }

    func testFloatingControlPlacementFlatAndTableTopStaysCenteredInSafeBounds() {
        // Outer Duo portrait with 84pt trailing vertical bar -> safe X is [0, 382]
        let outerSafe = CGRect(x: 0, y: 29, width: 382, height: 614)
        let outerPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: outerSafe,
            activeDivision: nil
        )
        XCTAssertEqual(outerPlacement.centerX, 191, accuracy: 0.01)
        XCTAssertEqual(outerPlacement.maxWidth, 354, accuracy: 0.01)
        XCTAssertFalse(outerPlacement.avoidsVerticalDivision)

        // Inner Landscape flat with 84pt trailing vertical bar -> safe X is [0, 867]
        let innerSafe = CGRect(x: 0, y: 29, width: 867, height: 611)
        let flatPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: innerSafe,
            activeDivision: nil
        )
        XCTAssertEqual(flatPlacement.centerX, 433.5, accuracy: 0.01)
        XCTAssertEqual(flatPlacement.maxWidth, 500, accuracy: 0.01)
        XCTAssertFalse(flatPlacement.avoidsVerticalDivision)

        // Table-top pose (horizontal 40pt division band across the middle) keeps bottom dock centered
        let horizontalDivision = CGRect(x: 0, y: 314.5, width: 951, height: 40)
        let tableTopPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: innerSafe,
            activeDivision: horizontalDivision
        )
        XCTAssertEqual(tableTopPlacement.centerX, 433.5, accuracy: 0.01)
        XCTAssertEqual(tableTopPlacement.maxWidth, 500, accuracy: 0.01)
        XCTAssertFalse(tableTopPlacement.avoidsVerticalDivision)
    }

    func testFloatingControlPlacementBookPoseAvoidsVerticalDivisionWithTrailingAndLeadingBar() {
        let verticalDivision = CGRect(x: 455.5, y: 0, width: 40, height: 669)

        // Fullscreen Book pose (84pt trailing bar -> leading half 455.5pt > trailing half 371.5pt)
        let trailingBarSafe = CGRect(x: 0, y: 29, width: 867, height: 611)
        let leadingHalfPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: trailingBarSafe,
            activeDivision: verticalDivision
        )
        XCTAssertTrue(leadingHalfPlacement.avoidsVerticalDivision)
        XCTAssertEqual(leadingHalfPlacement.centerX, 227.75, accuracy: 0.01)
        XCTAssertEqual(leadingHalfPlacement.maxWidth, 427.5, accuracy: 0.01)
        XCTAssertLessThanOrEqual(
            leadingHalfPlacement.centerX + leadingHalfPlacement.maxWidth / 2,
            verticalDivision.minX
        )

        // Split View Book pose (84pt leading bar -> trailing half 455.5pt > leading half 371.5pt)
        let leadingBarSafe = CGRect(x: 84, y: 29, width: 867, height: 611)
        let trailingHalfPlacement = DuoLayoutPolicy.floatingControlPlacement(
            safeBounds: leadingBarSafe,
            activeDivision: verticalDivision
        )
        XCTAssertTrue(trailingHalfPlacement.avoidsVerticalDivision)
        XCTAssertEqual(trailingHalfPlacement.centerX, 723.25, accuracy: 0.01)
        XCTAssertEqual(trailingHalfPlacement.maxWidth, 427.5, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(
            trailingHalfPlacement.centerX - trailingHalfPlacement.maxWidth / 2,
            verticalDivision.maxX
        )
    }

    func testPDFChromeInsetStabilizerLocksSafeAreaOnPhoneAndIPad() {
        var phoneStabilizer = PDFChromeInsetStabilizer()
        let phoneSize = CGSize(width: 402, height: 874)
        let phoneHiddenSafe = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let phoneMenuSafe = UIEdgeInsets(top: 116, left: 0, bottom: 34, right: 0)
        phoneStabilizer.recordHiddenBaseline(size: phoneSize, safeAreaInsets: phoneHiddenSafe)

        XCTAssertEqual(
            phoneStabilizer.lockedSafeAreaInsets(
                navigationBarHidden: true,
                viewSize: phoneSize,
                currentSafeAreaInsets: phoneHiddenSafe,
                windowSafeAreaInsets: phoneHiddenSafe,
                isPhone: true
            ),
            phoneHiddenSafe
        )
        XCTAssertEqual(
            phoneStabilizer.lockedSafeAreaInsets(
                navigationBarHidden: false,
                viewSize: phoneSize,
                currentSafeAreaInsets: phoneMenuSafe,
                windowSafeAreaInsets: phoneHiddenSafe,
                isPhone: true
            ),
            phoneHiddenSafe
        )
        XCTAssertEqual(
            phoneStabilizer.stableContentInset(viewSize: phoneSize, windowSafeAreaInsets: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0), isPhone: true),
            phoneHiddenSafe
        )

        var padStabilizer = PDFChromeInsetStabilizer()
        let padSize = CGSize(width: 1024, height: 1366)
        let padHiddenSafe = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)
        let padMenuSafe = UIEdgeInsets(top: 74, left: 0, bottom: 20, right: 0)
        padStabilizer.recordHiddenBaseline(size: padSize, safeAreaInsets: padHiddenSafe)

        XCTAssertEqual(
            padStabilizer.lockedSafeAreaInsets(
                navigationBarHidden: false,
                viewSize: padSize,
                currentSafeAreaInsets: padMenuSafe,
                windowSafeAreaInsets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0),
                isPhone: false
            ),
            padHiddenSafe
        )
        XCTAssertEqual(
            padStabilizer.stableContentInset(viewSize: padSize, windowSafeAreaInsets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0), isPhone: false),
            .zero
        )
    }

    @MainActor
    func testRealPDFViewPageFrameDoesNotJumpWhenTogglingNavigationBar() throws {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdfData = UIGraphicsPDFRenderer(bounds: pageBounds).pdfData { ctx in
            for i in 1...2 {
                ctx.beginPage()
                UIColor.white.setFill()
                ctx.fill(pageBounds)
                NSAttributedString(string: "Page \(i)", attributes: [.font: UIFont.systemFont(ofSize: 36)])
                    .draw(at: CGPoint(x: 72, y: 72))
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: pdfData))

        final class ChildPDFVC: UIViewController, PDFViewDelegate {
            func pdfViewParentViewController() -> UIViewController { self }
        }
        final class TestPDFHostVC: UIViewController {
            let lockContainer = PDFSafeAreaLockedContainerView()
            let child = ChildPDFVC()
            let pdfView = PDFView()
            var stabilizer = PDFChromeInsetStabilizer()
            var navHidden = true

            override var prefersStatusBarHidden: Bool { navHidden }
            override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .none }

            override func viewDidLoad() {
                super.viewDidLoad()
                addChild(child)
                child.view.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(child.view)
                NSLayoutConstraint.activate([
                    child.view.topAnchor.constraint(equalTo: view.topAnchor),
                    child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                    child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                    child.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                ])
                child.didMove(toParent: self)

                lockContainer.frame = child.view.bounds
                lockContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                child.view.addSubview(lockContainer)

                pdfView.frame = lockContainer.bounds
                pdfView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                pdfView.delegate = child
                lockContainer.addSubview(pdfView)
                pdfView.usePageViewController(true)
                pdfView.displayDirection = .horizontal
                pdfView.autoScales = false
            }

            func disableInsets(_ root: UIView) {
                if let sv = root as? UIScrollView { sv.contentInsetAdjustmentBehavior = .never }
                for s in root.subviews { disableInsets(s) }
            }

            func stabilize() {
                let navBarCurrentlyHidden = navigationController?.isNavigationBarHidden ?? true
                if navHidden, navBarCurrentlyHidden {
                    stabilizer.recordHiddenBaseline(size: view.bounds.size, safeAreaInsets: view.safeAreaInsets)
                }
                let locked = stabilizer.lockedSafeAreaInsets(
                    navigationBarHidden: navHidden && navBarCurrentlyHidden,
                    viewSize: view.bounds.size,
                    currentSafeAreaInsets: view.safeAreaInsets,
                    windowSafeAreaInsets: view.window?.safeAreaInsets ?? .zero,
                    isPhone: UIDevice.current.userInterfaceIdiom == .phone
                )
                if lockContainer.lockedSafeAreaInsets != locked {
                    lockContainer.lockedSafeAreaInsets = locked
                    lockContainer.setNeedsLayout()
                }
            }

            override func viewSafeAreaInsetsDidChange() {
                super.viewSafeAreaInsetsDidChange()
                stabilize()
            }

            func toggleNav(hidden: Bool) {
                navHidden = hidden
                if !hidden, navigationController?.isNavigationBarHidden ?? true {
                    stabilizer.recordHiddenBaseline(size: view.bounds.size, safeAreaInsets: view.safeAreaInsets)
                }
                disableInsets(pdfView)
                UIView.performWithoutAnimation {
                    navigationController?.setNavigationBarHidden(hidden, animated: false)
                    setNeedsStatusBarAppearanceUpdate()
                    stabilize()
                    disableInsets(pdfView)
                    view.layoutIfNeeded()
                }
            }
        }

        let host = TestPDFHostVC()
        let nav = UINavigationController(rootViewController: host)
        nav.setNavigationBarHidden(true, animated: false)

        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        host.loadViewIfNeeded()
        nav.view.layoutIfNeeded()
        host.pdfView.document = document
        host.pdfView.scaleFactor = host.pdfView.scaleFactorForSizeToFit
        host.disableInsets(host.pdfView)
        host.stabilize()
        nav.view.layoutIfNeeded()

        let page = try XCTUnwrap(host.pdfView.currentPage)
        let beforeRect = host.pdfView.convert(page.bounds(for: .mediaBox), from: page)
        let beforeSafe = host.pdfView.safeAreaInsets

        host.toggleNav(hidden: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let shownRect = host.pdfView.convert(page.bounds(for: .mediaBox), from: page)
        let shownSafe = host.pdfView.safeAreaInsets

        host.toggleNav(hidden: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let hiddenAgainRect = host.pdfView.convert(page.bounds(for: .mediaBox), from: page)

        XCTAssertEqual(shownSafe.top, beforeSafe.top, accuracy: 0.5, "PDFView safeAreaInsets.top shifted from \(beforeSafe.top) to \(shownSafe.top)")
        XCTAssertEqual(shownRect.minY, beforeRect.minY, accuracy: 0.5, "PDF page jumped when showing nav bar: \(beforeRect) -> \(shownRect)")
        XCTAssertEqual(shownRect.height, beforeRect.height, accuracy: 0.5, "PDF page resized when showing nav bar: \(beforeRect) -> \(shownRect)")
        XCTAssertEqual(hiddenAgainRect.minY, beforeRect.minY, accuracy: 0.5, "PDF page jumped when hiding nav bar: \(beforeRect) -> \(hiddenAgainRect)")
    }
}
