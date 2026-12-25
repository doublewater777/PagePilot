//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import StoreKit
import SwiftUI
import UIKit

// MARK: - Abandoned Checkout Rescue Sheet

struct AbandonedCheckoutRescueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let offer: ProResolvedOffer
    let analyticsSource: String
    var decline: LocalizedStringKey? = nil
    var onDecline: () -> Void = {}
    let onPurchaseSuccess: () -> Void

    @State private var isPurchasing = false
    @State private var errorMessage: String?
    @State private var didAccept = false

    private var isWelcomeSpecial: Bool { offer.kind == .welcomeSpecialOffer }
    private var isSpecialHighlight: Bool {
        offer.kind == .welcomeSpecialOffer || offer.kind == .trialCancelSpecialOffer || offer.kind == .comebackSpecialOffer
    }

    private var titleKey: String {
        switch offer.kind {
        case .welcomeSpecialOffer: return "welcome_offer_title"
        case .trialCancelSpecialOffer: return "trial_cancel_offer_title"
        case .comebackSpecialOffer: return "comeback_offer_title"
        case .abandonedCheckoutRescue, .cancelRetention, .winBack: return "rescue_offer_title"
        }
    }

    private var subtitleKey: String {
        switch offer.kind {
        case .welcomeSpecialOffer: return "welcome_offer_subtitle"
        case .trialCancelSpecialOffer: return "trial_cancel_offer_subtitle"
        case .comebackSpecialOffer: return "comeback_offer_subtitle"
        case .abandonedCheckoutRescue, .cancelRetention, .winBack: return "rescue_offer_subtitle"
        }
    }

    private var effectiveDeclineKey: LocalizedStringKey {
        if let decline { return decline }
        switch offer.kind {
        case .welcomeSpecialOffer: return "welcome_offer_decline"
        case .trialCancelSpecialOffer: return "trial_cancel_offer_decline"
        case .comebackSpecialOffer: return "comeback_offer_decline"
        case .abandonedCheckoutRescue, .cancelRetention, .winBack: return "rescue_offer_decline"
        }
    }

    private var planTitle: String {
        if offer.isFirstYear { return homeL10n("rescue_offer_one_year") }
        switch offer.planKind {
        case .yearly: return homeL10n("paywall_option_yearly")
        case .monthly: return homeL10n("paywall_option_monthly")
        case .lifetime: return homeL10n("paywall_option_lifetime")
        }
    }

    var body: some View {
        PaintedReader { layout in
            PaintedTab(layout: layout, title: nil, artHeight: layout.size.height * 0.24...layout.size.height * 0.6, overlap: 16) {
                PaywallStudy(layout: layout, scale: 1.5)
            } actions: {
                HomePaintedCloseBar(layout: layout, brandTitle: isSpecialHighlight ? "PagePilot Pro" : nil, isDisabled: isPurchasing) { dismiss() }
            } page: {
                VStack(spacing: 0) {
                    if isWelcomeSpecial, let expiresAt = offer.expiresAt {
                        welcomeCountdownBadge(until: expiresAt)
                            .padding(.bottom, 12)
                    } else if offer.kind == .trialCancelSpecialOffer || offer.kind == .comebackSpecialOffer {
                        specialOfferPill(
                            icon: offer.kind == .trialCancelSpecialOffer ? "sparkles" : "gift.fill",
                            textKey: offer.kind == .trialCancelSpecialOffer ? "trial_cancel_offer_pill" : "comeback_offer_pill"
                        )
                        .padding(.bottom, 12)
                    }
                    PaintedWords(title: homeL10n(titleKey), layout: layout) {
                        PaintedText(text: homeL10n(subtitleKey), font: layout.textFont)
                    }
                    priceCard.padding(.vertical, 22)
                    if let errorMessage {
                        Text(errorMessage).font(.footnote).foregroundStyle(.red).padding(.bottom, 12)
                    }
                    Button(action: acceptOffer) {
                        if isPurchasing {
                            ProgressView().tint(AppColors.primaryButtonForeground)
                        } else {
                            let ctaKey: String = {
                                switch offer.kind {
                                case .welcomeSpecialOffer: return "welcome_offer_cta_format"
                                case .trialCancelSpecialOffer: return "trial_cancel_offer_cta_format"
                                case .comebackSpecialOffer: return "comeback_offer_cta_format"
                                case .cancelRetention where offer.isFirstYear: return "rescue_offer_cta_renew"
                                case .abandonedCheckoutRescue, .cancelRetention, .winBack: return "rescue_offer_cta_format"
                                }
                            }()
                            Text(homeL10n(ctaKey, offer.offerDisplayPrice))
                        }
                    }
                    .buttonStyle(PaintedButtonStyle())
                    Text(offer.renewalDisclosure).font(.caption).foregroundStyle(AppColors.secondaryText).padding(.top, 10)
                    Button {
                        dismiss()
                        onDecline()
                    } label: {
                        Text(effectiveDeclineKey).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .font(.subheadline).foregroundStyle(AppColors.secondaryText)
                }
                .multilineTextAlignment(.center)
                .disabled(isPurchasing)
                .frame(maxWidth: 480)
                .inMiddleOfPaper(layout)
            }
        }
        .appSheetStyle(.painted)
        .onDisappear {
            guard !didAccept else { return }
            if isWelcomeSpecial {
                Analytics.shared.log(.welcomeSpecialOfferDismissed(productID: offer.targetProductID, source: analyticsSource))
            } else {
                Analytics.shared.log(.rescueOfferDismissed(productID: offer.targetProductID, source: analyticsSource))
            }
        }
    }

    @ViewBuilder
    private func welcomeCountdownBadge(until expiresAt: Date) -> some View {
        TimelineView(.periodic(from: .now, by: reduceMotion ? 30 : 1)) { context in
            let now = context.date
            let isExpired = expiresAt <= now
            let clock = WelcomeSpecialOfferState.countdownClockText(until: expiresAt, now: now)
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.caption.weight(.semibold))
                Text(homeL10n("welcome_offer_countdown_pill", clock))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(AppColors.accentBlue)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
            .overlay(Capsule().stroke(AppColors.accentBlue.opacity(0.24), lineWidth: 0.75))
            .onChange(of: isExpired) { _, expired in
                if expired, !isPurchasing {
                    ProPurchaseManager.shared.checkWelcomeOfferExpiration()
                    dismiss()
                }
            }
        }
    }

    private func specialOfferPill(icon: String, textKey: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            Text(homeL10n(textKey))
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(AppColors.accentBlue)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
        .overlay(Capsule().stroke(AppColors.accentBlue.opacity(0.24), lineWidth: 0.75))
    }

    private var priceCard: some View {
        let plan = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(planTitle).font(.headline).foregroundStyle(AppColors.primaryText)
                Text(homeL10n("rescue_offer_badge_format", offer.savingsPercent))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(AppColors.primaryButtonFill, in: Capsule())
            }
            if isWelcomeSpecial {
                Text("welcome_offer_price_note")
                    .font(.caption)
                    .foregroundStyle(AppColors.secondaryText)
            }
        }
        let prices = HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(offer.referenceDisplayPrice).font(.subheadline).strikethrough().foregroundStyle(AppColors.secondaryText)
            Text(offer.offerDisplayPrice).font(.system(.title, design: .serif, weight: .bold)).foregroundStyle(AppColors.primaryText)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { plan; Spacer(minLength: 0); prices }
            VStack(alignment: .leading, spacing: 8) { plan; prices }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1).minimumScaleFactor(0.6).padding(16)
        .homeRimCard(
            cornerRadius: 16,
            colorScheme: colorScheme,
            border: isSpecialHighlight ? AppColors.accentBlue.opacity(0.55) : nil,
            lineWidth: isSpecialHighlight ? 1.4 : 0.75
        )
        .accessibilityElement(children: .combine)
    }

    private func acceptOffer() {
        guard !isPurchasing else { return }
        if isWelcomeSpecial, let expiresAt = offer.expiresAt, expiresAt <= Date() {
            ProPurchaseManager.shared.checkWelcomeOfferExpiration()
            dismiss()
            return
        }
        homeImpact(.medium)
        if offer.isDebugPreview {
            didAccept = true
            dismiss()
            return
        }
        isPurchasing = true
        errorMessage = nil
        Task {
            do {
                let sourceTag = isWelcomeSpecial ? "\(analyticsSource)_welcome_offer" : "\(analyticsSource)_rescue"
                try await ProPurchaseManager.shared.purchaseOffer(offer, source: sourceTag)
                didAccept = true
                dismiss()
                onPurchaseSuccess()
            } catch let error as ProPurchaseError where error == .userCancelled {
                isPurchasing = false
            } catch {
                errorMessage = error.localizedDescription
                isPurchasing = false
            }
        }
    }
}

