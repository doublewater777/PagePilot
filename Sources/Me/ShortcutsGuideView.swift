//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AppIntents
import SwiftUI

/// Guides users to discover PagePilot's Siri voice commands, App Shortcuts, and Focus automations.
struct ShortcutsGuideView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let ideas: [(
        id: String,
        tint: Color,
        titleKey: String,
        triggerIcon: String,
        triggerKey: String,
        resultIcon: String,
        resultKey: String
    )] = [
        ("continue", AppColors.accentBlue, "shortcuts_idea_continue_title", "waveform", "shortcuts_flow_siri_trigger", "book.pages.fill", "shortcuts_flow_siri_result"),
        ("bedtime", .indigo, "shortcuts_idea_bedtime_title", "moon.stars.fill", "shortcuts_flow_bedtime_trigger", "circle.lefthalf.filled", "shortcuts_flow_bedtime_result"),
        ("quotes", AppColors.accentTeal, "shortcuts_idea_quotes_title", "sun.max.fill", "shortcuts_flow_quotes_trigger", "text.quote", "shortcuts_flow_quotes_result"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroCard
                actionsList
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 24 : 16)
            .padding(.vertical, 16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.background.ignoresSafeArea())
        .navigationTitle(meL10n("settings_shortcuts_title"))
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.locale, AppAppearancePreferences.locale)
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(AppColors.accentGradient)
                Text(meL10n("shortcuts_siri_bubble"))
                    .font(.system(size: 14.5, weight: .semibold, design: .serif))
                    .foregroundStyle(AppColors.primaryText)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(
                        AppColors.accentBlue.opacity(colorScheme == .dark ? 0.18 : 0.10),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                Spacer(minLength: 0)
            }

            #if !targetEnvironment(macCatalyst)
            ShortcutsLink()
                .shortcutsLinkStyle(colorScheme == .dark ? .lightOutline : .darkOutline)
                .frame(maxWidth: .infinity, alignment: .leading)
            #else
            Button {
                if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
            } label: {
                Label(meL10n("shortcuts_open_app_button"), systemImage: "arrow.up.forward.app")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AppColors.primaryButtonFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundStyle(AppColors.primaryButtonForeground)
            }
            .buttonStyle(.plain)
            #endif
        }
        .meElevatedCard(cornerRadius: 18, shadow: false)
    }

    private var actionsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            MeSectionCaption(text: meL10n("shortcuts_guide_section_ideas"))
            VStack(spacing: 10) {
                ForEach(ideas, id: \.id) { idea in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(meL10n(idea.titleKey))
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)

                        HStack(spacing: 8) {
                            flowBadge(icon: idea.triggerIcon, text: meL10n(idea.triggerKey), tint: idea.tint, filled: false)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(idea.tint)
                            flowBadge(icon: idea.resultIcon, text: meL10n(idea.resultKey), tint: idea.tint, filled: true)
                        }
                    }
                    .meElevatedCard(cornerRadius: 16, shadow: false)
                }
            }
        }
    }

    private func flowBadge(icon: String, text: String, tint: Color, filled: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(filled ? .white : tint)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(filled ? .white : AppColors.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(colorScheme == .dark ? 0.16 : 0.09)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }
}
