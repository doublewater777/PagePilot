//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

/// Shown on iPad while waiting for an iPhone link (which also relays Apple Watch turns).
struct IPadReceiverView: View {
    @ObservedObject private var service = WatchPageTurnService.shared
    let control: TourControl
    let chooseBook: () -> Void
    @State private var showPaywall = false

    var body: some View {
        let isLinked = service.peerHostState.connectedPeerCount > 0
        RemoteSheet(control: control, turns: service.activityLog.entries.first?.id.hashValue ?? 0) { layout in
            RemoteNotice {
                PaintedWords(
                    title: meL10n(isLinked ? "ipad_page_turn_phone_linked" : (control == .watch ? "turn_connect_watch" : "turn_connect_iphone")),
                    layout: layout
                ) {
                    PaintedText(isLinked ? "turn_linked_line" : control.hint(for: .iPad), font: layout.textFont)
                }
                Group {
                    if isLinked {
                        Button(meL10n("remote_receive_read"), action: chooseBook).buttonStyle(PaintedButtonStyle())
                    } else {
                        ProgressView().controlSize(.large)
                    }
                }
                .frame(minHeight: 56)
                .padding(.top, 26)
                ProNote(key: "ipad_page_turn_pro_required") { showPaywall = true }
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .onAppear { service.activate() }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "ipad_receiver_pro_note")
        }
    }
}

/// iPad side of Watch Page Turn: modern elevated card layout matching WatchSettingsView.
struct IPadWatchConnectionView: View {
    var titleKey = "watch_settings_title"
    @Environment(\.colorScheme) private var colorScheme
    @State private var showPaywall = false
    @State private var paywallSource = "ipad_watch_settings_upgrade"
    @ObservedObject private var service = WatchPageTurnService.shared
    @ObservedObject private var proPurchase = ProPurchaseManager.shared

    private var isReceiving: Bool { service.peerHostState.isListening }
    private var isPhoneLinked: Bool { service.peerHostState.connectedPeerCount > 0 }
    private var statusIcon: String { isPhoneLinked ? "checkmark.circle.fill" : (isReceiving ? "antenna.radiowaves.left.and.right" : "pause.circle") }
    private var statusTitle: String { isReceiving ? "ipad_page_turn_receiving" : "ipad_page_turn_starting" }
    private var statusDetail: String { isPhoneLinked ? "ipad_page_turn_phone_linked" : "ipad_page_turn_phone_waiting" }

    var body: some View {
        MeCardScrollPage(titleKey: titleKey) {
            statusCard
            WatchPageTurnRecentSection(
                entries: service.activityLog.entries,
                emptyText: "page_turn_recent_empty_ipad",
                onProRequested: {
                    paywallSource = "ipad_watch_recent_pro_entry"
                    showPaywall = true
                }
            )
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear { service.activate() }
    }

    private var statusCard: some View {
        let canReceive = proPurchase.hasProAccess
        let tint = isPhoneLinked ? AppColors.accentTeal : AppColors.accentBlue
        let cardTitleKey: String = {
            if canReceive { return statusTitle }
            return isPhoneLinked ? "ipad_page_turn_phone_linked" : "ipad_page_turn_not_receiving"
        }()
        let cardDetailKey: String = {
            if canReceive { return statusDetail }
            return isPhoneLinked ? "ipad_page_turn_pro_upgrade_detail" : "ipad_page_turn_phone_waiting"
        }()
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 0) {
                if titleKey == "watch_settings_title" {
                    PageTurnChainNode(
                        systemImage: "applewatch",
                        pillText: isPhoneLinked ? "settings_watch_connected" : "turn_device_watch_relay",
                        pillTint: isPhoneLinked ? AppColors.accentTeal : AppColors.secondaryText,
                        iconActive: isPhoneLinked
                    )
                    PageTurnChainConnector(isReady: isPhoneLinked)
                }
                PageTurnChainNode(
                    systemImage: "iphone",
                    pillText: isPhoneLinked ? "ipad_page_turn_phone_linked" : "ipad_page_turn_phone_waiting",
                    pillTint: isPhoneLinked ? AppColors.accentTeal : AppColors.accentBlue,
                    iconActive: isPhoneLinked
                )
                PageTurnChainConnector(isReady: isPhoneLinked && canReceive)
                PageTurnChainNode(
                    systemImage: PagePilotReaderHost.isMac ? "laptopcomputer" : "ipad.landscape",
                    pillText: "page_turn_chain_this_device",
                    pillTint: canReceive ? AppColors.accentBlue : AppColors.secondaryText,
                    iconActive: canReceive
                )
            }
            .padding(.top, 2)

            if !canReceive {
                Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)
                VStack(alignment: .leading, spacing: 10) {
                    Text(meL10n("ipad_page_turn_pro_required")).font(.system(size: 13)).foregroundStyle(AppColors.secondaryText)
                    Button {
                        paywallSource = "ipad_watch_status_pro_button"
                        showPaywall = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "crown.fill").foregroundColor(.yellow)
                            Text(meL10n("settings_upgrade_pro")).font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundStyle(AppColors.primaryButtonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(PremiumButtonStyle())
                }
            } else if !isPhoneLinked {
                Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)
                HStack(spacing: 8) {
                    Image(systemName: statusIcon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppColors.accentBlue)
                    Text(meL10n(titleKey == "watch_settings_title" && !PagePilotReaderHost.isMac ? "tour_tablet_watch" : "ipad_page_turn_hint"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppColors.accentTeal)
                    Text(meL10n(cardTitleKey))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                    Spacer()
                    Text(meL10n(cardDetailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.accentTeal)
                }
            }
        }
        .meElevatedCard(cornerRadius: 22, highlight: isPhoneLinked ? AppColors.accentTeal : nil)
    }
}
