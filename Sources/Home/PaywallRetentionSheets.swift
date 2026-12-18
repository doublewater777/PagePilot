//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import StoreKit
import SwiftUI
import UIKit

// MARK: - Abandoned Checkout Rescue Sheet (User tapped Pay -> cancelled)

struct AbandonedCheckoutRescueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let offer: ProResolvedOffer
    let analyticsSource: String
    var decline: LocalizedStringKey = "rescue_offer_decline"
    var onDecline: () -> Void = {}
    let onPurchaseSuccess: () -> Void

    @State private var isPurchasing = false
    @State private var errorMessage: String?
    @State private var didAccept = false

    private var planTitle: String {
        if offer.isFirstYear { return NSLocalizedString("rescue_offer_one_year", comment: "") }
        switch offer.planKind {
        case .yearly: return NSLocalizedString("paywall_option_yearly", comment: "")
        case .monthly: return NSLocalizedString("paywall_option_monthly", comment: "")
        case .lifetime: return NSLocalizedString("paywall_option_lifetime", comment: "")
        }
    }

    var body: some View {
        PaintedReader { layout in
            PaintedTab(layout: layout, title: nil, artHeight: layout.size.height * 0.24...layout.size.height * 0.6, overlap: 16) {
                PaywallStudy(layout: layout, scale: 1.5)
            } actions: {
                Spacer()
                Button { dismiss() } label: { RoundIcon(name: "xmark", onPainting: !layout.isWide) }
                    .accessibilityLabel(Text("close_button"))
                    .disabled(isPurchasing)
            } page: {
                VStack(spacing: 0) {
                    PaintedWords(title: NSLocalizedString("rescue_offer_title", comment: ""), layout: layout) {
                        PaintedText("rescue_offer_subtitle", font: layout.textFont)
                    }
                    priceCard
                        .padding(.vertical, 22)
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.bottom, 12)
                    }
                    Button(action: acceptOffer) {
                        if isPurchasing {
                            ProgressView().tint(AppColors.primaryButtonForeground)
                        } else {
                            Text(String(format: NSLocalizedString(offer.kind == .cancelRetention && offer.isFirstYear ? "rescue_offer_cta_renew" : "rescue_offer_cta_format", comment: ""), offer.offerDisplayPrice))
                        }
                    }
                    .buttonStyle(PaintedButtonStyle())
                    Text(offer.renewalDisclosure)
                        .font(.caption)
                        .foregroundStyle(AppColors.secondaryText)
                        .padding(.top, 10)
                    Button {
                        dismiss()
                        onDecline()
                    } label: {
                        Text(decline).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .font(.subheadline)
                    .foregroundStyle(AppColors.secondaryText)
                }
                .multilineTextAlignment(.center)
                .disabled(isPurchasing)
                .frame(maxWidth: 480)
                .inMiddleOfPaper(layout)
            }
        }
        .appSheetStyle(.painted)
        .onDisappear {
            if !didAccept {
                Analytics.shared.log(.rescueOfferDismissed(
                    productID: offer.targetProductID,
                    source: analyticsSource
                ))
            }
        }
    }

    private var priceCard: some View {
        let plan = VStack(alignment: .leading, spacing: 2) {
            Text(planTitle)
                .font(.headline)
                .foregroundStyle(AppColors.primaryText)
            Text(String(format: NSLocalizedString("rescue_offer_badge_format", comment: ""), offer.savingsPercent))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppColors.accentBlue)
        }
        let prices = HStack(spacing: 12) {
            Text(offer.referenceDisplayPrice)
                .strikethrough()
                .foregroundStyle(AppColors.secondaryText)
            Text(offer.offerDisplayPrice)
                .font(.system(.title, design: .serif, weight: .bold))
                .foregroundStyle(AppColors.primaryText)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                plan
                Spacer(minLength: 0)
                prices
            }
            VStack(alignment: .leading, spacing: 8) {
                plan
                prices
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(16)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }

    private func acceptOffer() {
        guard !isPurchasing else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        if offer.isDebugPreview {
            didAccept = true
            dismiss()
            return
        }

        isPurchasing = true
        errorMessage = nil
        Task {
            do {
                try await ProPurchaseManager.shared.purchaseOffer(
                    offer,
                    source: "\(analyticsSource)_rescue"
                )
                didAccept = true
                dismiss()
                onPurchaseSuccess()
            } catch let error as ProPurchaseError where error == .userCancelled {
                // Respect user's cancellation cleanly without nagging again.
                isPurchasing = false
            } catch {
                errorMessage = error.localizedDescription
                isPurchasing = false
            }
        }
    }
}

