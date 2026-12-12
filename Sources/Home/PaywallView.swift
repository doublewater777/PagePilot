//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SafariServices
import SwiftUI

enum PaywallContext {
    case general
    case iPadWatchRelay
    case cloudSync
    case bookLimit
    case notesLimit
    case readingStats
    case postReadingOffer
}

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hasAppeared = false
    @State private var glowBreathing = false
    @State private var shimmerPhase: CGFloat = -1.2

    @State private var isPurchasing = false
    @State private var purchaseError: Error?
    @State private var showError = false
    @State private var showSuccess = false
    @State private var showICloudSyncHandoff = false
    @State private var didCompletePurchase = false
    @State private var remindBeforeTrialEnds = true
    @State private var products: [ProStoreProduct] = ProPurchaseManager.shared.products
    @State private var selectedProductID: String = ""
    @State private var isLoadingProducts = false
    @State private var productsLoadFailed = false
    @State private var trialEligibilityByProductID: [String: Bool] = [:]
    @State private var safariURL: IdentifiableURL?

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

    private var canStartFreeTrial: Bool {
        guard let selectedProduct else { return false }
        return isTrialEligible(selectedProduct)
    }

    private var selectedTrialPeriod: PaywallTrialPeriod? {
        guard let selectedProduct, isTrialEligible(selectedProduct) else { return nil }
        return trialPeriod(for: selectedProduct)
    }

    private var purchaseDisclosureText: String? {
        guard let selectedProduct else { return nil }
        return PaywallSubscriptionCopy.purchaseDisclosure(
            kind: selectedProduct.planKind,
            displayPrice: selectedProduct.displayPrice,
            isTrialEligible: isTrialEligible(selectedProduct),
            trialPeriod: trialPeriod(for: selectedProduct),
            billingPeriod: billingPeriod(for: selectedProduct)
        )
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isPad: Bool {
        horizontalSizeClass == .regular
    }

    private var heroContent: (icon: String, title: String, subtitle: String) {
        switch context {
        case .general:
            return (
                "crown.fill",
                CloudSyncL10n.text("pro_paywall_title"),
                CloudSyncL10n.text("pro_paywall_subtitle")
            )
        case .iPadWatchRelay:
            return (
                "ipad.and.iphone",
                NSLocalizedString("paywall_ipad_watch_title", comment: ""),
                NSLocalizedString("paywall_ipad_watch_subtitle", comment: "")
            )
        case .cloudSync:
            return (
                "icloud.fill",
                NSLocalizedString("paywall_cloud_sync_title", comment: ""),
                NSLocalizedString("paywall_cloud_sync_subtitle", comment: "")
            )
        case .bookLimit:
            return (
                "books.vertical.fill",
                NSLocalizedString("paywall_book_limit_title", comment: ""),
                String(
                    format: NSLocalizedString("paywall_book_limit_subtitle", comment: ""),
                    ProPurchaseManager.freeBookLimit
                )
            )
        case .notesLimit:
            return (
                "highlighter",
                NSLocalizedString("paywall_notes_limit_title", comment: ""),
                String(
                    format: NSLocalizedString("paywall_notes_limit_subtitle", comment: ""),
                    ProPurchaseManager.freeHighlightLimit
                )
            )
        case .readingStats:
            return (
                "chart.bar.xaxis",
                NSLocalizedString("paywall_stats_title", comment: ""),
                NSLocalizedString("paywall_stats_subtitle", comment: "")
            )
        case .postReadingOffer:
            let anchor = PostReadingTrialOfferPolicy.valueAnchor(
                isWatchActivated: OnboardingProgressStore().load(platform: .iPhone).isWatchSetupComplete,
                remoteTurnsUsed: RemoteControlTrialQuota.usedTurns()
            )
            return (
                "sparkles",
                NSLocalizedString("paywall_post_reading_title", comment: ""),
                NSLocalizedString(anchor.subtitleKey, comment: "")
            )
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    // Reserve space so close control doesn't cover the crown/title.
                    Color.clear.frame(height: 24)

                    hero
                        .opacity(hasAppeared || reduceMotion ? 1 : 0)
                        .offset(y: hasAppeared || reduceMotion ? 0 : 12)
                        .animation(.spring(response: 0.48, dampingFraction: 0.86), value: hasAppeared)

                    if context == .postReadingOffer, selectedTrialPeriod != nil {
                        postReadingValueRecapStrip
                            .opacity(hasAppeared || reduceMotion ? 1 : 0)
                            .offset(y: hasAppeared || reduceMotion ? 0 : 12)
                            .animation(.spring(response: 0.48, dampingFraction: 0.86).delay(0.04), value: hasAppeared)
                    }

                    if let selectedProduct, let period = selectedTrialPeriod {
                        trialTimelineCard(for: selectedProduct, trialPeriod: period)
                            .opacity(hasAppeared || reduceMotion ? 1 : 0)
                            .offset(y: hasAppeared || reduceMotion ? 0 : 14)
                            .animation(.spring(response: 0.50, dampingFraction: 0.86).delay(0.06), value: hasAppeared)
                    } else {
                        featureList
                            .opacity(hasAppeared || reduceMotion ? 1 : 0)
                            .offset(y: hasAppeared || reduceMotion ? 0 : 14)
                            .animation(.spring(response: 0.50, dampingFraction: 0.86).delay(0.06), value: hasAppeared)
                    }

                    optionList
                        .opacity(hasAppeared || reduceMotion ? 1 : 0)
                        .offset(y: hasAppeared || reduceMotion ? 0 : 16)
                        .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(0.11), value: hasAppeared)

                    purchasePanel
                        .opacity(hasAppeared || reduceMotion ? 1 : 0)
                        .offset(y: hasAppeared || reduceMotion ? 0 : 14)
                        .animation(.spring(response: 0.52, dampingFraction: 0.86).delay(0.16), value: hasAppeared)

                    linksView
                }
                .frame(maxWidth: isPad ? 520 : 440)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, isPad ? 28 : 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .scrollContentBackground(.hidden)

            SheetCloseButton(
                accessibilityLabel: NSLocalizedString("paywall_close", comment: ""),
                usesInlineOverlayStyle: true
            ) {
                dismiss()
            }
            .disabled(isPurchasing)
            .padding(.top, 14)
            .padding(.trailing, isPad ? 20 : 16)
        }
        .background(AppColors.background.ignoresSafeArea())
        .appSheetStyle(.content)
        .onAppear {
            Analytics.shared.log(.paywallViewed(source: analyticsSource))
            hasAppeared = true
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                    glowBreathing = true
                }
                withAnimation(.easeInOut(duration: 1.4).delay(0.9).repeatForever(autoreverses: false)) {
                    shimmerPhase = 1.6
                }
            }
            Task {
                await loadProductsIfNeeded()
            }
        }
        .onDisappear {
            if !didCompletePurchase {
                Analytics.shared.log(.paywallDismissed(
                    source: analyticsSource,
                    selectedProductID: selectedProductID,
                    offeringID: selectedProduct?.offeringIdentifier ?? ""
                ))
            }
        }
        .alert(NSLocalizedString("paywall_error_title", comment: ""), isPresented: $showError) {
            Button(NSLocalizedString("ok_button", comment: ""), role: .cancel) {}
        } message: {
            if let error = purchaseError as? ProPurchaseError {
                Text(error.localizedDescription)
            } else {
                Text(purchaseError?.localizedDescription ?? "")
            }
        }
        .overlay {
            if showSuccess {
                successOverlay
            }
        }
        .sheet(item: $safariURL) { identifiableURL in
            SafariView(url: identifiableURL.url)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        let heroTrialBadge: String? = {
            guard let selectedProduct else { return nil }
            return PaywallSubscriptionCopy.trialBadgeText(
                kind: selectedProduct.planKind,
                isTrialEligible: isTrialEligible(selectedProduct),
                trialPeriod: trialPeriod(for: selectedProduct)
            )
        }()

        return VStack(spacing: 8) {
            ZStack {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(red: 22 / 255, green: 36 / 255, blue: 76 / 255), Color(red: 18 / 255, green: 66 / 255, blue: 74 / 255)]
                        : [Color(red: 33 / 255, green: 68 / 255, blue: 148 / 255), Color(red: 28 / 255, green: 116 / 255, blue: 122 / 255)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [Color.white.opacity(glowBreathing ? 0.30 : 0.18), Color.clear],
                    center: .center,
                    startRadius: 8,
                    endRadius: glowBreathing ? 152 : 124
                )

                PilotOwlMascotView(
                    mood: .celebrating,
                    size: isPad ? 114 : 96,
                    animated: true,
                    showSoftGlow: true
                )
            }
            .frame(maxWidth: .infinity)
            .frame(height: isPad ? 136 : 114)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    Image(systemName: heroContent.icon)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.orange)
                    Text("PRO")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.18), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.3), lineWidth: 0.6))
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                if let heroTrialBadge {
                    HStack(spacing: 4) {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.yellow)
                        Text(heroTrialBadge)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.28), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.6))
                    .padding(10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.18), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 14, y: 6)
            .accessibilityHidden(true)

            Text(heroContent.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(AppColors.primaryText)
                .multilineTextAlignment(.center)

            Text(heroContent.subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(AppColors.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Post-Reading Free Trial Value Recap Strip

    private var postReadingValueRecapStrip: some View {
        HStack(spacing: 6) {
            postReadingChip(
                icon: "applewatch.and.arrow.forward",
                tint: AppColors.accentTeal,
                title: NSLocalizedString("paywall_post_reading_chip_remote", comment: "")
            )
            postReadingChip(
                icon: "books.vertical.fill",
                tint: AppColors.accentBlue,
                title: NSLocalizedString("paywall_feature_unlimited_title", comment: "")
            )
            postReadingChip(
                icon: "icloud.fill",
                tint: AppColors.accentBlue,
                title: CloudSyncL10n.text("cloud_sync_section")
            )
        }
    }

    private func postReadingChip(icon: String, tint: Color, title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(AppColors.cardBackground, in: Capsule())
        .overlay(
            Capsule()
                .stroke(tint.opacity(colorScheme == .dark ? 0.30 : 0.18), lineWidth: 0.75)
        )
    }

    // MARK: - Free Trial Timeline (Anti-Anxiety)

    private func trialTimelineCard(
        for product: ProStoreProduct,
        trialPeriod: PaywallTrialPeriod
    ) -> some View {
        let reminderDayTitle = PaywallSubscriptionCopy.timelineReminderDayTitle(trialPeriod: trialPeriod)
        let endDayTitle = PaywallSubscriptionCopy.timelineEndDayTitle(trialPeriod: trialPeriod)
        let reminderToggleText = PaywallSubscriptionCopy.timelineReminderToggleTitle(trialPeriod: trialPeriod)
        let endSubtitle = String(
            format: NSLocalizedString("paywall_timeline_end_subtitle_format", comment: ""),
            product.displayPrice
        )

        return VStack(alignment: .leading, spacing: 0) {
            timelineRow(
                icon: "lock.open.fill",
                iconColor: AppColors.accentTeal,
                title: NSLocalizedString("paywall_timeline_today_title", comment: ""),
                subtitle: NSLocalizedString("paywall_timeline_today_subtitle", comment: ""),
                showsLineBelow: true
            )

            HStack(alignment: .center, spacing: 10) {
                timelineRow(
                    icon: "bell.badge.fill",
                    iconColor: .orange,
                    title: reminderDayTitle,
                    subtitle: reminderToggleText,
                    showsLineBelow: true
                )

                Toggle("", isOn: $remindBeforeTrialEnds)
                    .labelsHidden()
                    .tint(AppColors.accentTeal)
                    .accessibilityLabel(Text(reminderToggleText))
            }

            timelineRow(
                icon: "star.fill",
                iconColor: AppColors.accentBlue,
                title: endDayTitle,
                subtitle: endSubtitle,
                showsLineBelow: false
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
    }

    private func timelineRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        showsLineBelow: Bool
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(iconColor, in: Circle())

                if showsLineBelow {
                    Rectangle()
                        .fill(iconColor.opacity(0.28))
                        .frame(width: 2, height: 18)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)

                Text(subtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, showsLineBelow ? 8 : 0)

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var featureList: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 0) {
                switch context {
                case .cloudSync:
                    miniFeature(
                        icon: "books.vertical.fill",
                        iconColor: AppColors.accentTeal,
                        title: CloudSyncL10n.text("cloud_sync_feature_books_title"),
                        subtitle: CloudSyncL10n.text("cloud_sync_feature_books_subtitle")
                    )
                    miniFeature(
                        icon: "book.pages.fill",
                        iconColor: AppColors.accentBlue,
                        title: CloudSyncL10n.text("cloud_sync_feature_progress_title"),
                        subtitle: CloudSyncL10n.text("cloud_sync_feature_progress_subtitle")
                    )
                    miniFeature(
                        icon: "highlighter",
                        iconColor: .orange,
                        title: CloudSyncL10n.text("cloud_sync_feature_annotations_title"),
                        subtitle: CloudSyncL10n.text("cloud_sync_feature_annotations_subtitle")
                    )
                    miniFeature(
                        icon: "lock.shield.fill",
                        iconColor: .green,
                        title: CloudSyncL10n.text("cloud_sync_feature_private_title"),
                        subtitle: CloudSyncL10n.text("cloud_sync_feature_private_subtitle")
                    )

                case .general, .iPadWatchRelay, .bookLimit, .notesLimit, .readingStats, .postReadingOffer:
                    miniFeature(
                        icon: "books.vertical.fill",
                        iconColor: AppColors.accentTeal,
                        title: NSLocalizedString("paywall_feature_unlimited_title", comment: ""),
                        subtitle: NSLocalizedString("paywall_feature_unlimited_subtitle", comment: "")
                    )
                    miniFeature(
                        icon: "icloud.fill",
                        iconColor: AppColors.accentBlue,
                        title: CloudSyncL10n.text("cloud_sync_section"),
                        subtitle: CloudSyncL10n.text("cloud_sync_paywall_feature_subtitle")
                    )
                    miniFeature(
                        icon: "applewatch.watchface",
                        iconColor: .purple,
                        title: NSLocalizedString("paywall_feature_watch_title", comment: ""),
                        subtitle: NSLocalizedString("paywall_feature_watch_subtitle", comment: "")
                    )
                    miniFeature(
                        icon: "chart.bar.xaxis",
                        iconColor: AppColors.accentBlue,
                        title: NSLocalizedString("paywall_feature_stats_title", comment: ""),
                        subtitle: NSLocalizedString("paywall_feature_stats_subtitle", comment: "")
                    )
                }
            }

            Divider()
        }
        .padding(.top, 2)
    }

    // MARK: - Option Cards List

    private var optionList: some View {
        VStack(spacing: 8) {
            if productsLoadFailed {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32))
                        .foregroundColor(.orange)
                    Text(NSLocalizedString("paywall_load_failed_title", comment: ""))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(AppColors.primaryText)
                    Text(NSLocalizedString("paywall_load_failed_message", comment: ""))
                        .font(.system(size: 13))
                        .foregroundColor(AppColors.secondaryText)
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await loadProductsIfNeeded() }
                    } label: {
                        Text(NSLocalizedString("paywall_retry_button", comment: ""))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(AppColors.accentBlue)
                            .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(.vertical, 20)
            } else if isLoadingProducts || products.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                    Text(NSLocalizedString("paywall_loading_price", comment: ""))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(AppColors.secondaryText)
                }
                .padding(.vertical, 20)
            } else {
                // Lead with the annual plan carrying the free trial and best value,
                // resolving by planKind so RevenueCat A/B offerings with custom tier IDs work seamlessly.
                let ordered = products.sorted { a, b in
                    a.planKind.displayOrder < b.planKind.displayOrder
                }
                ForEach(ordered, id: \.id) { product in
                    optionCard(for: product)
                }
            }
        }
    }

    @ViewBuilder
    private func optionCard(for product: ProStoreProduct) -> some View {
        let isSelected = selectedProductID == product.id
        let planKind = product.planKind
        let isMonthly = planKind == .monthly
        let isYearly = planKind == .yearly

        let titleKey: String = {
            if isMonthly { return "paywall_option_monthly" }
            if isYearly { return "paywall_option_yearly" }
            return "paywall_option_lifetime"
        }()

        let fallbackSubtext: String = {
            if isMonthly {
                return NSLocalizedString("paywall_price_monthly_sub", comment: "")
            } else if isYearly {
                return yearlyPriceSubtext(for: product)
            } else {
                return NSLocalizedString("paywall_price_lifetime_sub", comment: "")
            }
        }()
        let priceSubtext = PaywallSubscriptionCopy.planSubtitle(
            kind: planKind,
            displayPrice: product.displayPrice,
            isTrialEligible: isTrialEligible(product),
            trialPeriod: trialPeriod(for: product),
            billingPeriod: billingPeriod(for: product),
            fallback: fallbackSubtext
        )

        let trialBadge = PaywallSubscriptionCopy.trialBadgeText(
            kind: planKind,
            isTrialEligible: isTrialEligible(product),
            trialPeriod: trialPeriod(for: product)
        )

        let badgeText: String? = {
            if let trialBadge {
                return trialBadge
            }
            if isYearly {
                return NSLocalizedString("paywall_recommended_badge", comment: "")
            }
            return nil
        }()

        Button(action: {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                selectedProductID = product.id
            }
        }) {
            HStack(spacing: 12) {
                // Radio Selection indicator
                ZStack {
                    Circle()
                        .stroke(isSelected ? AppColors.accentBlue : Color.secondary.opacity(0.3), lineWidth: 2)
                        .frame(width: 20, height: 20)

                    if isSelected {
                        Circle()
                            .fill(AppColors.accentBlue)
                            .frame(width: 11, height: 11)
                            .transition(.scale.combined(with: .opacity))
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(NSLocalizedString(titleKey, comment: ""))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(AppColors.primaryText)
                            .lineLimit(1)

                        if let badgeText {
                            Text(badgeText)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(
                                    LinearGradient(
                                        colors: isYearly
                                            ? [AppColors.accentTeal, AppColors.accentBlue]
                                            : [AppColors.accentBlue, AppColors.accentTeal],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .cornerRadius(6)
                        }
                    }

                    Text(priceSubtext)
                        .font(.system(size: 11.5, weight: isYearly ? .semibold : .regular))
                        .foregroundColor(isYearly ? AppColors.accentTeal : AppColors.secondaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Text(displayPrice(for: product))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(AppColors.primaryText)
                    .monospacedDigit()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isYearly ? 12 : 10)
            .background(
                Group {
                    if isSelected {
                        LinearGradient(
                            colors: [AppColors.accentBlue.opacity(colorScheme == .dark ? 0.20 : 0.08), AppColors.accentTeal.opacity(colorScheme == .dark ? 0.10 : 0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
            )
            .background(.thinMaterial)
            .cornerRadius(14)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(
                        isSelected
                            ? LinearGradient(colors: [AppColors.accentBlue, AppColors.accentTeal], startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [Color.white.opacity(colorScheme == .dark ? 0.08 : 0.3), Color.white.opacity(0.0)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .shadow(
                color: Color.black.opacity(isSelected ? (colorScheme == .dark ? 0.12 : 0.03) : 0),
                radius: 8,
                x: 0,
                y: 4
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Purchase Panel

    private var buyButtonText: String {
        guard let selectedProduct else {
            return NSLocalizedString("paywall_buy_button_ineligible", comment: "")
        }
        return PaywallSubscriptionCopy.buyButtonText(
            kind: selectedProduct.planKind,
            isTrialEligible: isTrialEligible(selectedProduct),
            trialPeriod: trialPeriod(for: selectedProduct)
        )
    }

    private var purchasePanel: some View {
        VStack(spacing: 9) {
            Button(action: purchase) {
                HStack(spacing: 8) {
                    if isPurchasing {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    } else {
                        Text(buyButtonText)
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.2), value: buyButtonText)
                    }
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(
                    LinearGradient(
                        colors: [AppColors.accentBlue, AppColors.accentTeal],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay {
                    if !reduceMotion && !isPurchasing {
                        GeometryReader { geo in
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color.white.opacity(0.22),
                                    Color.clear,
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .frame(width: geo.size.width * 0.42)
                            .offset(x: shimmerPhase * geo.size.width)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(ScaleButtonStyle())
            .disabled(isPurchasing || selectedProductID.isEmpty)

            if canStartFreeTrial {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.accentTeal)
                    Text(NSLocalizedString("paywall_zero_due_today", comment: ""))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.accentTeal)
                }
            }

            if let purchaseDisclosureText {
                Text(purchaseDisclosureText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(AppColors.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(NSLocalizedString("paywall_restore_button", comment: "")) {
                Task { await restore() }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(AppColors.secondaryText)
            .disabled(isPurchasing)
        }
        .padding(.top, 2)
    }

    private var successOverlay: some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48))
                    .foregroundColor(.green)

                Text(NSLocalizedString("paywall_success_title", comment: ""))
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(AppColors.primaryText)

                if showICloudSyncHandoff {
                    Text(NSLocalizedString("paywall_success_icloud_prompt", comment: ""))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(AppColors.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        enableICloudSyncAndDismiss()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "icloud.fill")
                            Text(NSLocalizedString("paywall_success_enable_icloud", comment: ""))
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(AppColors.horizontalGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(ScaleButtonStyle())
                    .padding(.top, 4)

                    Button(NSLocalizedString("paywall_success_later", comment: "")) {
                        dismiss()
                    }
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(AppColors.secondaryText)
                }
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppColors.cardBackground)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 24, y: 10)
            .padding(.horizontal, 24)
        }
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
        }
    }

    @MainActor
    private func selectDefaultProduct() {
        guard !products.isEmpty else { return }
        if let yearly = products.first(where: { $0.planKind == .yearly }) {
            selectedProductID = yearly.id
        } else if let first = products.first {
            selectedProductID = first.id
        }
    }

    private func miniFeature(icon: String, iconColor: Color, title: String, subtitle: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(iconColor)
                .frame(width: 32, height: 32)
                .background(iconColor.opacity(colorScheme == .dark ? 0.20 : 0.11))
                .clipShape(Circle())

            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(AppColors.primaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

            Text(subtitle)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(AppColors.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 70, alignment: .top)
    }

    private var linksView: some View {
        HStack(spacing: 16) {
            Button {
                safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/terms.html")!)
            } label: {
                Text(NSLocalizedString("paywall_terms_of_use", comment: ""))
            }

            Text("•")
                .foregroundColor(AppColors.secondaryText)

            Button {
                safariURL = IdentifiableURL(url: URL(string: "https://pagepilot.doublewaterapps.com/privacy.html")!)
            } label: {
                Text(NSLocalizedString("paywall_privacy_policy", comment: ""))
            }
        }
        .font(.system(size: 12))
        .foregroundColor(AppColors.accentBlue)
        .padding(.top, 0)
    }

    private func displayPrice(for product: ProStoreProduct) -> String {
        product.displayPrice
    }

    private func localizedMonthlyPrice(for product: ProStoreProduct) -> String {
        if product.planKind == .yearly {
            let monthlyPrice = product.price / Decimal(12)
            return product.formattedPrice(monthlyPrice)
        } else {
            return product.displayPrice
        }
    }

    private func yearlyPriceSubtext(for yearlyProduct: ProStoreProduct) -> String {
        let formattedMonthly = localizedMonthlyPrice(for: yearlyProduct)
        guard
            let monthlyProduct = products.first(where: { $0.planKind == .monthly }),
            monthlyProduct.price > 0
        else {
            return String(format: NSLocalizedString("paywall_price_yearly_sub_no_savings", comment: ""), formattedMonthly)
        }

        let monthlyAnnualPrice = monthlyProduct.price * Decimal(12)
        guard monthlyAnnualPrice > yearlyProduct.price else {
            return String(format: NSLocalizedString("paywall_price_yearly_sub_no_savings", comment: ""), formattedMonthly)
        }

        let savingsRatio = (monthlyAnnualPrice - yearlyProduct.price) / monthlyAnnualPrice
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        formatter.minimumFractionDigits = 0
        let formattedSavings = formatter.string(from: NSDecimalNumber(decimal: savingsRatio)) ?? ""

        return String(format: NSLocalizedString("paywall_price_yearly_sub", comment: ""), formattedMonthly, formattedSavings)
    }

    private func purchase() {
        guard let selectedProduct = products.first(where: { $0.id == selectedProductID }) else { return }
        let isTrial = isTrialEligible(selectedProduct)
        let activeTrialPeriod = isTrial ? trialPeriod(for: selectedProduct) : nil
        let shouldRemind = isTrial && remindBeforeTrialEnds
        isPurchasing = true
        Task {
            do {
                try await ProPurchaseManager.shared.purchase(
                    selectedProduct,
                    source: analyticsSource,
                    isTrialEligible: isTrial
                )
                didCompletePurchase = true

                if isTrial {
                    var reminderScheduled = false
                    if shouldRemind, let activeTrialPeriod {
                        reminderScheduled = await ReadingReminderScheduler.shared.scheduleTrialEndingReminder(
                            trialPeriod: activeTrialPeriod
                        )
                    }
                    Analytics.shared.log(.trialActivated(
                        productID: selectedProduct.id,
                        source: analyticsSource,
                        reminderEnabled: reminderScheduled,
                        offeringID: selectedProduct.offeringIdentifier
                    ))
                }

                let needsICloudHandoff = !CloudSyncPreferences.isEnabled
                showICloudSyncHandoff = needsICloudHandoff
                withAnimation(.easeOut(duration: 0.3)) {
                    showSuccess = true
                }
                if !needsICloudHandoff {
                    try await Task.sleep(nanoseconds: 1_300_000_000)
                    dismiss()
                }
            } catch let error as ProPurchaseError where error == .userCancelled {
                // Cancellation has already been recorded by the purchase manager.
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

    private func isTrialEligible(_ product: ProStoreProduct) -> Bool {
        product.trialPeriod != nil && (trialEligibilityByProductID[product.id] ?? false)
    }

    @MainActor
    private func refreshTrialEligibility() async {
        trialEligibilityByProductID = await ProPurchaseManager.shared.trialEligibility(for: products)
    }

    private func trialPeriod(for product: ProStoreProduct) -> PaywallTrialPeriod? {
        product.trialPeriod
    }

    private func billingPeriod(for product: ProStoreProduct) -> PaywallBillingPeriod? {
        product.billingPeriod
    }

    @MainActor
    private func restore() async {
        isPurchasing = true
        do {
            let hasProAccess = try await ProPurchaseManager.shared.restorePurchases()
            guard hasProAccess else {
                throw ProPurchaseError.noPurchasesToRestore
            }

            didCompletePurchase = true
            showICloudSyncHandoff = false
            withAnimation(.easeOut(duration: 0.3)) {
                showSuccess = true
            }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            dismiss()
        } catch {
            purchaseError = error
            showError = true
            isPurchasing = false
        }
    }
}

#Preview {
    PaywallView()
}

struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
