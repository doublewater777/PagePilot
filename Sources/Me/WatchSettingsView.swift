//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - Watch Settings View (Modern Elevated Card Redesign)

struct WatchSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var doubleTapPageTurn: Bool
    @State private var selectedIPadName: String?
    @State private var selectedReaderIcon = "ipad.landscape"
    @State private var isTurningPage = false
    @State private var showPaywall = false
    @State private var paywallSource = "watch_settings_upgrade"
    @State private var showPhoneControl = false
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @ObservedObject private var watchService = WatchPageTurnService.shared

    init() {
        let settings = WatchPageTurnSettings()
        _doubleTapPageTurn = State(initialValue: settings.doubleTapPageTurn)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                deviceChainSection
                nearbyIPadControlCard
                doubleTapGestureCard
                WatchPageTurnRecentSection(
                    entries: watchService.activityLog.entries,
                    emptyText: "page_turn_recent_empty_phone",
                    onProRequested: {
                        paywallSource = "watch_recent_turns_pro_entry"
                        showPaywall = true
                    }
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(NSLocalizedString("watch_settings_title", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .fullScreenCover(isPresented: $showPhoneControl) {
            PhoneControlView(initialDestination: .nearbyDevice)
        }
        .onAppear {
            watchService.activate()
            let target = PagePilotNearbySelectionStore.selectedTarget()
            selectedIPadName = target?.name
            selectedReaderIcon = target?.systemImage ?? "ipad.landscape"
            WatchPageTurnService.shared.prepareIPadRelay()
        }
    }

    // MARK: - Card 1: 3-Device Visual Chain (Watch -> iPhone -> iPad / Mac)

    private var deviceChainSection: some View {
        let watchReady = watchService.watchAvailability == .ready

        return VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 0) {
                PageTurnChainNode(
                    systemImage: "applewatch",
                    pillText: watchChainDetail,
                    pillTint: watchReady ? AppColors.accentTeal : AppColors.secondaryText,
                    iconActive: watchReady
                )

                PageTurnChainConnector(isReady: watchReady)

                PageTurnChainNode(
                    systemImage: "iphone",
                    pillText: "page_turn_chain_this_device",
                    pillTint: AppColors.accentBlue,
                    iconActive: true
                )

                PageTurnChainConnector(isReady: iPadReady)

                PageTurnChainNode(
                    systemImage: selectedReaderIcon,
                    pillText: iPadPillText,
                    pillTint: iPadReady ? AppColors.accentTeal : AppColors.secondaryText,
                    iconActive: iPadReady
                )
            }
            .padding(.top, 4)

            if !watchReady {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: statusIcon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(statusTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(statusDetail)
                            .font(.system(size: 12))
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    AppColors.accentBlue.opacity(colorScheme == .dark ? 0.14 : 0.07),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
    }

    private var iPadReady: Bool {
        selectedIPadName != nil && watchService.isIPadLinkConnected
    }

    private var watchChainDetail: LocalizedStringKey {
        switch watchService.watchAvailability {
        case .unsupported, .unpaired:
            return "page_turn_chain_watch_unpaired"
        case .appNotInstalled:
            return "page_turn_chain_watch_not_installed"
        case .unreachable:
            return "page_turn_chain_watch_closed"
        case .ready:
            return "settings_watch_connected"
        }
    }

    private var iPadPillText: LocalizedStringKey {
        if let selectedIPadName {
            return LocalizedStringKey(selectedIPadName)
        }
        return "iPad / Mac"
    }

    // MARK: - Card 2: Nearby iPad / Mac Selection & Test Pad

    private var nearbyIPadControlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                NearbyIPadSelectionView()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "ipad.landscape")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .frame(width: 26, height: 26)
                    Text(LocalizedStringKey("nearby_ipad_choose"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Spacer(minLength: 8)
                    Text(selectedIPadName ?? NSLocalizedString("page_turn_chain_ipad_none", comment: ""))
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.tertiaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()
                .opacity(colorScheme == .dark ? 0.35 : 0.6)

            // Tactile Prev / Next test buttons
            HStack(spacing: 10) {
                pageTurnButton(.prev, title: "nearby_ipad_prev", systemImage: "chevron.left", isNext: false)
                pageTurnButton(.next, title: "nearby_ipad_next", systemImage: "chevron.right", isNext: true)
            }

            // Full-width soft blue CTA to open Phone Control Pad
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showPhoneControl = true
            } label: {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey("phone_control_open_remote"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                    if !RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: proPurchase.hasProAccess) {
                        Text("Pro")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AppColors.accentBlue, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .buttonStyle(PremiumButtonStyle())

            Text(LocalizedStringKey(proPurchase.hasProAccess ? "nearby_ipad_instructions_pro" : "nearby_ipad_instructions"))
                .font(.system(size: 12))
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
    }

    private func pageTurnButton(_ command: PageCommand, title: String, systemImage: String, isNext: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            isTurningPage = true
            watchService.turnSelectedIPadPage(command) { _ in
                isTurningPage = false
                if !RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: proPurchase.hasProAccess) {
                    showPaywall = true
                }
            }
        } label: {
            HStack(spacing: 6) {
                if !isNext {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Text(LocalizedStringKey(title))
                    .font(.system(size: 14, weight: .semibold))
                if isNext {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
            .foregroundStyle(AppColors.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.025),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), lineWidth: 0.85)
            )
        }
        .buttonStyle(PremiumButtonStyle())
        .disabled(isTurningPage)
    }

    // MARK: - Card 3: Double Tap Gesture Card

    private var doubleTapGestureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(NSLocalizedString("watch_double_tap_section", comment: ""))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)

            HStack(spacing: 12) {
                Image(systemName: "hand.point.up.braille")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppColors.accentTeal)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("watch_double_tap_toggle", comment: ""))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(NSLocalizedString("watch_double_tap_footer", comment: ""))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Toggle("", isOn: Binding(
                    get: { doubleTapPageTurn },
                    set: { newValue in
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        doubleTapPageTurn = newValue
                        var settings = WatchPageTurnSettings()
                        settings.doubleTapPageTurn = newValue
                        settings.syncToWatch()
                    }
                ))
                .labelsHidden()
                .tint(AppColors.accentTeal)
                .accessibilityLabel(NSLocalizedString("watch_double_tap_toggle", comment: ""))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
    }

    // MARK: - Watch Status Hint

    private var statusIcon: String {
        switch watchService.watchAvailability {
        case .unsupported, .unpaired:
            return "applewatch.slash"
        case .appNotInstalled:
            return "square.and.arrow.down"
        case .unreachable:
            return "applewatch"
        case .ready:
            return "checkmark.circle"
        }
    }

    private var statusTitle: LocalizedStringKey {
        switch watchService.watchAvailability {
        case .unsupported, .unpaired:
            return "onboarding_watch_unpaired_title"
        case .appNotInstalled:
            return "onboarding_watch_install_title"
        case .unreachable:
            return "onboarding_watch_open_title"
        case .ready:
            return "onboarding_watch_ready_title"
        }
    }

    private var statusDetail: LocalizedStringKey {
        switch watchService.watchAvailability {
        case .unsupported, .unpaired:
            return "onboarding_watch_unpaired_detail"
        case .appNotInstalled:
            return "onboarding_watch_install_detail"
        case .unreachable:
            return "onboarding_watch_open_detail"
        case .ready:
            return "onboarding_watch_ready_detail"
        }
    }
}

