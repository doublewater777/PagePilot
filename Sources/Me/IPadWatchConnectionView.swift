//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

/// The page turn tab of the iPad shows this while an iPhone is looking for it.
/// The watch turns its pages through the iPhone too.
struct IPadReceiverView: View {
    @ObservedObject private var service = WatchPageTurnService.shared
    let control: TourControl
    let chooseBook: () -> Void
    @State private var showPaywall = false

    var body: some View {
        let isLinked = service.peerHostState.connectedPeerCount > 0
        RemoteSheet(turns: service.activityLog.entries.first?.id.hashValue ?? 0) { layout in
            RemoteNotice {
                PaintedWords(title: NSLocalizedString(isLinked ? "ipad_page_turn_phone_linked" : control == .watch ? "turn_connect_watch" : "turn_connect_iphone", comment: ""),
                             layout: layout) {
                    PaintedText(isLinked ? "turn_\(control.rawValue)_line" : control.hint(for: .iPad), font: layout.textFont)
                }
                Group {
                    if isLinked {
                        Button(NSLocalizedString("remote_receive_read", comment: ""), action: chooseBook).buttonStyle(PaintedButtonStyle())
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

    private var isReceiving: Bool {
        service.peerHostState.isListening
    }

    private var isPhoneLinked: Bool {
        service.peerHostState.connectedPeerCount > 0
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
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
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(NSLocalizedString(titleKey, comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.locale, AppAppearancePreferences.locale)
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear {
            service.activate()
        }
    }

    private var statusCard: some View {
        let canReceiveRemoteTurns = proPurchase.hasProAccess
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            (isPhoneLinked ? AppColors.accentTeal : AppColors.accentBlue)
                                .opacity(colorScheme == .dark ? 0.20 : 0.11)
                        )
                        .frame(width: 46, height: 46)
                    Image(systemName: statusIcon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(isPhoneLinked ? AppColors.accentTeal : AppColors.accentBlue)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(NSLocalizedString(canReceiveRemoteTurns ? statusTitle : "ipad_page_turn_not_receiving", comment: ""))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(NSLocalizedString(statusDetail, comment: ""))
                        .font(.system(size: 13))
                        .foregroundStyle(AppColors.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            if !canReceiveRemoteTurns {
                Divider()
                    .opacity(colorScheme == .dark ? 0.35 : 0.6)

                VStack(alignment: .leading, spacing: 10) {
                    Text(NSLocalizedString("ipad_page_turn_pro_required", comment: ""))
                        .font(.system(size: 13))
                        .foregroundStyle(AppColors.secondaryText)

                    Button {
                        paywallSource = "ipad_watch_status_pro_button"
                        showPaywall = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "crown.fill")
                                .foregroundColor(.yellow)
                            Text(NSLocalizedString("settings_upgrade_pro", comment: ""))
                                .font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundStyle(AppColors.primaryButtonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(PremiumButtonStyle())
                }
            } else if titleKey == "watch_settings_title" && !PagePilotReaderHost.isMac {
                Divider()
                Text(NSLocalizedString("tour_tablet_watch", comment: ""))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !isPhoneLinked {
                Divider()
                    .opacity(colorScheme == .dark ? 0.35 : 0.6)

                Text(NSLocalizedString("ipad_page_turn_hint", comment: ""))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    isPhoneLinked
                        ? AppColors.accentTeal.opacity(colorScheme == .dark ? 0.42 : 0.28)
                        : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055),
                    lineWidth: isPhoneLinked ? 1.15 : 0.75
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.045), radius: 12, y: 4)
    }

    private var statusIcon: String {
        if isPhoneLinked { return "checkmark.circle.fill" }
        return isReceiving ? "antenna.radiowaves.left.and.right" : "pause.circle"
    }

    private var statusTitle: String {
        return isReceiving ? "ipad_page_turn_receiving" : "ipad_page_turn_starting"
    }

    private var statusDetail: String {
        isPhoneLinked ? "ipad_page_turn_phone_linked" : "ipad_page_turn_phone_waiting"
    }
}

#Preview {
    NavigationStack {
        IPadWatchConnectionView()
    }
}
