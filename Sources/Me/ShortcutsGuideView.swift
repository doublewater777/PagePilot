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

    private let ideas: [(id: String, icon: String, tint: Color, titleKey: String, subtitleKey: String)] = [
        ("continue", "book.pages.fill", AppColors.accentBlue, "shortcuts_idea_continue_title", "shortcuts_idea_continue_desc"),
        ("bedtime", "moon.stars.fill", .indigo, "shortcuts_idea_bedtime_title", "shortcuts_idea_bedtime_desc"),
        ("quotes", "text.quote", AppColors.accentBlue, "shortcuts_idea_quotes_title", "shortcuts_idea_quotes_desc"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heroCard
                actionsList
                Text(meL10n("shortcuts_guide_footer"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .padding(.horizontal, 4)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(AppColors.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(meL10n("shortcuts_guide_headline")).font(.system(size: 17, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n("shortcuts_guide_subtitle"))
                        .font(.system(size: 13))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            #if !targetEnvironment(macCatalyst)
            ShortcutsLink()
                .shortcutsLinkStyle(colorScheme == .dark ? .lightOutline : .darkOutline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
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
        .meElevatedCard(cornerRadius: 16, shadow: false)
    }

    private var actionsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            MeSectionCaption(text: meL10n("shortcuts_guide_section_ideas"))
            VStack(spacing: 0) {
                ForEach(Array(ideas.enumerated()), id: \.offset) { index, idea in
                    HStack(alignment: .top, spacing: 12) {
                        MeIconBadge(icon: idea.icon, tint: idea.tint, foreground: .white, size: 30, iconSize: 15, cornerRadius: 8, fillOpacity: 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(meL10n(idea.titleKey)).font(.system(size: 15, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                            Text(meL10n(idea.subtitleKey))
                                .font(.system(size: 13))
                                .foregroundStyle(AppColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    if index < ideas.count - 1 { Divider().padding(.leading, 56) }
                }
            }
            .meElevatedCard(cornerRadius: 16, padding: nil, shadow: false)
        }
    }
}