// MARK: - Device Chain Parts

private struct PageTurnChainNode: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String
    let pillText: LocalizedStringKey
    let pillTint: Color
    let iconActive: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(
                    iconActive
                        ? (colorScheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.18, green: 0.21, blue: 0.26))
                        : Color.secondary.opacity(0.55)
                )
                .frame(height: 38)

            Text(pillText)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(pillTint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    pillTint.opacity(colorScheme == .dark ? 0.20 : 0.12),
                    in: Capsule()
                )
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct PageTurnChainConnector: View {
    let isReady: Bool

    var body: some View {
        let color = isReady ? AppColors.accentTeal : Color.secondary.opacity(0.32)
        HStack(spacing: 3.5) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(color.opacity(0.65)).frame(width: 3, height: 3)
            }
            Image(systemName: "play.fill")
                .font(.system(size: 7.5))
                .foregroundStyle(color)
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(color.opacity(0.65)).frame(width: 3, height: 3)
            }
        }
        .padding(.top, 15)
        .accessibilityHidden(true)
    }
}

// MARK: - Recent Turns Card (Shared by iPhone & iPad)

/// Live card of the latest page turns. The newest row flashes softly when it arrives.
struct WatchPageTurnRecentSection: View {
    @Environment(\.colorScheme) private var colorScheme
    let entries: [WatchPageTurnActivity]
    let emptyText: LocalizedStringKey
    var onProRequested: (() -> Void)? = nil
    @State private var highlightedID: UUID?
    @State private var relativeClock = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LocalizedStringKey("page_turn_recent_header"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)