// MARK: - Pro Subscription Status

struct ProStatusView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 52
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @State private var seconds = 0
    @State private var books: [(book: Book, seconds: Int)]?
    @State private var offer: ProResolvedOffer?
    @State private var presentedOffer: ProResolvedOffer?
    @State private var showCancelSurvey = false
    @State private var hasEnded = ProPurchaseManager.shared.subscriptionStatus.isLapsedSubscriber
    @State private var isBusy = false
    @State private var errorMessage: String?
    let source: String

    private var status: ProSubscriptionStatus { proPurchase.subscriptionStatus }
    private var lifetime: ProStoreProduct? { proPurchase.products.first { $0.planKind == .lifetime } }

    var body: some View {
        if hasEnded {
            PaywallView(context: .ended, analyticsSource: source)
                .onAppear { if let end = status.expirationDate { ProDeskNotice.markNoticed(.ended, end: end) } }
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
                HomePaintedCloseBar(layout: layout, brandTitle: "PagePilot Pro", isDisabled: isBusy) { dismiss() }
            } page: {
                VStack(spacing: 0) {
                    words(layout)
                    buttons.padding(.top, 26)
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
        .sheet(isPresented: $showCancelSurvey) {
            CancelSubscriptionSurveySheet(
                subscriptionStatus: status,
                readingSeconds: seconds,
                bookCount: books?.count ?? 0,
                onSkipToManage: {
                    showCancelSurvey = false
                    openApplePage()
                },
                onCompleted: { submission in
                    showCancelSurvey = false
                    Task {
                        if let payload = try? FeedbackPayloadBuilder().build(message: submission.formattedMessage) {
                            try? await FeedbackSubmissionService().submit(payload)
                        }
                    }
                    Task { @MainActor in
                        if submission.prefersRetentionOffer {
                            let resolved: ProResolvedOffer?
                            if let existingOffer = offer {
                                resolved = existingOffer
                            } else {
                                resolved = await proPurchase.resolveCancelRetentionOffer(forceRefresh: false)
                            }
                            if let resolved {
                                offer = resolved
                                Analytics.shared.log(.retentionOfferShown(
                                    productID: resolved.targetProductID,
                                    kind: resolved.kind.rawValue,
                                    savingsPercent: resolved.savingsPercent
                                ))
                                presentedOffer = resolved
                                return
                            }
                        }
                        openApplePage()
                    }
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder
    private func words(_ layout: PaintedLayout) -> some View {
        if let books, books.isEmpty {
            PaintedWords(title: homeL10n("paywall_success_title"), layout: layout) {
                PaintedText(text: nextDate, font: layout.textFont)
            }
        } else {
            VStack(spacing: 0) {
                Text("pro_status_reading").font(.title3).foregroundStyle(AppColors.secondaryText)
                Text(ReadingStatsView.bigNumber(ReadingStatsView.duration(seconds), size: min(digitSize, 70) * layout.titleScale))
                    .foregroundStyle(AppColors.primaryText).lineLimit(1).minimumScaleFactor(0.6)
                PaintedText(text: nextDate, font: layout.textFont).padding(.top, 6)
            }
        }
    }

    private var nextDate: String {
        if status.isLifetime { return homeL10n("pro_status_forever") }
        guard let end = status.expirationDate else { return "" }
        if status.hasBillingIssue { return homeL10n("paywall_ended_payment_line") }
        guard status.willRenew else { return homeL10n("pro_status_ends", end.dayText) }
        guard let price = proPurchase.pricePhrase(of: status.productID) else {
            return homeL10n(status.isInTrial ? "pro_trial_until" : "manage_subscription_renews_format", end.dayText)
        }
        return homeL10n(status.isInTrial ? "pro_status_trial" : "pro_status_renews", end.dayText, price)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red).padding(.bottom, 8)
            }
            if status.isCancelledPendingExpiry {
                Button("pro_keep", action: manage).buttonStyle(PaintedButtonStyle())
                if let lifetime { link(Text(homeL10n("pro_once", lifetime.displayPrice))) { buy(lifetime) } }
            } else {
                Button("desk_open_continue_button", action: read).buttonStyle(PaintedButtonStyle())
                if !status.isLifetime { link(Text("pro_manage"), action: manage) }
            }
        }
        .disabled(isBusy)
        .opacity(isBusy ? 0.5 : 1)
    }

    private func link(_ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title.font(.body.weight(.medium)).foregroundStyle(AppColors.accentBlue).frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    private func load() async {
        for asksStore in [false, true] {
            let status = await proPurchase.refreshSubscriptionStatus(forceRefresh: asksStore)
            if status.isLapsedSubscriber { return withAnimation { hasEnded = true } }
            await count(since: status.effectiveReadingStartDate(hasProAccess: proPurchase.hasProAccess))
        }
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

    private func manage() {
        if let offer {
            Analytics.shared.log(.retentionOfferShown(productID: offer.targetProductID, kind: offer.kind.rawValue, savingsPercent: offer.savingsPercent))
            presentedOffer = offer
            return
        }
        if status.willRenew && !status.isLifetime {
            showCancelSurvey = true
            return
        }
        openApplePage()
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
                homeNotify(.success)
                await load()
            } catch ProPurchaseError.userCancelled {
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

// MARK: - 3-Step Targeted Cancel Subscription Survey

enum CancelSurveyReason: String, CaseIterable, Identifiable {
    case priceTooHigh
    case notReadingEnough
    case remoteNotSmooth
    case preferOtherReader

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .priceTooHigh: return "cancel_survey_r_price"
        case .notReadingEnough: return "cancel_survey_r_low_usage"
        case .remoteNotSmooth: return "cancel_survey_r_remote"
        case .preferOtherReader: return "cancel_survey_r_other_app"
        }
    }

    var prefersRetentionOffer: Bool {
        self == .priceTooHigh
    }
}

enum CancelSurveyDissatisfaction: String, CaseIterable, Identifiable {
    case watchSleepOrDisconnect
    case hardToImport
    case pdfExperience
    case icloudSync

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .watchSleepOrDisconnect: return "cancel_survey_d_watch"
        case .hardToImport: return "cancel_survey_d_import"
        case .pdfExperience: return "cancel_survey_d_pdf"
        case .icloudSync: return "cancel_survey_d_icloud"
        }
    }
}

enum CancelSurveyWishFeature: String, CaseIterable, Identifiable {
    case betterPricing
    case controlOtherApps
    case strongerPDF
    case notesSyncPKM

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .betterPricing: return "cancel_survey_w_price"
        case .controlOtherApps: return "cancel_survey_w_control_other"
        case .strongerPDF: return "cancel_survey_w_pdf"
        case .notesSyncPKM: return "cancel_survey_w_notes_sync"
        }
    }
}

