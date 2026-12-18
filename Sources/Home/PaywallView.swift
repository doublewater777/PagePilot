//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SafariServices
import SwiftUI

enum PaywallContext: Equatable {
    case general
    case iPadWatchRelay
    case cloudSync
    case bookLimit
    case notesLimit
    case readingStats
    case postReadingOffer(PostReadingTrialOfferPolicy.Moment)
    /// The trial or the subscription is over.
    case ended
}

/// The study with a wall of books, and what it costs.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var iconWidth: CGFloat = 26

    @State private var isPurchasing = false
    @State private var purchaseError: Error?
    @State private var showError = false
    @State private var showSuccess = false
    @State private var showICloudSyncHandoff = false
    @State private var didCompletePurchase = false
    /// When the first payment is, after a trial has started
    @State private var trialLine: String?
    @State private var remindBeforeTrialEnds = true
    @State private var products: [ProStoreProduct] = ProPurchaseManager.shared.products
    @State private var selectedProductID: String = ""
    @State private var isLoadingProducts = false
    @State private var productsLoadFailed = false
    @State private var trialEligibilityByProductID: [String: Bool] = [:]
    @State private var safariURL: IdentifiableURL?
    @State private var rescueOffer: ProResolvedOffer?
    @State private var hasOfferedRescueInSession = false
    /// The lower price came when somebody was about to close the page.
    @State private var isLeaving = false

    let context: PaywallContext
    let analyticsSource: String

    init(
        context: PaywallContext = .general,
        analyticsSource: String = "paywall_sheet"
    ) {
        self.context = context
        self.analyticsSource = analyticsSource
    }

    private var selectedProduct: ProStoreProduct? {
        products.first(where: { $0.id == selectedProductID })
    }

    /// What brought the reader here
    private var words: (title: String, line: String?) {
        func text(_ key: String) -> String { NSLocalizedString(key, comment: "") }
        switch context {
        case .general:
            return (text("paywall_title"), nil)
        case .iPadWatchRelay:
            return (text("paywall_ipad_watch_title"), text("paywall_ipad_watch_subtitle"))
        case .cloudSync:
            return (text("paywall_cloud_sync_title"), text("paywall_cloud_sync_subtitle"))
        case .bookLimit:
            return (text("paywall_book_limit_title"),
                    String(format: text("paywall_book_limit_subtitle"), ProPurchaseManager.freeBookLimit))
        case .notesLimit:
            return (text("paywall_notes_limit_title"),
                    String(format: text("paywall_notes_limit_subtitle"), ProPurchaseManager.freeHighlightLimit))
        case .readingStats:
            return (text("stats_locked_title"), text("stats_locked_line"))
        case .postReadingOffer(.firstReading):
            let anchor = PostReadingTrialOfferPolicy.valueAnchor(
                isWatchActivated: OnboardingProgressStore().load(platform: .iPhone).isWatchSetupComplete
            )
            return (text("paywall_post_reading_title"), text(anchor.subtitleKey))
        case .postReadingOffer(.finishedBook):
            return (text("paywall_finished_title"), text("paywall_finished_line"))
        case let .postReadingOffer(.days(days)):
            return (String(format: text("paywall_days_title"), days), text("paywall_post_reading_subtitle"))
        case .ended:
            let status = ProPurchaseManager.shared.subscriptionStatus
            let days = ReadingStatsStore.shared.snapshot(for: .summary).dailyStats
            let seconds = status.startDate.map { ReadingPeriod.reading(since: $0, in: days).seconds } ?? 0
            return (text("paywall_ended_title"), status.hasBillingIssue ? text("paywall_ended_payment_line")
                : seconds < 600 ? text("paywall_ended_line") : String(format: text("paywall_ended_reading_line"), ReadingStatsView.duration(seconds)))
        }
    }

    /// Leaves out what the title says already.
    private var points: [(icon: String, key: String)] {
        let books = ("books.vertical", "paywall_point_books")
        let sync = ("icloud", "paywall_cloud_sync_title")
        let remote = ("ipad.and.iphone", "paywall_point_watch")
        let notes = ("highlighter", "paywall_point_notes")
        switch context {
        case .iPadWatchRelay: return [books, sync, notes]
        case .cloudSync: return [books, notes, remote]
        case .notesLimit: return [notes, books, sync]
        case .general, .bookLimit, .readingStats, .postReadingOffer, .ended: return [books, remote, sync]
        }
    }

    var body: some View {
        PaintedReader { layout in
            if showSuccess {
                ownedPage(layout).transition(.opacity)
            } else {
                offerPage(layout)
            }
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
            if !didCompletePurchase {
                let key = ProRescueCooldownPolicy.closedCountKey
                UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
                Analytics.shared.log(.paywallDismissed(
                    source: analyticsSource,
                    selectedProductID: selectedProductID,
                    offeringID: selectedProduct?.offeringIdentifier ?? ""
                ))
            }
        }
        .alert(
            NSLocalizedString(purchaseError as? ProPurchaseError == .noPurchasesToRestore ? "paywall_restore_button" : "paywall_error_title", comment: ""),
            isPresented: $showError
        ) {
            Button(NSLocalizedString("ok_button", comment: ""), role: .cancel) {}
        } message: {
            if let error = purchaseError as? ProPurchaseError {
                Text(error.localizedDescription)
            } else {
                Text(purchaseError?.localizedDescription ?? "")
            }
        }
        .sheet(item: $safariURL) { identifiableURL in
            SafariView(url: identifiableURL.url)
        }
        .sheet(item: $rescueOffer, onDismiss: { if isLeaving, !didCompletePurchase { dismiss() } }) { offer in
            AbandonedCheckoutRescueSheet(
                offer: offer,
                analyticsSource: analyticsSource,
                onPurchaseSuccess: {
                    didCompletePurchase = true
                    showOwnedPage(offersICloud: true)
                }
            )
        }
    }

    // MARK: - Before buying

    private func offerPage(_ layout: PaintedLayout) -> some View {
        PaintedTab(layout: layout, title: nil,
                   artHeight: layout.size.height * (typeSize.isAccessibilitySize ? 0.26 : 0.2)...layout.size.height * 0.6, overlap: 16) {
            PaywallStudy(layout: layout, scale: 1.5)
        } actions: {
            Text(verbatim: "PagePilot Pro")
                .font(.system(.headline, design: .serif))
                .foregroundStyle(layout.isWide ? AppColors.secondaryText : .white)
            Spacer()
            Button(action: leave) { RoundIcon(name: "xmark", onPainting: !layout.isWide) }
                .accessibilityLabel(Text("paywall_close"))
                .disabled(isPurchasing)
        } page: {
            VStack(spacing: 0) {
                PaintedWords(title: words.title, layout: layout) {
                    if let line = words.line {
                        PaintedText(text: line, font: layout.textFont)
                    }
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
                .font(.callout)
                .foregroundStyle(AppColors.primaryText)
                .padding(.top, 18)
                .padding(.bottom, 20)
                planCards(layout)
                trialReminder
                buyButton
                finePrint
                    .padding(.top, 10)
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
                if productsLoadFailed {
                    Text("paywall_load_failed_message")
                } else {
                    ProgressView("paywall_loading_price")
                }
            }
            .font(.subheadline)
            .foregroundStyle(AppColors.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 92)
            .padding(.bottom, 16)
        } else {
            let inRows = typeSize.isAccessibilitySize || layout.pageWidth < 290
            let stack = inRows ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            // Lead with the annual plan carrying the free trial and best value,
            // resolving by planKind so RevenueCat A/B offerings with custom tier IDs work seamlessly.
            let ordered = products.sorted { a, b in
                a.planKind.displayOrder < b.planKind.displayOrder
            }
            stack {
                ForEach(ordered) { planCard($0, inRow: inRows) }
            }
            .padding(.bottom, 16)
        }
    }

    private func planCard(_ product: ProStoreProduct, inRow: Bool) -> some View {
        let isSelected = product.id == selectedProductID
        let name: LocalizedStringKey
        let line: String
        switch product.planKind {
        case .yearly:
            name = "paywall_plan_year"
            line = String(format: NSLocalizedString("paywall_plan_year_line", comment: ""), product.formattedPrice(product.price / 12))
        case .monthly:
            name = "paywall_plan_month"
            line = NSLocalizedString("paywall_plan_month_line", comment: "")
        case .lifetime:
            name = "paywall_plan_once"
            line = NSLocalizedString("paywall_plan_once_line", comment: "")
        }
        let price = Text(product.displayPrice).font(.system(.title2, design: .serif, weight: .bold))
        let small = Text(line).font(.caption).foregroundStyle(AppColors.secondaryText)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.2)) { selectedProductID = product.id }
        } label: {
            Group {
                if inRow {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.subheadline.weight(.semibold))
                            small
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        price
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                } else {
                    VStack(spacing: 2) {
                        Text(name).font(.subheadline.weight(.semibold))
                        price
                        small
                    }
                    .padding(.horizontal, 6)
                    .frame(minHeight: 92)
                }
            }
            .foregroundStyle(AppColors.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isSelected ? AppColors.accentBlue : Color.paintedRim(false, colorScheme), lineWidth: isSelected ? 2 : 0.75))
            .overlay(alignment: inRow ? .topLeading : .top) {
                if let tag = PaywallSubscriptionCopy.tag(for: product.planKind, trialPeriod: trialPeriod(of: product), price: product.price,
                                                         monthlyPrice: products.first { $0.planKind == .monthly }?.price) {
                    Text(tag)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AppColors.primaryButtonForeground)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(AppColors.primaryButtonFill, in: Capsule())
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .padding(.horizontal, 14)
                        // Half of it stands above the edge.
                        .frame(height: 0)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Keeps its room while a plan without a trial is selected, so the button below does not move.
    @ViewBuilder
    private var trialReminder: some View {
        let withTrial = products.filter { trialEligibilityByProductID[$0.id] ?? true }
        if let period = trialPeriod(of: selectedProduct) ?? withTrial.lazy.compactMap(\.trialPeriod).first {
            let isOffered = trialPeriod(of: selectedProduct) != nil
            Toggle(PaywallSubscriptionCopy.timelineReminderToggleTitle(trialPeriod: period), isOn: $remindBeforeTrialEnds)
                .font(.subheadline)
                .foregroundStyle(AppColors.primaryText)
                .tint(AppColors.actionFill)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 2)
                .padding(.bottom, 16)
                .opacity(isOffered ? 1 : 0)
                .disabled(!isOffered)
                .accessibilityHidden(!isOffered)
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
        guard let selectedProduct else {
            return NSLocalizedString("paywall_buy_button_ineligible", comment: "")
        }
        return PaywallSubscriptionCopy.buyButtonText(
            kind: selectedProduct.planKind,
            isTrialEligible: isTrialEligible(selectedProduct),
            trialPeriod: selectedProduct.trialPeriod
        )
    }

    /// All the texts lie on each other, so the longest one gives the room and nothing moves.
    private var finePrint: some View {
        ZStack(alignment: .top) {
            ForEach(products) { product in
                let isSelected = product.id == selectedProductID
                Text(PaywallSubscriptionCopy.purchaseDisclosure(
                    kind: product.planKind,
                    displayPrice: product.displayPrice,
                    isTrialEligible: isTrialEligible(product),
                    trialPeriod: product.trialPeriod,
                    billingPeriod: product.billingPeriod
                ))
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(!isSelected)
            }
        }
        .font(.caption)
        .foregroundStyle(AppColors.secondaryText)
    }

    private var links: some View {
        let restore = link("paywall_restore_button") { Task { await self.restore() } }.disabled(isPurchasing)
        let terms = link("paywall_terms_of_use") {
            safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/terms.html")!)
        }
        let privacy = link("paywall_privacy_policy") {
            safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/privacy.html")!)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { restore; terms; privacy }
            VStack(spacing: 0) {
                restore
                HStack(spacing: 18) { terms; privacy }
            }
            VStack(spacing: 0) { restore; terms; privacy }
        }
        .font(.caption)
        .foregroundStyle(AppColors.secondaryText)
    }

    private func link(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).frame(minHeight: 40).contentShape(Rectangle())
        }
    }

    // MARK: - After buying

    private func ownedPage(_ layout: PaintedLayout) -> some View {
        PaintedPage(layout: layout) {
            PaywallStudy(layout: layout, scale: 1.16)
        } words: {
            PaintedWords(title: NSLocalizedString("paywall_success_title", comment: ""), layout: layout) {
                PaintedText(text: trialLine ?? NSLocalizedString(showICloudSyncHandoff ? "paywall_success_icloud_prompt" : "paywall_success_line", comment: ""),
                            font: layout.textFont)
                if trialLine != nil, showICloudSyncHandoff {
                    PaintedText("paywall_success_icloud_prompt", font: layout.textFont)
                }
            }
        } controls: {
            VStack(spacing: 4) {
                if showICloudSyncHandoff {
                    Button("paywall_success_enable_icloud", action: enableICloudSyncAndDismiss)
                        .buttonStyle(PaintedButtonStyle())
                    Button { dismiss() } label: {
                        Text("paywall_success_later").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(AppColors.secondaryText)
                } else {
                    Button("done_button") { dismiss() }
                        .buttonStyle(PaintedButtonStyle())
                }
            }
            .padding(.top, 26)
            .padding(.bottom, max(layout.insets.bottom, 12) + 8)
        }
    }

    private func showOwnedPage(offersICloud: Bool) {
        didCompletePurchase = true
        showICloudSyncHandoff = offersICloud && !CloudSyncPreferences.isEnabled
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeOut(duration: 0.4)) { showSuccess = true }
    }

    @MainActor
    private func enableICloudSyncAndDismiss() {
        CloudSyncPreferences.isEnabled = true
        Task {
            await AppModule.shared?.cloudSync.syncNow()
        }
        dismiss()
    }

    @MainActor
    private func loadProductsIfNeeded() async {
        guard !isLoadingProducts else { return }

        // Use already-loaded products if available
        if !ProPurchaseManager.shared.products.isEmpty {
            products = ProPurchaseManager.shared.products
            selectDefaultProduct()
            await refreshTrialEligibility()
            Task { _ = await ProPurchaseManager.shared.loadOfferProducts() }
            return
        }

        isLoadingProducts = true
        productsLoadFailed = false

        let loaded = await ProPurchaseManager.shared.loadProducts()
        isLoadingProducts = false

        if loaded.isEmpty {
            productsLoadFailed = true
        } else {
            products = loaded
            selectDefaultProduct()
            await refreshTrialEligibility()
            Task { _ = await ProPurchaseManager.shared.loadOfferProducts() }
        }
    }

    @MainActor
    private func selectDefaultProduct() {
        guard !products.isEmpty else { return }
        // Who let a subscription go may prefer to pay only once.
        let prefersOnce = context == .ended && !ProPurchaseManager.shared.subscriptionStatus.hasBillingIssue
        if let preferred = products.first(where: { $0.planKind == (prefersOnce ? .lifetime : .yearly) }) {
            selectedProductID = preferred.id
        } else if let first = products.first {
            selectedProductID = first.id
        }
    }

    /// Who closes the page for the second time hesitates, and sees the lower price first.
    private func leave() {
        guard context != .ended, UserDefaults.standard.integer(forKey: ProRescueCooldownPolicy.closedCountKey) > 0,
              !ProPurchaseManager.shared.offerProducts.isEmpty else { return dismiss() }
        Task {
            isLeaving = true
            if await !offerLowerPrice() { dismiss() }
        }
    }

    /// A genuine lower price, at most once per session and once a week. Returns whether there is one.
    @discardableResult
    private func offerLowerPrice() async -> Bool {
        guard ProRescueCooldownPolicy.canPresent(alreadyShownInSession: hasOfferedRescueInSession), let selectedProduct else { return false }
        // A year costs more than a month, so the comparison is always with the yearly plan then.
        let reference = selectedProduct.planKind == .monthly ? products.first { $0.planKind == .yearly } ?? selectedProduct : selectedProduct
        guard let resolved = await ProPurchaseManager.shared.resolveAbandonedCheckoutRescue(for: reference) else { return false }
        hasOfferedRescueInSession = true
        ProRescueCooldownPolicy.markPresented()
        Analytics.shared.log(.rescueOfferShown(
            productID: resolved.targetProductID,
            referenceProductID: reference.id,
            savingsPercent: resolved.savingsPercent,
            source: analyticsSource
        ))
        rescueOffer = resolved
        return true
    }

    private func purchase() {
        guard let selectedProduct = products.first(where: { $0.id == selectedProductID }) else { return }
        let isTrial = isTrialEligible(selectedProduct)
        let activeTrialPeriod = trialPeriod(of: selectedProduct)
        isPurchasing = true
        Task {
            do {
                try await ProPurchaseManager.shared.purchase(
                    selectedProduct,
                    source: analyticsSource,
                    isTrialEligible: isTrial
                )
                didCompletePurchase = true

                if let activeTrialPeriod {
                    let willRemind = await startTrial(of: selectedProduct, for: activeTrialPeriod)
                    Analytics.shared.log(.trialActivated(
                        productID: selectedProduct.id,
                        source: analyticsSource,
                        reminderEnabled: willRemind,
                        offeringID: selectedProduct.offeringIdentifier
                    ))
                }

                showOwnedPage(offersICloud: true)
            } catch let error as ProPurchaseError where error == .userCancelled {
                // Cancellation has already been recorded by the purchase manager.
                await offerLowerPrice()
            } catch let error as ProPurchaseError {
                Analytics.shared.log(.purchaseFailed(
                    error: String(describing: error),
                    productID: selectedProduct.id,
                    source: analyticsSource
                ))
                purchaseError = error
                showError = true
            } catch {
                Analytics.shared.log(.purchaseFailed(
                    error: error.localizedDescription,
                    productID: selectedProduct.id,
                    source: analyticsSource
                ))
                purchaseError = error
                showError = true
            }
            isPurchasing = false
        }
    }

    /// Keeps the promise of a reminder and says when the first payment is.
    private func startTrial(of product: ProStoreProduct, for period: PaywallTrialPeriod) async -> Bool {
        let reminders = ReadingReminderScheduler.shared
        UserDefaults.standard.set(remindBeforeTrialEnds, forKey: ReadingReminderScheduler.wantsTrialReminderKey)
        if remindBeforeTrialEnds { await reminders.requestAuthorizationIfUndecided(source: "trial") }

        var status = await ProPurchaseManager.shared.refreshSubscriptionStatus()
        let days = TrialEndingReminderPolicy.totalDays(for: period)
        if status.expirationDate == nil {
            status = ProSubscriptionStatus(isActive: true, productID: product.id, planKind: product.planKind, willRenew: true,
                                           expirationDate: Calendar.current.date(byAdding: .day, value: days, to: Date()),
                                           isInTrial: true, hasPriorSubscription: true, startDate: Date())
        }
        let willRemind = await reminders.refreshTrialReminder(status)
        guard let end = status.expirationDate else { return willRemind }
        if willRemind, let reminder = TrialEndingReminderPolicy.fireDate(endingAt: end, totalDays: days) {
            trialLine = String(format: NSLocalizedString("paywall_success_trial_reminded", comment: ""), reminder.dayText, end.dayText)
        } else {
            trialLine = String(format: NSLocalizedString(remindBeforeTrialEnds ? "paywall_success_trial_desk" : "paywall_success_trial", comment: ""), end.dayText)
        }
        return willRemind
    }

    private func isTrialEligible(_ product: ProStoreProduct) -> Bool {
        product.trialPeriod != nil && (trialEligibilityByProductID[product.id] ?? false)
    }

    @MainActor
    private func refreshTrialEligibility() async {
        trialEligibilityByProductID = await ProPurchaseManager.shared.trialEligibility(for: products)
    }

    private func trialPeriod(of product: ProStoreProduct?) -> PaywallTrialPeriod? {
        product.flatMap { isTrialEligible($0) ? $0.trialPeriod : nil }
    }

    @MainActor
    private func restore() async {
        isPurchasing = true
        do {
            let hasProAccess = try await ProPurchaseManager.shared.restorePurchases()
            guard hasProAccess else {
                throw ProPurchaseError.noPurchasesToRestore
            }

            showOwnedPage(offersICloud: false)
        } catch {
            purchaseError = error
            showError = true
        }
        isPurchasing = false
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

#Preview {
    PaywallView()
}