            if entries.isEmpty {
                Text(emptyText)
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry, now: relativeClock)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                            .background(
                                highlightedID == entry.id
                                    ? AppColors.accentTeal.opacity(0.14)
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        if index < entries.count - 1 {
                            Divider()
                                .opacity(colorScheme == .dark ? 0.35 : 0.6)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { date in
            relativeClock = date
        }
        .onChange(of: entries.first?.id) { _, newID in
            relativeClock = Date()
            guard let newID else { return }
            withAnimation(.easeOut(duration: 0.15)) { highlightedID = newID }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard highlightedID == newID else { return }
                withAnimation(.easeOut(duration: 0.6)) { highlightedID = nil }
            }
        }
    }

    private func row(_ entry: WatchPageTurnActivity, now: Date) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: entry.direction == .next ? "chevron.right.circle.fill" : "chevron.left.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(entry.isSuccess ? AppColors.accentTeal : Color.orange)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(entry.direction == .next ? "nearby_ipad_next" : "nearby_ipad_prev"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                Text(LocalizedStringKey(entry.source == .watch ? "page_turn_route_from_watch" : "page_turn_route_from_iphone"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppColors.secondaryText)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(entry.results, id: \.destination) { result in
                    resultText(result)
                }
                Text(Self.relativeTime(entry.date, now: now))
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "iPhone 未打开书" / "iPad 已翻页"; on the iPad itself just the outcome.
    private func resultText(_ result: WatchPageTurnActivity.DeviceResult) -> some View {
        let isProReq = result.outcome == .proRequired
        let outcome = Text(LocalizedStringKey(Self.outcomeKey(result.outcome)))
            .foregroundColor(result.outcome == .turned ? .primary : (isProReq ? AppColors.accentTeal : .orange))
            .underline(isProReq, color: AppColors.accentTeal)
        let line: Text
        switch result.destination {
        case .iPhone: line = Text("iPhone ").foregroundColor(.secondary) + outcome
        case .iPad: line = Text((PagePilotNearbySelectionStore.selectedTarget()?.name ?? "iPad / Mac") + " ").foregroundColor(.secondary) + outcome
        case .thisDevice: line = outcome
        }
        return Group {
            if isProReq, let onProRequested {
                Button(action: onProRequested) {
                    HStack(spacing: 3) {
                        line.font(.subheadline)
                        Image(systemName: "crown.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.yellow)
                    }
                }
                .buttonStyle(.plain)
            } else {
                line.font(.subheadline)
            }
        }
    }

    static func outcomeKey(_ outcome: WatchPageTurnOutcome) -> String {
        switch outcome {
        case .turned: return "page_turn_outcome_turned"
        case .notTurned: return "page_turn_outcome_not_turned"
        case .readerNotReady: return "page_turn_outcome_reader_not_ready"
        case .iPadNotFound: return "page_turn_outcome_ipad_not_found"
        case .unreachable: return "page_turn_outcome_unreachable"
        case .proRequired: return "page_turn_outcome_pro_required"
        }
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return formatter
    }()

    private static func relativeTime(_ date: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 10 {
            return NSLocalizedString("page_turn_just_now", comment: "")
        }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }
}

