//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumShared
import SwiftUI
import UIKit

protocol HomeModuleAPI {
    var delegate: HomeModuleDelegate? { get }
    var rootViewController: UINavigationController { get }

    @MainActor func showProStatus(source: String)
    @MainActor func showTrialCancelOffer(source: String)
}

protocol HomeModuleDelegate: ModuleDelegate {
    @MainActor func homeDidSelectContinueReading(bookId: Book.Id) async
    @MainActor func homeDidRequestSample() async
    func homeDidSelectGoToLibrary()
    func homeDidRequestImportLocalFiles()
    func homeDidRequestWebArticleImport(initialURL: String?, autoStart: Bool)
    func homeDidRequestWebDAV()
    func homeDidRequestWiFiTransfer()
    func homeDidRequestDeviceTransfer(books: [Book])
    func homeDidRequestOPDSFeeds()
    func homeDidRequestBookDetails(book: Book)
    @MainActor func homeDidRequestDeleteBooks(_ books: [Book]) async -> [Book]
    func homeDidRequestSettings()
    func homeDidRequestJournal()
    func homeDidRequestPublicLibrary()
    func homeDidRequestWatchSettings()
}

final class HomeModule: HomeModuleAPI {
    weak var delegate: HomeModuleDelegate?
    private let books: BookRepository

    init(delegate: HomeModuleDelegate?, books: BookRepository) {
        self.delegate = delegate
        self.books = books
    }

    private lazy var viewModel = HomeViewModel(books: books)

    func showProStatus(source: String) {
        rootViewController.popToRootViewController(animated: false)
        viewModel.proStatusSource = source
    }

    func showTrialCancelOffer(source: String) {
        rootViewController.popToRootViewController(animated: false)
        viewModel.trialCancelOfferSource = source
    }

    private(set) lazy var rootViewController: UINavigationController = {
        let host = PaintedHostingController(page: HomeRootView(viewModel: viewModel, delegate: delegate))
        host.view.backgroundColor = AppColors.uiBackground
        let nav = JournalNavigationController(rootViewController: host)
        nav.view.backgroundColor = host.view.backgroundColor
        return nav
    }()
}

// MARK: - Shared Home Helpers

func homeL10n(_ key: String) -> String { NSLocalizedString(key, comment: "") }

func homeL10n(_ key: String, _ first: CVarArg, _ rest: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: [first] + rest)
}

func homeImpact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}

func homeNotify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
    UINotificationFeedbackGenerator().notificationOccurred(type)
}

func homeCleanAuthor(_ authors: String?) -> String? {
    let trimmed = authors?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty || trimmed.lowercased() == "unknown" ? nil : trimmed
}

func homeDateText(
    _ date: Date,
    dateStyle: DateFormatter.Style,
    timeStyle: DateFormatter.Style = .none,
    relative: Bool = false
) -> String {
    let formatter = DateFormatter()
    formatter.locale = AppAppearancePreferences.locale
    formatter.dateStyle = dateStyle
    formatter.timeStyle = timeStyle
    formatter.doesRelativeDateFormatting = relative
    return formatter.string(from: date)
}

struct HomeIconBadge: View {
    let systemName: String
    var size: CGFloat = 36
    var fontSize: CGFloat = 18
    var cornerRadius: CGFloat = 10
    var fillOpacity: Double = 0.12

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(AppColors.accentBlue)
            .frame(width: size, height: size)
            .background(
                AppColors.accentBlue.opacity(fillOpacity),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}

struct HomePaintedCloseBar: View {
    let layout: PaintedLayout
    var brandTitle: String? = nil
    var closeLabel: LocalizedStringKey = "close_button"
    var isDisabled = false
    let onClose: () -> Void

    @ViewBuilder
    var body: some View {
        if let brandTitle {
            Text(verbatim: brandTitle)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(layout.isWide ? AppColors.secondaryText : .white)
        }
        Spacer()
        Button(action: onClose) { RoundIcon(name: "xmark", onPainting: !layout.isWide) }
            .accessibilityLabel(Text(closeLabel))
            .disabled(isDisabled)
    }
}

extension View {
    func homeBorderedCard(cornerRadius: CGFloat = 16, borderOpacity: Double = 0.08, lineWidth: CGFloat = 0.75) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(AppColors.cardBackground, in: shape)
            .overlay(shape.stroke(Color.primary.opacity(borderOpacity), lineWidth: lineWidth))
    }

    func homeRimCard(cornerRadius: CGFloat = 16, colorScheme: ColorScheme, border: Color? = nil, lineWidth: CGFloat = 0.75) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(AppColors.cardBackground, in: shape)
            .overlay(shape.strokeBorder(border ?? Color.paintedRim(false, colorScheme), lineWidth: lineWidth))
    }

    func homeFloatingBar(maxWidth: CGFloat? = 480) -> some View {
        font(.subheadline)
            .frame(maxWidth: maxWidth, minHeight: 52)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }
}
