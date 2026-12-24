//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SafariServices
import SwiftUI

enum PaywallContext: Equatable {
    case general, iPadWatchRelay, cloudSync, bookLimit, notesLimit, readingStats, aiBookPicker
    case postReadingOffer(PostReadingTrialOfferPolicy.Moment)
    case ended
}

/// The study with a wall of books, and what it costs.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .callout) private var iconWidth: CGFloat = 26
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var publicLibraryAvailability = PublicLibraryAvailabilityService.shared

    @State private var isPurchasing = false
    @State private var purchaseError: Error?
    @State private var showError = false
    @State private var showSuccess = false
    @State private var showICloudSyncHandoff = false
    @State private var didCompletePurchase = false
    @State private var trialLine: String?
    @State private var remindBeforeTrialEnds = ReadingReminderScheduler.shared.wantsTrialReminder
    @State private var trialReminderLeadDays = ReadingReminderScheduler.shared.preferredTrialReminderLeadDays
    @State private var products: [ProStoreProduct] = ProPurchaseManager.shared.loadedProductsVariant == ProPurchaseManager.shared.paywallExperimentVariant
        ? ProPurchaseManager.shared.products : []
    @State private var selectedProductID = ""
    @State private var isLoadingProducts = false
    @State private var productsLoadFailed = false
    @State private var trialEligibilityByProductID: [String: Bool] = [:]
    @State private var safariURL: IdentifiableURL?
    @State private var rescueOffer: ProResolvedOffer?
    @State private var hasOfferedRescueInSession = false
    @State private var isLeaving = false

    let context: PaywallContext
    let analyticsSource: String

    init(context: PaywallContext = .general, analyticsSource: String = "paywall_sheet") {
        self.context = context
        self.analyticsSource = analyticsSource
    }

    private var selectedProduct: ProStoreProduct? { products.first(where: { $0.id == selectedProductID }) }

    private func readingLine(since startDate: Date?, fallbackKey: String, readingKey: String) -> String {
        let days = ReadingStatsStore.shared.snapshot(for: .summary).dailyStats
        let seconds = startDate.map { ReadingPeriod.reading(since: $0, in: days).seconds } ?? 0
        return seconds < 600 ? homeL10n(fallbackKey) : homeL10n(readingKey, ReadingStatsView.duration(seconds))
    }

    private var words: (title: String, line: String?) {
        switch context {
        case .general: return (homeL10n("paywall_title"), nil)
        case .iPadWatchRelay: return (homeL10n("paywall_ipad_watch_title"), homeL10n("paywall_ipad_watch_subtitle"))
        case .cloudSync: return (homeL10n("paywall_cloud_sync_title"), homeL10n("paywall_cloud_sync_subtitle"))
        case .bookLimit: return (homeL10n("paywall_book_limit_title"), homeL10n("paywall_book_limit_subtitle", ProPurchaseManager.freeBookLimit))
        case .notesLimit: return (homeL10n("paywall_notes_limit_title"), homeL10n("paywall_notes_limit_subtitle", ProPurchaseManager.freeHighlightLimit))
        case .readingStats: return (homeL10n("stats_locked_title"), homeL10n("stats_locked_line"))
        case .aiBookPicker: return (homeL10n("paywall_ai_picker_title"), homeL10n("paywall_ai_picker_subtitle"))
        case .postReadingOffer(.firstReading):
            let anchor = PostReadingTrialOfferPolicy.valueAnchor(isWatchActivated: OnboardingProgressStore().load(platform: .iPhone).isWatchSetupComplete)
            return (homeL10n("paywall_post_reading_title"), homeL10n(anchor.subtitleKey))
        case .postReadingOffer(.finishedBook): return (homeL10n("paywall_finished_title"), homeL10n("paywall_finished_line"))
        case let .postReadingOffer(.days(days)): return (homeL10n("paywall_days_title", days), homeL10n("paywall_post_reading_subtitle"))
        case .ended:
            let status = ProPurchaseManager.shared.subscriptionStatus
            let line = status.hasBillingIssue ? homeL10n("paywall_ended_payment_line")
                : readingLine(since: status.startDate, fallbackKey: "paywall_ended_line", readingKey: "paywall_ended_reading_line")
            return (homeL10n("paywall_ended_title"), line)
        }
    }

    private var points: [(icon: String, key: String)] {
        let books = ("books.vertical", "paywall_point_books"), sync = ("icloud", "paywall_cloud_sync_title")
        let remote = ("ipad.and.iphone", "paywall_point_watch"), notes = ("highlighter", "paywall_point_notes")
        let aiPicker = ("sparkle", "paywall_point_ai_picker")
        let includeLibraryAI = publicLibraryAvailability.isAvailable
        switch context {
        case .aiBookPicker: return [aiPicker, books, sync]
        case .iPadWatchRelay: return includeLibraryAI ? [books, sync, notes, aiPicker] : [books, sync, notes]
        case .cloudSync: return includeLibraryAI ? [books, notes, remote, aiPicker] : [books, notes, remote]
        case .notesLimit: return includeLibraryAI ? [notes, books, sync, aiPicker] : [notes, books, sync]
        default: return includeLibraryAI ? [books, remote, sync, aiPicker] : [books, remote, sync]
        }
    }

    var body: some View {
        PaintedReader { layout in
            if showSuccess { ownedPage(layout).transition(.opacity) } else { offerPage(layout) }
        }
        .appSheetStyle(.painted)
        .onAppear {
            Analytics.shared.log(.paywallViewed(source: analyticsSource))
            PostReadingTrialOfferPolicy.markShown("paywall")
            Task {
                await loadProductsIfNeeded()
                await ProPurchaseManager.shared.loadOfferProducts()
            }
        }
        .onDisappear {
            guard !didCompletePurchase else { return }
            let key = ProRescueCooldownPolicy.closedCountKey
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
            Analytics.shared.log(.paywallDismissed(source: analyticsSource, selectedProductID: selectedProductID,
                                                   offeringID: selectedProduct?.offeringIdentifier ?? ""))
        }
        .alert(homeL10n(purchaseError as? ProPurchaseError == .noPurchasesToRestore ? "paywall_restore_button" : "paywall_error_title"), isPresented: $showError) {
            Button(homeL10n("ok_button"), role: .cancel) {}
        } message: {
            Text((purchaseError as? ProPurchaseError)?.localizedDescription ?? purchaseError?.localizedDescription ?? "")
        }
        .sheet(item: $safariURL) { SafariView(url: $0.url) }
        .sheet(item: $rescueOffer, onDismiss: { if isLeaving, !didCompletePurchase { dismiss() } }) { offer in
            AbandonedCheckoutRescueSheet(offer: offer, analyticsSource: analyticsSource) {
                didCompletePurchase = true
                showOwnedPage(offersICloud: true)
            }
        }
    }

    // MARK: - Before buying

    private func offerPage(_ layout: PaintedLayout) -> some View {
        PaintedTab(layout: layout, title: nil,
                   artHeight: layout.size.height * (typeSize.isAccessibilitySize ? 0.26 : 0.2)...layout.size.height * 0.6, overlap: 16) {
            PaywallStudy(layout: layout, scale: 1.5)
        } actions: {
            HomePaintedCloseBar(layout: layout, brandTitle: "PagePilot Pro", closeLabel: "paywall_close", isDisabled: isPurchasing, onClose: leave)
        } page: {
            VStack(spacing: 0) {
                PaintedWords(title: words.title, layout: layout) {
                    if let line = words.line { PaintedText(text: line, font: layout.textFont) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(points, id: \.key) { point in
                        Label {
                            Text(LocalizedStringKey(point.key)).multilineTextAlignment(.leading)
                        } icon: {
                            Image(systemName: point.icon).foregroundStyle(AppColors.accentBlue).frame(width: iconWidth)
                        }
                    }
                }
                .font(.callout).foregroundStyle(AppColors.primaryText)
                .padding(.top, 18).padding(.bottom, 20)
                activeWelcomeOfferBanner
                planCards(layout)
                trialReminder
                buyButton
                finePrint.padding(.top, 10)
                links
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .inMiddleOfPaper(layout)
        }
    }

    @ViewBuilder
    private func planCards(_ layout: PaintedLayout) -> some View {
        if products.isEmpty {
            Group {
                if productsLoadFailed { Text("paywall_load_failed_message") } else { ProgressView("paywall_loading_price") }
            }
            .font(.subheadline).foregroundStyle(AppColors.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 92).padding(.bottom, 16)
        } else {
            let inRows = typeSize.isAccessibilitySize || layout.pageWidth < 290
            let stack = inRows ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            let ordered = products.sorted { a, b in
                a.planKind.displayOrder < b.planKind.displayOrder
            }
            stack { ForEach(ordered) { planCard($0, inRow: inRows) } }.padding(.bottom, 16)
        }
    }

    private func planCopy(for product: ProStoreProduct) -> (LocalizedStringKey, String) {
        switch product.planKind {
        case .yearly: return ("paywall_plan_year", homeL10n("paywall_plan_year_line", product.formattedPrice(product.price / 12)))
        case .monthly: return ("paywall_plan_month", homeL10n("paywall_plan_month_line"))
        case .lifetime: return ("paywall_plan_once", homeL10n("paywall_plan_once_line"))
        }
    }

    private func planCard(_ product: ProStoreProduct, inRow: Bool) -> some View {
        let isSelected = product.id == selectedProductID
        let (name, line) = planCopy(for: product)
        let price = Text(product.displayPrice).font(.system(.title2, design: .serif, weight: .bold))
        let small = Text(line).font(.caption).foregroundStyle(AppColors.secondaryText)
        return Button {
            homeImpact()
            withAnimation(.easeOut(duration: 0.2)) { selectedProductID = product.id }
        } label: {
            Group {
                if inRow {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.subheadline.weight(.semibold))
                            small
                        }.multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        price
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                } else {
                    VStack(spacing: 2) {
                        Text(name).font(.subheadline.weight(.semibold))
                        price
                        small
                    }
                    .padding(.horizontal, 6).frame(minHeight: 92)
                }
            }
            .foregroundStyle(AppColors.primaryText).lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .homeRimCard(cornerRadius: 16, colorScheme: colorScheme, border: isSelected ? AppColors.accentBlue : nil, lineWidth: isSelected ? 2 : 0.75)
            .overlay(alignment: inRow ? .topLeading : .top) {
                if let tag = PaywallSubscriptionCopy.tag(
                    for: product.planKind, trialPeriod: trialPeriod(of: product), price: product.price,
                    monthlyPrice: products.first { $0.planKind == .monthly }?.price
                ) {
                    Text(tag)
                        .font(.caption2.weight(.bold)).foregroundStyle(AppColors.primaryButtonForeground)
                        .lineLimit(1).fixedSize().padding(.horizontal, 8).padding(.vertical, 2.5)
                        .background(AppColors.primaryButtonFill, in: Capsule())
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .padding(.horizontal, 14).frame(height: 0)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var trialReminder: some View {
        let withTrial = products.filter { trialEligibilityByProductID[$0.id] ?? true }
        if let period = trialPeriod(of: selectedProduct) ?? withTrial.lazy.compactMap(\.trialPeriod).first {
            let isOffered = trialPeriod(of: selectedProduct) != nil
            let totalDays = TrialEndingReminderPolicy.totalDays(for: period)
            let effectiveLead = TrialEndingReminderPolicy.leadDays(ofTrial: totalDays, preferred: trialReminderLeadDays)
            VStack(alignment: .leading, spacing: 8) {
                Toggle(
                    PaywallSubscriptionCopy.timelineReminderToggleTitle(trialPeriod: period, preferredLeadDays: effectiveLead),
                    isOn: $remindBeforeTrialEnds
                )
                .font(.subheadline).foregroundStyle(AppColors.primaryText).tint(AppColors.actionFill)
                .multilineTextAlignment(.leading)

                if isOffered, remindBeforeTrialEnds, totalDays >= 4 {
                    HStack(spacing: 8) {
                        ForEach(TrialEndingReminderPolicy.leadDayOptions.filter { $0 < totalDays }, id: \.self) { days in
                            let selected = effectiveLead == days
                            Button {
                                homeImpact()
                                trialReminderLeadDays = days
                                ReadingReminderScheduler.shared.setPreferredTrialReminderLeadDays(days)
                            } label: {
                                Text(homeL10n("paywall_trial_remind_days_option", days))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? AppColors.primaryButtonForeground : AppColors.secondaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        selected ? AppColors.primaryButtonFill : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 2).padding(.bottom, 16)
            .opacity(isOffered ? 1 : 0).disabled(!isOffered).accessibilityHidden(!isOffered)
        }
    }

    private var buyButton: some View {
        Button {
            if productsLoadFailed { Task { await loadProductsIfNeeded() } } else { purchase() }
        } label: {
            if isPurchasing {
                ProgressView().tint(AppColors.primaryButtonForeground)
            } else if productsLoadFailed {
                Text("paywall_retry_button")
            } else {
                Text(buyButtonText)
            }
        }
        .buttonStyle(PaintedButtonStyle())
        .disabled(isPurchasing || selectedProduct == nil && !productsLoadFailed)
        .opacity(selectedProduct == nil && !productsLoadFailed ? 0.4 : 1)
    }

    private var buyButtonText: String {
        guard let selectedProduct else { return homeL10n("paywall_buy_button_ineligible") }
        return PaywallSubscriptionCopy.buyButtonText(kind: selectedProduct.planKind, isTrialEligible: isTrialEligible(selectedProduct), trialPeriod: selectedProduct.trialPeriod)
    }

    private var finePrint: some View {
        ZStack(alignment: .top) {
            ForEach(products) { product in
                let isSelected = product.id == selectedProductID
                Text(PaywallSubscriptionCopy.purchaseDisclosure(
                    kind: product.planKind, displayPrice: product.displayPrice, isTrialEligible: isTrialEligible(product),
                    trialPeriod: product.trialPeriod, billingPeriod: product.billingPeriod
                ))
                .opacity(isSelected ? 1 : 0).accessibilityHidden(!isSelected)
            }
        }
        .font(.caption).foregroundStyle(AppColors.secondaryText)
    }

    private var links: some View {
        let restore = link("paywall_restore_button") { Task { await self.restore() } }.disabled(isPurchasing)
        let terms = link("paywall_terms_of_use") { safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/terms.html")!) }
        let privacy = link("paywall_privacy_policy") { safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/privacy.html")!) }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { restore; terms; privacy }
            VStack(spacing: 0) { restore; HStack(spacing: 18) { terms; privacy } }
            VStack(spacing: 0) { restore; terms; privacy }
        }
        .font(.caption).foregroundStyle(AppColors.secondaryText)
    }

    private func link(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).lineLimit(1).frame(minHeight: 40).contentShape(Rectangle()) }
    }

    // MARK: - After buying

    private func ownedPage(_ layout: PaintedLayout) -> some View {
        PaintedPage(layout: layout) {
            PaywallStudy(layout: layout, scale: 1.16)
        } words: {
            PaintedWords(title: homeL10n("paywall_success_title"), layout: layout) {
                PaintedText(text: trialLine ?? homeL10n(showICloudSyncHandoff ? "paywall_success_icloud_prompt" : "paywall_success_line"), font: layout.textFont)
                if trialLine != nil, showICloudSyncHandoff { PaintedText("paywall_success_icloud_prompt", font: layout.textFont) }
            }
        } controls: {
            VStack(spacing: 4) {
                if showICloudSyncHandoff {
                    Button("paywall_success_enable_icloud", action: enableICloudSyncAndDismiss).buttonStyle(PaintedButtonStyle())
                    Button { dismiss() } label: { Text("paywall_success_later").frame(minHeight: 44).contentShape(Rectangle()) }
                        .foregroundStyle(AppColors.secondaryText)
                } else {
                    Button("done_button") { dismiss() }.buttonStyle(PaintedButtonStyle())
                }
            }
            .padding(.top, 26).padding(.bottom, max(layout.insets.bottom, 12) + 8)
        }
    }

    private func showOwnedPage(offersICloud: Bool) {
        didCompletePurchase = true
        showICloudSyncHandoff = offersICloud && !CloudSyncPreferences.isEnabled
        homeNotify(.success)
        withAnimation(.easeOut(duration: 0.4)) { showSuccess = true }
    }

    @MainActor
    private func enableICloudSyncAndDismiss() {
        CloudSyncPreferences.isEnabled = true
        Task { await AppModule.shared?.cloudSync.syncNow() }
        dismiss()
    }

    @MainActor
    private func loadProductsIfNeeded() async {
        guard !isLoadingProducts else { return }
        let manager = ProPurchaseManager.shared
        let loaded: [ProStoreProduct]
        if !manager.products.isEmpty, manager.loadedProductsVariant == manager.paywallExperimentVariant {
            loaded = manager.products
        } else {
            isLoadingProducts = true
            productsLoadFailed = false
            loaded = await manager.loadProducts()
            isLoadingProducts = false
        }
        guard !loaded.isEmpty else {
            productsLoadFailed = true
            return
        }
        products = loaded
        selectDefaultProduct()
        trialEligibilityByProductID = await manager.trialEligibility(for: products)
        Task { _ = await manager.loadOfferProducts() }
    }

    @MainActor
    private func selectDefaultProduct() {
        guard !products.isEmpty else { return }
        let prefersOnce = context == .ended && !ProPurchaseManager.shared.subscriptionStatus.hasBillingIssue
        if let preferred = products.first(where: { $0.planKind == (prefersOnce ? .lifetime : .yearly) }) {
            selectedProductID = preferred.id
        } else if let first = products.first {
            selectedProductID = first.id
        }
    }

    @ViewBuilder
    private var activeWelcomeOfferBanner: some View {
        if case .active(_, let expiresAt) = proPurchase.welcomeOfferState, expiresAt > Date() {
            TimelineView(.periodic(from: .now, by: reduceMotion ? 30 : 1)) { context in
                let clock = WelcomeSpecialOfferState.countdownClockText(until: expiresAt, now: context.date)
                Button {
                    homeImpact()
                    Task {
                        isLeaving = false
                        _ = await offerWelcomeSpecial(activateIfEligible: false)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock")
                            .font(.caption.weight(.semibold))
                        Text(homeL10n("welcome_offer_paywall_banner", clock))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(AppColors.accentBlue)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AppColors.accentBlue.opacity(0.24), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 18)
            }
        }
    }

    private func leave() {
        guard context != .ended else { return dismiss() }
        if proPurchase.paywallExperimentVariant.supportsWelcomeSpecialOffer {
            guard proPurchase.welcomeOfferState.isEligible, !hasOfferedRescueInSession else { return dismiss() }
            Task {
                isLeaving = true
                if await !offerWelcomeSpecial(activateIfEligible: true) { dismiss() }
            }
            return
        }
        guard UserDefaults.standard.integer(forKey: ProRescueCooldownPolicy.closedCountKey) > 0,
              !ProPurchaseManager.shared.offerProducts.isEmpty else { return dismiss() }
        Task {
            isLeaving = true
            if await !offerLowerPrice() { dismiss() }
        }
    }

    @discardableResult
    private func offerWelcomeSpecial(activateIfEligible: Bool) async -> Bool {
        if activateIfEligible, hasOfferedRescueInSession { return false }
        let reference: ProStoreProduct? = {
            guard let selectedProduct else { return products.first { $0.planKind == .yearly } ?? products.first }
            return selectedProduct.planKind == .monthly ? (products.first { $0.planKind == .yearly } ?? selectedProduct) : selectedProduct
        }()
        guard let resolved = await ProPurchaseManager.shared.resolveWelcomeSpecialOffer(
            for: reference, activateIfEligible: activateIfEligible
        ) else { return false }
        hasOfferedRescueInSession = true
        Analytics.shared.log(.welcomeSpecialOfferShown(
            productID: resolved.targetProductID,
            referenceProductID: reference?.id ?? resolved.referenceDisplayPrice,
            savingsPercent: resolved.savingsPercent,
            source: analyticsSource
        ))
        rescueOffer = resolved
        return true
    }

    @discardableResult
    private func offerLowerPrice() async -> Bool {
        guard !proPurchase.paywallExperimentVariant.supportsWelcomeSpecialOffer else {
            return await offerWelcomeSpecial(activateIfEligible: true)
        }
        guard ProRescueCooldownPolicy.canPresent(alreadyShownInSession: hasOfferedRescueInSession), let selectedProduct else { return false }
        let reference = selectedProduct.planKind == .monthly ? products.first { $0.planKind == .yearly } ?? selectedProduct : selectedProduct
        guard let resolved = await ProPurchaseManager.shared.resolveAbandonedCheckoutRescue(for: reference) else { return false }
        hasOfferedRescueInSession = true
        ProRescueCooldownPolicy.markPresented()
        Analytics.shared.log(.rescueOfferShown(
            productID: resolved.targetProductID, referenceProductID: reference.id,
            savingsPercent: resolved.savingsPercent, source: analyticsSource
        ))
        rescueOffer = resolved
        return true
    }

    private func purchase() {
        guard let selectedProduct else { return }
        let isTrial = isTrialEligible(selectedProduct), activeTrialPeriod = trialPeriod(of: selectedProduct)
        isPurchasing = true
        Task {
            do {
                try await ProPurchaseManager.shared.purchase(selectedProduct, source: analyticsSource, isTrialEligible: isTrial)
                didCompletePurchase = true
                if let activeTrialPeriod {
                    let willRemind = await startTrial(of: selectedProduct, for: activeTrialPeriod)
                    Analytics.shared.log(.trialActivated(
                        productID: selectedProduct.id, source: analyticsSource,
                        reminderEnabled: willRemind, offeringID: selectedProduct.offeringIdentifier
                    ))
                }
                showOwnedPage(offersICloud: true)
            } catch let error as ProPurchaseError where error == .userCancelled {
                await offerLowerPrice()
            } catch {
                let message = (error as? ProPurchaseError).map { String(describing: $0) } ?? error.localizedDescription
                Analytics.shared.log(.purchaseFailed(error: message, productID: selectedProduct.id, source: analyticsSource))
                purchaseError = error
                showError = true
            }
            isPurchasing = false
        }
    }

    private func startTrial(of product: ProStoreProduct, for period: PaywallTrialPeriod) async -> Bool {
        let reminders = ReadingReminderScheduler.shared
        UserDefaults.standard.set(remindBeforeTrialEnds, forKey: ReadingReminderScheduler.wantsTrialReminderKey)
        reminders.setPreferredTrialReminderLeadDays(trialReminderLeadDays)
        if remindBeforeTrialEnds { await reminders.requestAuthorizationIfUndecided(source: "trial") }

        var status = await ProPurchaseManager.shared.refreshSubscriptionStatus()
        let days = TrialEndingReminderPolicy.totalDays(for: period)
        if status.expirationDate == nil {
            status = ProSubscriptionStatus(
                isActive: true, productID: product.id, planKind: product.planKind, willRenew: true,
                expirationDate: Calendar.current.date(byAdding: .day, value: days, to: Date()),
                isInTrial: true, hasPriorSubscription: true, startDate: Date()
            )
        }
        let willRemind = await reminders.refreshTrialReminder(status)
        guard let end = status.expirationDate else { return willRemind }
        if willRemind, let reminder = TrialEndingReminderPolicy.fireDate(
            endingAt: end,
            totalDays: days,
            preferredLeadDays: reminders.preferredTrialReminderLeadDays
        ) {
            trialLine = homeL10n("paywall_success_trial_reminded", reminder.dayText, end.dayText)
        } else {
            trialLine = homeL10n(remindBeforeTrialEnds ? "paywall_success_trial_desk" : "paywall_success_trial", end.dayText)
        }
        return willRemind
    }

    private func isTrialEligible(_ product: ProStoreProduct) -> Bool {
        product.trialPeriod != nil && (trialEligibilityByProductID[product.id] ?? false)
    }

    private func trialPeriod(of product: ProStoreProduct?) -> PaywallTrialPeriod? {
        product.flatMap { isTrialEligible($0) ? $0.trialPeriod : nil }
    }

    @MainActor
    private func restore() async {
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            guard try await ProPurchaseManager.shared.restorePurchases() else { throw ProPurchaseError.noPurchasesToRestore }
            showOwnedPage(offersICloud: false)
        } catch {
            purchaseError = error
            showError = true
        }
    }
}

/// A chair, a lamp and a wall of books
struct PaywallStudy: View {
    let layout: PaintedLayout
    let scale: CGFloat

    var body: some View {
        PaintedScene(name: "PaywallStudy", scale: layout.isWide ? 1 : scale,
                     point: UnitPoint(x: 0.455, y: 0.73), spot: UnitPoint(x: 0.5, y: 0.6)) { _ in }
            .paintedEdges(layout)
            .accessibilityHidden(true)
    }
}