struct NearbyIPadSelectionView: View {
    let platformFilter: PagePilotNearbyPlatform?

    init(platformFilter: PagePilotNearbyPlatform? = nil) {
        self.platformFilter = platformFilter
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @State private var targets: [PagePilotNearbyTarget] = []
    @State private var isScanning = false
    @State private var connectingIdentifier: String?
    @State private var errorKey: String?
    @State private var selectedIdentifier = PagePilotNearbySelectionStore.selectedTarget()?.id

    private var filteredTargets: [PagePilotNearbyTarget] {
        targets.filter { $0.matches(platformFilter) }
    }

    private var navigationTitleKey: String {
        switch platformFilter {
        case .iPad: return "nearby_choose_ipad_title"
        case .mac: return "nearby_choose_mac_title"
        case nil: return "nearby_ipad_choose"
        }
    }

    private var emptyMessageKey: String {
        switch platformFilter {
        case .iPad: return "nearby_ipad_empty_ipad"
        case .mac: return "nearby_ipad_empty_mac"
        case nil: return "nearby_ipad_empty"
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(filteredTargets) { target in
                    Button {
                        connect(target)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: target.systemImage)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(AppColors.accentBlue)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(target.name)
                                    .foregroundStyle(AppColors.primaryText)
                                if !target.bookTitle.isEmpty {
                                    Text(target.bookTitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if connectingIdentifier == target.id {
                                ProgressView()
                            } else if selectedIdentifier == target.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(AppColors.accentTeal)
                            }
                        }
                    }
                    .disabled(connectingIdentifier != nil || isScanning)
                }
                if isScanning {
                    HStack {
                        ProgressView()
                        Text(LocalizedStringKey("nearby_ipad_searching"))
                    }
                } else if filteredTargets.isEmpty, errorKey == nil {
                    Text(LocalizedStringKey(emptyMessageKey))
                        .foregroundStyle(.secondary)
                }
                if let errorKey {
                    Text(LocalizedStringKey(errorKey))
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(LocalizedStringKey(proPurchase.hasProAccess ? "nearby_ipad_instructions_pro" : "nearby_ipad_instructions"))
            }
            Section {
                Button(LocalizedStringKey("nearby_ipad_refresh"), action: scan)
                    .disabled(isScanning || connectingIdentifier != nil)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(LocalizedStringKey(navigationTitleKey))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: scan)
        .onDisappear { PagePilotPeerClient.shared.cancelDiscovery() }
    }

    private func scan() {
        isScanning = true
        targets = []
        errorKey = nil
        PagePilotPeerClient.shared.discoverTargets { result in
            isScanning = false
            switch result {
            case .success(let discovered):
                targets = discovered
            case .failure:
                errorKey = "nearby_ipad_search_failed"
            }
        }
    }

    private func connect(_ target: PagePilotNearbyTarget) {
        connectingIdentifier = target.id
        errorKey = nil
        WatchPageTurnService.shared.connectNearbyIPad(target) { connected in
            connectingIdentifier = nil
            if connected {
                selectedIdentifier = target.id
                dismiss()
            } else {
                errorKey = "nearby_ipad_connect_failed"
            }
        }
    }
}

#Preview {
    NavigationStack {
        WatchSettingsView()
    }
}
