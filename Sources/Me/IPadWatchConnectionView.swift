//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

/// iPad side of Watch Page Turn: modern elevated card layout matching WatchSettingsView.
struct IPadWatchConnectionView: View {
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
        .navigationTitle(NSLocalizedString("watch_settings_title", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: paywallSource)
        }
        .onAppear {
            service.activate()
        }
    }

    private var canReceiveRemoteTurns: Bool {
        RemoteControlTrialQuota.canPerformRemoteTurn(hasProAccess: proPurchase.hasProAccess)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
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
                    Text(LocalizedStringKey(statusTitle))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                    Text(LocalizedStringKey(statusDetail))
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
                    Text(LocalizedStringKey("ipad_page_turn_pro_required"))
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
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(AppColors.accentTeal, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(PremiumButtonStyle())
                }
            } else if !isPhoneLinked {
                Divider()
                    .opacity(colorScheme == .dark ? 0.35 : 0.6)

                Text(LocalizedStringKey(proPurchase.hasProAccess ? "ipad_page_turn_hint_pro" : "ipad_page_turn_hint"))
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
        guard canReceiveRemoteTurns else { return "ipad_page_turn_not_receiving" }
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
