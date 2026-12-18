//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

/// Pure, testable rules for Watch onboarding guide pacing and fallback controls.
enum WatchGuideActionPolicy {
    static func autoCollapseDelaySeconds(for availability: WatchAvailability) -> Int {
        switch availability {
        case .checking, .connectionFailed, .ready, .unreachable:
            // Give readers enough time to lift their wrist, open PagePilot on Watch, and turn a page.
            return 18
        case .appNotInstalled, .unpaired, .unsupported:
            return 14
        }
    }

    static func showsReconnectAction(for availability: WatchAvailability) -> Bool {
        availability == .connectionFailed || availability == .unreachable || availability == .appNotInstalled
    }

    static func showsPhoneRemoteFallback(for availability: WatchAvailability) -> Bool {
        availability != .ready
    }

    static func statusBadgeKey(for availability: WatchAvailability) -> String {
        switch availability {
        case .checking:
            return "watch_checking_badge"
        case .connectionFailed:
            return "watch_status_disconnected"
        case .ready:
            return "onboarding_watch_badge_ready"
        case .unreachable:
            return "onboarding_watch_badge_open_watch"
        case .appNotInstalled:
            return "onboarding_watch_badge_install"
        case .unpaired, .unsupported:
            return "onboarding_watch_badge_not_worn"
        }
    }
}

struct OnboardingWatchGuideView: View {
    @ObservedObject var service: WatchPageTurnService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPulsing = false
    @State private var isCollapsed = false

    let dismissTitle: LocalizedStringKey
    let onDismiss: () -> Void
    let onCollapse: () -> Void
    let onOpenPhoneRemote: (() -> Void)?

    init(
        service: WatchPageTurnService,
        dismissTitle: LocalizedStringKey = "onboarding_watch_skip",
        onDismiss: @escaping () -> Void,
        onCollapse: @escaping () -> Void = {},
        onOpenPhoneRemote: (() -> Void)? = nil
    ) {
        self.service = service
        self.dismissTitle = dismissTitle
        self.onDismiss = onDismiss
        self.onCollapse = onCollapse
        self.onOpenPhoneRemote = onOpenPhoneRemote
    }

    var body: some View {
        Group {
            if isCollapsed {
                collapsedGuide
            } else {
                expandedGuide
            }
        }
        .task(id: service.watchAvailability) {
            let delay = WatchGuideActionPolicy.autoCollapseDelaySeconds(for: service.watchAvailability)
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled, !isCollapsed else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                isCollapsed = true
            }
            onCollapse()
        }
    }

    private var collapsedGuide: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    isCollapsed = false
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: statusIcon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(statusTint)
                    Text(service.watchAvailability == .appNotInstalled ? "onboarding_watch_install_title" : "onboarding_watch_try")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(Text(dismissTitle))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(statusTint.opacity(0.22), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.1), radius: 14, y: 6)
    }

    private var expandedGuide: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(statusTint.opacity(colorScheme == .dark ? 0.22 : 0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: statusIcon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(statusTint)
                        .scaleEffect(isPulsing && !reduceMotion && service.watchAvailability == .ready ? 1.09 : 1)
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                                isPulsing = true
                            }
                        }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(statusTitle)
                            .font(.headline)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Text(LocalizedStringKey(WatchGuideActionPolicy.statusBadgeKey(for: service.watchAvailability)))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(statusTint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(statusTint.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                    }

                    Text(statusDetail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Action bar: reconnect + 1-tap Phone Remote fallback so non-ready users never hit a dead end
            HStack(spacing: 8) {
                if WatchGuideActionPolicy.showsReconnectAction(for: service.watchAvailability) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        service.refreshWatchConnection()
                    } label: {
                        Label("onboarding_watch_retry_connection", systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if WatchGuideActionPolicy.showsPhoneRemoteFallback(for: service.watchAvailability),
                   let onOpenPhoneRemote {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onOpenPhoneRemote()
                    } label: {
                        Label("onboarding_watch_try_phone_remote", systemImage: "ipad.and.iphone")
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColors.actionFill)
                    .controlSize(.small)
                }

                Spacer(minLength: 4)

                Button(dismissTitle, action: onDismiss)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(statusTint.opacity(0.22), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.1), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private var statusTint: Color {
        switch service.watchAvailability {
        case .ready:
            return AppColors.accentTeal
        case .checking, .connectionFailed, .appNotInstalled, .unreachable:
            return AppColors.accentBlue
        case .unsupported, .unpaired:
            return .secondary
        }
    }

    private var statusIcon: String {
        switch service.watchAvailability {
        case .unsupported, .unpaired:
            return "applewatch.slash"
        case .appNotInstalled:
            return "square.and.arrow.down"
        case .checking, .connectionFailed, .unreachable:
            return "applewatch"
        case .ready:
            return "arrow.right.page.on.rectangle"
        }
    }

    private var statusTitle: LocalizedStringKey {
        switch service.watchAvailability {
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
        switch service.watchAvailability {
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

struct OnboardingIPadReaderHintView: View {
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(AppColors.accentBlue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("onboarding_ipad_reader_hint_title")
                        .font(.headline)
                    Text(LocalizedStringKey(PagePilotReaderHost.isMac ? "ipad_page_turn_hint" : "onboarding_ipad_reader_hint_detail"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Button("onboarding_handoff_done", action: onDismiss)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(AppColors.accentBlue.opacity(0.16), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.1), radius: 18, y: 8)
        .environment(\.locale, AppAppearancePreferences.locale)
    }
}
