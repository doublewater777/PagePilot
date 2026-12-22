//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - Watch Settings View

struct WatchSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var doubleTapPageTurn: Bool
    @State private var showPaywall = false
    @ObservedObject private var watchService = WatchPageTurnService.shared

    init() {
        _doubleTapPageTurn = State(initialValue: WatchPageTurnSettings().doubleTapPageTurn)
    }

    var body: some View {
        MeCardScrollPage(titleKey: "watch_settings_title") {
            deviceChainSection
            RemoteControlStyleCard(analyticsSource: "watch_settings")
            doubleTapGestureCard
            stayAwakeTipCard
            WatchPageTurnRecentSection(
                entries: watchService.activityLog.entries,
                emptyText: "page_turn_recent_empty_phone",
                onProRequested: { showPaywall = true }
            )
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "watch_recent_turns_pro_entry")
        }
        .onAppear { watchService.activate() }
    }

    // MARK: - Watch Connection

    private var deviceChainSection: some View {
        let watchReady = watchService.watchAvailability == .ready
        let info = availabilityInfo
        return VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 0) {
                PageTurnChainNode(
                    systemImage: "applewatch",
                    pillText: info.chain,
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
                if watchService.isIPadLinkConnected, let reader = PagePilotNearbySelectionStore.selectedTarget() {
                    PageTurnChainConnector(isReady: true)
                    PageTurnChainNode(
                        systemImage: reader.systemImage,
                        pillText: LocalizedStringKey(reader.name),
                        pillTint: AppColors.accentTeal,
                        iconActive: true
                    )
                }
            }
            .padding(.top, 4)

            if !watchReady {
                HStack(alignment: .top, spacing: 10) {
                    Group {
                        if watchService.watchAvailability == .checking { ProgressView() }
                        else { Image(systemName: info.icon) }
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                        if watchService.watchAvailability != .checking {
                            Text(info.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(AppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            if watchService.watchAvailability != .unsupported {
                                Button { watchService.refreshWatchConnection() } label: {
                                    Label("onboarding_watch_retry_connection", systemImage: "arrow.clockwise")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(AppColors.accentBlue)
                                .accessibilityIdentifier("watch.retryConnection")
                            }
                        }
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
        .meElevatedCard(cornerRadius: 22, alignment: .center, padding: EdgeInsets(top: 18, leading: 16, bottom: 18, trailing: 16))
    }

    private var availabilityInfo: (
        chain: LocalizedStringKey, icon: String, title: LocalizedStringKey, detail: LocalizedStringKey
    ) {
        switch watchService.watchAvailability {
        case .checking:
            return ("watch_checking_badge", "applewatch", "watch_checking_connection", "watch_connection_failed_detail")
        case .connectionFailed:
            return ("watch_status_disconnected", "applewatch", "watch_connection_failed_title", "watch_connection_failed_detail")
        case .unsupported, .unpaired:
            return ("page_turn_chain_watch_unpaired", "applewatch.slash", "onboarding_watch_unpaired_title", "onboarding_watch_unpaired_detail")
        case .appNotInstalled:
            return ("page_turn_chain_watch_not_installed", "square.and.arrow.down", "onboarding_watch_install_title", "onboarding_watch_install_detail")
        case .unreachable:
            return ("page_turn_chain_watch_closed", "applewatch", "onboarding_watch_open_title", "onboarding_watch_open_detail")
        case .ready:
            return ("settings_watch_connected", "checkmark.circle", "onboarding_watch_ready_title", "onboarding_watch_ready_detail")
        }
    }

    // MARK: - Double Tap Gesture

    private var doubleTapGestureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeSectionCaption(text: meL10n("watch_double_tap_section"), fontSize: 12.5, horizontalPadding: 0)
            HStack(spacing: 12) {
                Image(systemName: "hand.point.up.braille")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppColors.accentTeal)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meL10n("watch_double_tap_toggle")).font(.system(size: 15, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n("watch_double_tap_footer"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: Binding(get: { doubleTapPageTurn }, set: { newValue in
                    meImpact()
                    doubleTapPageTurn = newValue
                    var settings = WatchPageTurnSettings()
                    settings.doubleTapPageTurn = newValue
                    settings.syncToWatch()
                }))
                .labelsHidden()
                .tint(AppColors.actionFill)
                .accessibilityLabel(meL10n("watch_double_tap_toggle"))
            }
        }
        .meElevatedCard()
    }

    // MARK: - Native watchOS Stay-Awake Tip (100% HIG-Compliant)

    private var stayAwakeTipCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock.badge.checkmark")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AppColors.accentBlue)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(meL10n("watch_stay_awake_tip_title"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                Text(meL10n("watch_stay_awake_tip_detail"))
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .meElevatedCard()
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
                .foregroundStyle(iconActive
                    ? (colorScheme == .dark ? Color.white.opacity(0.92) : Color(red: 0.18, green: 0.21, blue: 0.26))
                    : Color.secondary.opacity(0.55))
                .frame(height: 38)
            Text(pillText)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(pillTint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(pillTint.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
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
            dots(color)
            Image(systemName: "play.fill").font(.system(size: 7.5)).foregroundStyle(color)
            dots(color)
        }
        .padding(.top, 15)
        .accessibilityHidden(true)
    }

    private func dots(_ color: Color) -> some View {
        ForEach(0..<3, id: \.self) { _ in Circle().fill(color.opacity(0.65)).frame(width: 3, height: 3) }
    }
}

// MARK: - Recent Turns Card (Shared by iPhone & iPad)

struct WatchPageTurnRecentSection: View {
    @Environment(\.colorScheme) private var colorScheme
    let entries: [WatchPageTurnActivity]
    let emptyText: LocalizedStringKey
    var onProRequested: (() -> Void)? = nil
    @State private var highlightedID: UUID?
    @State private var relativeClock = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeSectionCaption(text: meL10n("page_turn_recent_header"), fontSize: 12.5, horizontalPadding: 0)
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
                                highlightedID == entry.id ? AppColors.accentTeal.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        if index < entries.count - 1 {
                            Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)
                        }
                    }
                }
            }
        }
        .meElevatedCard()
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { relativeClock = $0 }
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
                ForEach(entry.results, id: \.destination) { resultText($0) }
                Text(Self.relativeTime(entry.date, now: now))
                    .font(.system(size: 12))
                    .foregroundStyle(AppColors.secondaryText)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func resultText(_ result: WatchPageTurnActivity.DeviceResult) -> some View {
        let isProReq = result.outcome == .proRequired
        let outcome = Text(LocalizedStringKey(Self.outcomeKey(result.outcome)))
            .foregroundColor(result.outcome == .turned ? .primary : (isProReq ? AppColors.accentTeal : .orange))
            .underline(isProReq, color: AppColors.accentTeal)
        let prefix: String? = switch result.destination {
        case .iPhone: "iPhone "
        case .iPad: (PagePilotNearbySelectionStore.selectedTarget()?.name ?? "iPad / Mac") + " "
        case .thisDevice: nil
        }
        let line = prefix.map { Text($0).foregroundColor(.secondary) + outcome } ?? outcome
        return Group {
            if isProReq, let onProRequested {
                Button(action: onProRequested) {
                    HStack(spacing: 3) {
                        line.font(.subheadline)
                        Image(systemName: "crown.fill").font(.system(size: 10)).foregroundColor(.yellow)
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

    private static func relativeTime(_ date: Date, now: Date) -> String {
        if max(0, now.timeIntervalSince(date)) < 10 { return meL10n("page_turn_just_now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = AppAppearancePreferences.locale
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// The iPads around. One tap connects one, and from then on the watch and the iPhone turn its pages.
struct NearbyIPadList: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @ObservedObject private var watchService = WatchPageTurnService.shared
    let layout: PaintedLayout
    let onConnected: () -> Void
    @State private var targets: [PagePilotNearbyTarget] = []
    @State private var searches = 0
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var isBlocked = false
    @State private var connectingID: String?
    @State private var couldNotConnect = false
    @State private var showPaywall = false
    @State private var rememberedTarget = PagePilotNearbySelectionStore.selectedTarget()

    private var title: String {
        !targets.isEmpty ? "remote_found_title" : (hasSearched ? "remote_none_title" : "remote_find_title")
    }

    private var line: String {
        !targets.isEmpty ? (couldNotConnect ? "nearby_ipad_connect_failed" : "remote_found_line")
            : (isBlocked ? "nearby_ipad_search_failed" : "remote_find_line")
    }

    var body: some View {
        RemoteNotice {
            PaintedWords(title: meL10n(title), layout: layout) { PaintedText(line, font: layout.textFont) }
            if targets.isEmpty {
                Group {
                    if isBlocked {
                        Button(meL10n("settings_reminder_open_settings")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .buttonStyle(PaintedButtonStyle())
                    } else {
                        ProgressView().controlSize(.large)
                    }
                }
                .frame(minHeight: 56)
                .padding(.top, 26)
            } else {
                list.padding(.top, 20)
                Button(meL10n("nearby_ipad_refresh")) { searches += 1 }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(minHeight: 48)
                    .disabled(isSearching || connectingID != nil)
            }
            if let rememberedTarget {
                Button {
                    meImpact()
                    watchService.forgetSelectedNearbyIPad()
                    self.rememberedTarget = nil
                } label: {
                    Text(meL10n("remote_forget_device_format", rememberedTarget.name))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppColors.secondaryText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            ProNote(key: "phone_control_pro_banner") { showPaywall = true }
        }
        .task(id: searches) { await search() }
        .onDisappear {
            connectingID = nil
            PagePilotPeerClient.shared.cancelDiscovery()
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "nearby_ipad_pro_note")
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(targets) { target in
                let linked = isConnected(target)
                if target != targets.first { Divider().padding(.leading, 56) }
                TurnRow(
                    icon: target.systemImage,
                    title: target.name,
                    detail: target.bookTitle.isEmpty ? meL10n("remote_no_book") : meL10n("remote_reading_format", target.bookTitle),
                    label: linked ? "settings_watch_connected" : "turn_connect_button",
                    isBusy: connectingID == target.id
                ) {
                    if linked { onConnected() } else { connect(target) }
                }
                .disabled(connectingID != nil)
            }
        }
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
        .padding(1)
    }

    private func search() async {
        isSearching = true
        defer { isSearching = false }
        repeat {
            let result = await withCheckedContinuation { continuation in
                PagePilotPeerClient.shared.discoverTargets(onUpdate: { found in
                    if connectingID == nil, !found.isEmpty { targets = found }
                }) { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            hasSearched = true
            switch result {
            case .success(let found):
                isBlocked = false
                if connectingID == nil { targets = found }
            case .failure:
                isBlocked = true
                try? await Task.sleep(for: .seconds(1))
            }
        } while targets.isEmpty && !Task.isCancelled
    }

    private func isConnected(_ target: PagePilotNearbyTarget) -> Bool {
        watchService.isIPadLinkConnected && PagePilotNearbySelectionStore.selectedTarget()?.id == target.id
    }

    private func connect(_ target: PagePilotNearbyTarget) {
        connectingID = target.id
        couldNotConnect = false
        watchService.connectNearbyIPad(target) { connected in
            guard connectingID == target.id else { return }
            connectingID = nil
            if connected {
                rememberedTarget = target
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onConnected()
            } else {
                couldNotConnect = true
                searches += 1
            }
        }
    }
}

struct NearbyIPadSelectionView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RemoteSheet { layout in NearbyIPadList(layout: layout) { dismiss() } }
            .environment(\.locale, AppAppearancePreferences.locale)
    }
}
