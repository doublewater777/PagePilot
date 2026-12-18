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
    @State private var showPaywall = false
    @ObservedObject private var watchService = WatchPageTurnService.shared

    init() {
        let settings = WatchPageTurnSettings()
        _doubleTapPageTurn = State(initialValue: settings.doubleTapPageTurn)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                deviceChainSection
                doubleTapGestureCard
                WatchPageTurnRecentSection(
                    entries: watchService.activityLog.entries,
                    emptyText: "page_turn_recent_empty_phone",
                    onProRequested: { showPaywall = true }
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
        .environment(\.locale, AppAppearancePreferences.locale)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "watch_recent_turns_pro_entry")
        }
        .onAppear { watchService.activate() }
    }

    // MARK: - Watch connection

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
                        if watchService.watchAvailability == .checking {
                            ProgressView()
                        } else {
                            Image(systemName: statusIcon)
                        }
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(statusTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                        if watchService.watchAvailability != .checking {
                            Text(statusDetail)
                                .font(.system(size: 12))
                                .foregroundStyle(AppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            if watchService.watchAvailability != .unsupported {
                                Button {
                                    watchService.refreshWatchConnection()
                                } label: {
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

    private var watchChainDetail: LocalizedStringKey {
        switch watchService.watchAvailability {
        case .checking:
            return "watch_checking_badge"
        case .connectionFailed:
            return "watch_status_disconnected"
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

    // MARK: - Double Tap Gesture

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
                .tint(AppColors.actionFill)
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
        case .checking, .connectionFailed, .unreachable:
            return "applewatch"
        case .ready:
            return "checkmark.circle"
        }
    }

    private var statusTitle: LocalizedStringKey {
        switch watchService.watchAvailability {
        case .checking:
            return "watch_checking_connection"
        case .connectionFailed:
            return "watch_connection_failed_title"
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
        case .checking, .connectionFailed:
            return "watch_connection_failed_detail"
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

    private static func relativeTime(_ date: Date, now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 10 {
            return NSLocalizedString("page_turn_just_now", comment: "")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = AppAppearancePreferences.locale
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// The iPads around. One tap connects one, and from then on the watch and the iPhone turn its pages.
/// The remote starts with this list, and the page turn tab shows it in a sheet.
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

    private var title: String {
        if !targets.isEmpty { return "remote_found_title" }
        return hasSearched ? "remote_none_title" : "remote_find_title"
    }

    private var line: String {
        if !targets.isEmpty { return couldNotConnect ? "nearby_ipad_connect_failed" : "remote_found_line" }
        return isBlocked ? "nearby_ipad_search_failed" : "remote_find_line"
    }

    var body: some View {
        RemoteNotice {
            PaintedWords(title: NSLocalizedString(title, comment: ""), layout: layout) {
                PaintedText(line, font: layout.textFont)
            }
                if targets.isEmpty {
                Group {
                    if isBlocked {
                        Button(NSLocalizedString("settings_reminder_open_settings", comment: "")) {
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
                Button(NSLocalizedString("nearby_ipad_refresh", comment: "")) { searches += 1 }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(minHeight: 48)
                    .disabled(isSearching || connectingID != nil)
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
                let isConnected = isConnected(target)
                if target != targets.first { Divider().padding(.leading, 56) }
                TurnRow(icon: target.systemImage, title: target.name,
                        detail: target.bookTitle.isEmpty ? NSLocalizedString("remote_no_book", comment: "")
                            : String(format: NSLocalizedString("remote_reading_format", comment: ""), target.bookTitle),
                        label: isConnected ? "settings_watch_connected" : "turn_connect_button", isBusy: connectingID == target.id) {
                    if isConnected { onConnected() } else { connect(target) }
                }
                .disabled(connectingID != nil)
            }
        }
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
        .padding(1)
    }

    /// Goes on until an iPad shows up, so nobody has to ask again after opening PagePilot there.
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
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onConnected()
            } else {
                couldNotConnect = true
                searches += 1
            }
        }
    }
}

/// The list in a sheet of its own.
struct NearbyIPadSelectionView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RemoteSheet { layout in
            NearbyIPadList(layout: layout) { dismiss() }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
    }
}

#Preview {
    NavigationStack {
        WatchSettingsView()
    }
}