struct CancelSurveySubmission: Equatable {
    let reason: CancelSurveyReason?
    let dissatisfactions: [CancelSurveyDissatisfaction]
    let dissatisfactionNote: String
    let wishFeatures: [CancelSurveyWishFeature]
    let wishNote: String
    let productID: String?
    let isInTrial: Bool
    let readingSeconds: Int
    let bookCount: Int

    var prefersRetentionOffer: Bool {
        reason?.prefersRetentionOffer == true || wishFeatures.contains(.betterPricing)
    }

    var formattedMessage: String {
        let minutes = max(0, readingSeconds / 60)
        let planLabel = [productID ?? "unknown", isInTrial ? "trial" : "paid"].joined(separator: " / ")
        let reasonText = reason?.rawValue ?? "none"
        let disList = dissatisfactions.map(\.rawValue).joined(separator: ", ")
        let wishList = wishFeatures.map(\.rawValue).joined(separator: ", ")

        var lines: [String] = [
            "[CancelSurvey]",
            "Plan: \(planLabel)",
            "Usage: \(minutes)min, \(bookCount) books",
            "1. Why: \(reasonText)",
            "2. Dissatisfied: \(disList.isEmpty ? "none" : disList)",
        ]
        let trimmedDis = dissatisfactionNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDis.isEmpty {
            lines.append("2b. Note: \(String(trimmedDis.prefix(400)))")
        }
        lines.append("3. Wish: \(wishList.isEmpty ? "none" : wishList)")
        let trimmedWish = wishNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedWish.isEmpty {
            lines.append("3b. WishNote: \(String(trimmedWish.prefix(400)))")
        }
        return lines.joined(separator: "\n")
    }
}