// MARK: - The running subscription

/// What was read with Pro lies on the desk. Under it stand the next date and the way to Apple's page.
struct ProStatusView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 52
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @State private var seconds = 0
    /// Nothing until they are counted, so the page does not change its painting.
    @State private var books: [(book: Book, seconds: Int)]?
    /// A real lower price, when the store has one
    @State private var offer: ProResolvedOffer?
    @State private var presentedOffer: ProResolvedOffer?
    /// The reminder may be tapped when the trial is long over. Then Pro is offered again.
    @State private var hasEnded = ProPurchaseManager.shared.subscriptionStatus.isLapsedSubscriber
    @State private var isBusy = false
    @State private var errorMessage: String?
    let source: String

    private var status: ProSubscriptionStatus { proPurchase.subscriptionStatus }
    private var lifetime: ProStoreProduct? { proPurchase.products.first { $0.planKind == .lifetime } }

    var body: some View {
        if hasEnded {
            PaywallView(context: .ended, analyticsSource: source)
                .onAppear {
                    if let end = status.expirationDate { ProDeskNotice.markNoticed(.ended, end: end) }
                }
        } else {
            page
        }
    }

    private var page: some View {
        PaintedReader { layout in
            PaintedTab(layout: layout, title: nil,
                       artHeight: layout.paintingHeight(0.5, typeSize).lowerBound...layout.paintingHeight(0.62, typeSize).upperBound) {
                if let books, books.isEmpty {
                    PaywallStudy(layout: layout, scale: 1.16)
                } else {
                    BooksOnDesk(books: books ?? [], layout: layout)
                }
            } actions: {
                Text(verbatim: "PagePilot Pro")
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(layout.isWide ? AppColors.secondaryText : .white)
                Spacer()
                Button { dismiss() } label: { RoundIcon(name: "xmark", onPainting: !layout.isWide) }
                    .accessibilityLabel(Text("close_button"))
                    .disabled(isBusy)
            } page: {
                VStack(spacing: 0) {
                    words(layout)
                    buttons
                        .padding(.top, 26)
                }
                .opacity(books == nil ? 0 : 1)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .inMiddleOfPaper(layout)
            }
        }
        .appSheetStyle(.painted)
        .task {
            Analytics.shared.log(.manageSubscriptionOpened(source: source))
            await load()
        }
        .sheet(item: $presentedOffer) { offer in
            AbandonedCheckoutRescueSheet(offer: offer, analyticsSource: source, decline: "pro_manage", onDecline: openApplePage) {}
        }
    }

    @ViewBuilder
    private func words(_ layout: PaintedLayout) -> some View {
        if let books, books.isEmpty {
            PaintedWords(title: NSLocalizedString("paywall_success_title", comment: ""), layout: layout) {
                PaintedText(text: nextDate, font: layout.textFont)
            }
        } else {
            VStack(spacing: 0) {
                Text("pro_status_reading")
                    .font(.title3)
                    .foregroundStyle(AppColors.secondaryText)
                Text(ReadingStatsView.bigNumber(ReadingStatsView.duration(seconds), size: min(digitSize, 70) * layout.titleScale))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                PaintedText(text: nextDate, font: layout.textFont)
                    .padding(.top, 6)
            }
        }
    }

    private var nextDate: String {
        func text(_ key: String) -> String { NSLocalizedString(key, comment: "") }
        if status.isLifetime { return text("pro_status_forever") }
        guard let end = status.expirationDate else { return "" }
        if status.hasBillingIssue { return text("paywall_ended_payment_line") }
        guard status.willRenew else { return String(format: text("pro_status_ends"), end.dayText) }
        guard let price = proPurchase.pricePhrase(of: status.productID) else {
            return String(format: text(status.isInTrial ? "pro_trial_until" : "manage_subscription_renews_format"), end.dayText)
        }
        return String(format: text(status.isInTrial ? "pro_status_trial" : "pro_status_renews"), end.dayText, price)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.bottom, 8)
            }
            if status.isCancelledPendingExpiry {
                Button("pro_keep") { manage() }
                    .buttonStyle(PaintedButtonStyle())
                if let lifetime {
                    link(Text(String(format: NSLocalizedString("pro_once", comment: ""), lifetime.displayPrice))) { buy(lifetime) }
                }
            } else {
                Button("desk_open_continue_button", action: read)
                    .buttonStyle(PaintedButtonStyle())
                if !status.isLifetime {
                    link(Text("pro_manage"), action: manage)
                }
            }
        }
        .disabled(isBusy)
        .opacity(isBusy ? 0.5 : 1)
    }

    private func link(_ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.body.weight(.medium))
                .foregroundStyle(AppColors.accentBlue)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    /// What this device knows comes first, the store's answer takes a moment.
    private func load() async {
        for asksStore in [false, true] {
            let status = await proPurchase.refreshSubscriptionStatus(forceRefresh: asksStore)
            if status.isLapsedSubscriber { return withAnimation { hasEnded = true } }
            await count(since: status.effectiveReadingStartDate(hasProAccess: proPurchase.hasProAccess))
        }
        // The lower price is for people who are leaving, not for everybody who looks here.
        offer = status.isCancelledPendingExpiry ? await proPurchase.resolveCancelRetentionOffer() : nil
    }

    private func count(since start: Date?) async {
        guard let start else { return books = [] }
        let all = (try? await AppModule.shared?.books.allOnce()) ?? []
        let reading = ReadingPeriod.reading(since: start, in: ReadingStatsStore.shared.snapshot(for: .summary).dailyStats)
        seconds = reading.seconds
        books = reading.books.compactMap { entry in all.first { $0.id?.string == entry.id }.map { ($0, entry.seconds) } }
    }

    private func read() {
        Task {
            let books = (try? await AppModule.shared?.books.allOnce()) ?? []
            guard let book = ContinueReadingSelector.select(from: books, lastReadIds: LastReadBooks.orderedIds)?.id else { return dismiss() }
            AppIntentNavigationCoordinator.shared.request(.openBook(bookId: book))
        }
    }

    /// Apple's page is one tap away. Only a lower price comes first, and it leads there as well.
    private func manage() {
        guard let offer else { return openApplePage() }
        Analytics.shared.log(.retentionOfferShown(productID: offer.targetProductID, kind: offer.kind.rawValue, savingsPercent: offer.savingsPercent))
        presentedOffer = offer
    }

    private func openApplePage() {
        let didRenew = status.willRenew
        Task {
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
               (try? await AppStore.showManageSubscriptions(in: scene)) != nil {
                await load()
                if didRenew, offer != nil, let end = status.expirationDate {
                    ProDeskNotice.markNoticed(.leaving, end: end)
                    manage()
                }
            } else if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                await UIApplication.shared.open(url)
            }
        }
    }

    private func buy(_ product: ProStoreProduct) {
        isBusy = true
        errorMessage = nil
        Task {
            do {
                try await proPurchase.purchase(product, source: "pro_status_lifetime")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await load()
            } catch ProPurchaseError.userCancelled {
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}