struct CancelSubscriptionSurveySheet: View {
    let subscriptionStatus: ProSubscriptionStatus
    let readingSeconds: Int
    let bookCount: Int
    let onSkipToManage: () -> Void
    let onCompleted: (CancelSurveySubmission) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var step = 1
    @State private var selectedReason: CancelSurveyReason?
    @State private var selectedDissatisfactions: Set<CancelSurveyDissatisfaction> = []
    @State private var dissatisfactionNote = ""
    @State private var selectedWishes: Set<CancelSurveyWishFeature> = []
    @State private var wishNote = ""

    private var cardFill: Color {
        colorScheme == .dark ? AppColors.cardBackground : Color(red: 1.0, green: 0.992, blue: 0.976)
    }

    private var canAdvance: Bool {
        switch step {
        case 1: return selectedReason != nil
        case 2: return !selectedDissatisfactions.isEmpty || !dissatisfactionNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return true
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                progressBar
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        stepHeader
                        stepContent
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)

                footerBar
            }
            .background(AppColors.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step > 1 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AppColors.primaryText)
                        }
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(homeL10n("cancel_survey_step_format", step, 3))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppColors.secondaryText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(homeL10n("cancel_survey_skip"), action: onSkipToManage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                }
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                Capsule()
                    .fill(AppColors.accentBlue)
                    .frame(width: geo.size.width * CGFloat(step) / 3.0)
                    .animation(.spring(response: 0.32, dampingFraction: 0.85), value: step)
            }
        }
        .frame(height: 4)
    }

    private var stepHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(homeL10n(stepTitleKey))
                .font(.system(size: 24, weight: .bold, design: .serif))
                .foregroundStyle(AppColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(homeL10n(stepSubtitleKey))
                .font(.subheadline)
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private var stepTitleKey: String {
        switch step {
        case 1: return "cancel_survey_q1_title"
        case 2: return "cancel_survey_q2_title"
        default: return "cancel_survey_q3_title"
        }
    }

    private var stepSubtitleKey: String {
        switch step {
        case 1: return "cancel_survey_q1_subtitle"
        case 2: return "cancel_survey_q2_subtitle"
        default: return "cancel_survey_q3_subtitle"
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 1:
            optionGroup {
                ForEach(Array(CancelSurveyReason.allCases.enumerated()), id: \.element.id) { index, item in
                    selectableRow(
                        title: homeL10n(item.localizationKey),
                        isSelected: selectedReason == item,
                        isMultiSelect: false
                    ) {
                        homeImpact()
                        selectedReason = item
                    }
                    if index < CancelSurveyReason.allCases.count - 1 {
                        Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.32 : 0.55)
                    }
                }
            }

        case 2:
            optionGroup {
                ForEach(Array(CancelSurveyDissatisfaction.allCases.enumerated()), id: \.element.id) { index, item in
                    let isOn = selectedDissatisfactions.contains(item)
                    selectableRow(
                        title: homeL10n(item.localizationKey),
                        isSelected: isOn,
                        isMultiSelect: true
                    ) {
                        homeImpact()
                        if isOn { selectedDissatisfactions.remove(item) }
                        else { selectedDissatisfactions.insert(item) }
                    }
                    if index < CancelSurveyDissatisfaction.allCases.count - 1 {
                        Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.32 : 0.55)
                    }
                }
            }
            noteInput(
                placeholder: homeL10n("cancel_survey_q2_placeholder"),
                text: $dissatisfactionNote
            )

        default:
            optionGroup {
                ForEach(Array(CancelSurveyWishFeature.allCases.enumerated()), id: \.element.id) { index, item in
                    let isOn = selectedWishes.contains(item)
                    selectableRow(
                        title: homeL10n(item.localizationKey),
                        isSelected: isOn,
                        isMultiSelect: true
                    ) {
                        homeImpact()
                        if isOn { selectedWishes.remove(item) }
                        else { selectedWishes.insert(item) }
                    }
                    if index < CancelSurveyWishFeature.allCases.count - 1 {
                        Divider().padding(.leading, 16).opacity(colorScheme == .dark ? 0.32 : 0.55)
                    }
                }
            }
            noteInput(
                placeholder: homeL10n("cancel_survey_q3_placeholder"),
                text: $wishNote
            )
        }
    }

    private func optionGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color(red: 0.31, green: 0.24, blue: 0.16).opacity(0.07), lineWidth: 0.75)
        )
        .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.07).opacity(colorScheme == .dark ? 0.24 : 0.045), radius: 14, y: 4)
    }

    private func selectableRow(title: String, isSelected: Bool, isMultiSelect: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : (isMultiSelect ? "circle" : "circle"))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.secondaryText.opacity(0.38))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: 50)
            .background(isSelected ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.12 : 0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func noteInput(placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text, axis: .vertical)
            .lineLimit(2...4)
            .font(.subheadline)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardFill))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color(red: 0.31, green: 0.24, blue: 0.16).opacity(0.08), lineWidth: 0.75)
            )
    }

    private var footerBar: some View {
        VStack(spacing: 0) {
            Divider().opacity(colorScheme == .dark ? 0.3 : 0.5)
            Button {
                homeImpact()
                if step < 3 {
                    withAnimation(.easeInOut(duration: 0.22)) { step += 1 }
                } else {
                    let submission = CancelSurveySubmission(
                        reason: selectedReason,
                        dissatisfactions: CancelSurveyDissatisfaction.allCases.filter { selectedDissatisfactions.contains($0) },
                        dissatisfactionNote: dissatisfactionNote,
                        wishFeatures: CancelSurveyWishFeature.allCases.filter { selectedWishes.contains($0) },
                        wishNote: wishNote,
                        productID: subscriptionStatus.productID,
                        isInTrial: subscriptionStatus.isInTrial,
                        readingSeconds: readingSeconds,
                        bookCount: bookCount
                    )
                    onCompleted(submission)
                }
            } label: {
                Text(homeL10n(step < 3 ? "cancel_survey_next" : "cancel_survey_submit"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        AppColors.primaryButtonFill.opacity(canAdvance ? 1.0 : 0.35),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canAdvance)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: 560)
        }
        .background(AppColors.paper)
    }
}
