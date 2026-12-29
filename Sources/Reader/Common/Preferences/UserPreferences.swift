//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import Foundation
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

// MARK: - Reader Theme Appearance Bridge

/// Maps the reader's active EPUB preferences to matching native chrome colors.
struct ReaderThemeAppearance: Equatable {
    let backgroundColor: UIColor
    let primaryTextColor: UIColor
    let secondaryTextColor: UIColor
    let isDarkSurface: Bool

    static func resolve(preferences: EPUBPreferences?, systemStyle: UIUserInterfaceStyle) -> ReaderThemeAppearance {
        if let customBg = preferences?.backgroundColor?.color {
            let uiBg = UIColor(customBg)
            let isDark = uiBg.isPerceptuallyDark
            let fg = preferences?.textColor.map { UIColor($0.color) } ?? (isDark ? AppColors.readerDarkText : .label)
            return ReaderThemeAppearance(
                backgroundColor: uiBg,
                primaryTextColor: fg,
                secondaryTextColor: fg.withAlphaComponent(0.55),
                isDarkSurface: isDark
            )
        }

        switch preferences?.theme ?? (systemStyle == .dark ? .dark : .light) {
        case .dark:
            return ReaderThemeAppearance(
                backgroundColor: AppColors.readerDarkBackground,
                primaryTextColor: AppColors.readerDarkText,
                secondaryTextColor: AppColors.readerDarkText.withAlphaComponent(0.56),
                isDarkSurface: true
            )
        case .sepia:
            return ReaderThemeAppearance(
                backgroundColor: AppColors.readerSepiaBackground,
                primaryTextColor: AppColors.readerSepiaText,
                secondaryTextColor: AppColors.readerSepiaText.withAlphaComponent(0.62),
                isDarkSurface: false
            )
        case .light:
            return ReaderThemeAppearance(
                backgroundColor: .white,
                primaryTextColor: UIColor(red: 28 / 255, green: 30 / 255, blue: 33 / 255, alpha: 1),
                secondaryTextColor: UIColor(red: 96 / 255, green: 104 / 255, blue: 115 / 255, alpha: 0.78),
                isDarkSurface: false
            )
        }
    }

    @MainActor
    static func nextPage(systemStyle: UIUserInterfaceStyle) async -> ReaderThemeAppearance {
        let stored = try? await UserDefaultsUserPreferencesStore<EPUBPreferences>().preferences(for: Book.Id(rawValue: 0))
        return resolve(preferences: (stored ?? .empty).withPaper(for: systemStyle), systemStyle: systemStyle)
    }

    var cssHexBackground: String { backgroundColor.hexRGBString }
    var cssHexText: String { primaryTextColor.hexRGBString }
}

private extension UIColor {
    var isPerceptuallyDark: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.299 * r + 0.587 * g + 0.114 * b) < 0.5
    }

    var hexRGBString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolvedColor(with: UITraitCollection.current).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

// MARK: - ViewModel

final class UserPreferencesViewModel<
    S: ConfigurableSettings,
    P: ConfigurablePreferences,
    E: PreferencesEditor
>: ObservableObject where E.Preferences == P {
    @Published private(set) var editor: E

    private let bookId: Book.Id
    private let configurable: AnyConfigurable<S, P, E>
    private let store: AnyUserPreferencesStore<P>
    private var subscriptions = Set<AnyCancellable>()

    init<C: Configurable, ST: UserPreferencesStore>(
        bookId: Book.Id,
        preferences: P,
        configurable: C,
        store: ST,
        shown: @escaping (P) -> P = { $0 }
    ) where C.Settings == S, C.Preferences == P, C.Editor == E, ST.Preferences == P {
        editor = configurable.editor(of: preferences)
        self.bookId = bookId
        self.configurable = configurable.eraseToAnyConfigurable()
        self.store = store.eraseToAnyPreferencesStore()

        let stream = store.preferencesPublisher(for: bookId).receive(on: DispatchQueue.main)
        stream.compactMap { configurable.editor(of: $0) }.assign(to: &$editor)
        stream.dropFirst().sink { configurable.submitPreferences(shown($0)) }.store(in: &subscriptions)
    }

    func commit() {
        Task { try? await store.savePreferences(editor.preferences, of: bookId) }
    }
}

// MARK: - Modern Visual Reader Preferences Panel

struct UserPreferences<
    S: ConfigurableSettings,
    P: ConfigurablePreferences,
    E: PreferencesEditor
>: View where E.Preferences == P {
    @ObservedObject var model: UserPreferencesViewModel<S, P, E>
    var onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var screenBrightness: Double = Self.currentScreenBrightness()
    @State private var showAdvancedTypography = false
    @ObservedObject private var bookFonts = BookFonts.shared
    @State private var awaitedFont: FontFamily?
    @State private var fontDownloadFailed = false

    private let languages: [Language?] = [nil] + Language.all
        .map { $0.removingRegion() }
        .removingDuplicates()
        .sorted { $0.localizedDescription() <= $1.localizedDescription() }

    var body: some View { userPreferences(editor: model.editor, commit: model.commit) }

    @MainActor
    private static func currentScreenBrightness() -> Double {
        #if targetEnvironment(macCatalyst)
        1.0
        #else
        Double(DuoLayoutPolicy.activeDisplayScreen()?.brightness ?? 0.5)
        #endif
    }

    @MainActor
    private static func applyScreenBrightness(_ value: Double) {
        #if !targetEnvironment(macCatalyst)
        DuoLayoutPolicy.activeDisplayScreen()?.brightness = CGFloat(min(max(value, 0.02), 1.0))
        #endif
    }

    func userPreferences<PE: PreferencesEditor>(editor: PE, commit: @escaping () -> Void) -> some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    switch editor {
                    case let editor as EPUBPreferencesEditor:
                        switch editor.layout {
                        case .reflowable:
                            reflowableVisualPanel(editor: editor, commit: commit)
                        case .fixed:
                            fixedLayoutPanel(
                                commit: commit,
                                backgroundColor: editor.backgroundColor,
                                fit: editor.fit,
                                language: editor.language,
                                nullableOffsetFirstPage: editor.offsetFirstPage,
                                readingProgression: editor.readingProgression,
                                spread: editor.spread
                            )
                        }
                    case let editor as PDFPreferencesEditor:
                        fixedLayoutPanel(
                            commit: commit,
                            fit: editor.fit,
                            offsetFirstPage: editor.offsetFirstPage,
                            pageSpacing: editor.pageSpacing,
                            readingProgression: editor.readingProgression,
                            scroll: editor.scroll,
                            scrollAxis: editor.scrollAxis,
                            spread: editor.spread,
                            showsPDFThemePicker: true
                        )
                    case let editor as AudioPreferencesEditor:
                        audioPanel(commit: commit, volume: editor.volume, speed: editor.speed)
                    default:
                        Text(NSLocalizedString("prefs_no_user_preferences", comment: ""))
                            .foregroundStyle(AppColors.secondaryText)
                            .padding(.vertical, 32)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle(NSLocalizedString("reader_prefs_title", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(NSLocalizedString("prefs_reset", comment: "")) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        editor.clear()
                        commit()
                        if model.editor is EPUBPreferencesEditor {
                            PDFPaperThemeStore.resetToSystem(syncToEPUB: false)
                        } else if model.editor is PDFPreferencesEditor {
                            PDFPaperThemeStore.resetToSystem(syncToEPUB: true)
                        }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppColors.secondaryText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton(accessibilityLabel: NSLocalizedString("prefs_close", comment: ""), action: onClose)
                }
            }
        }
        .onAppear { screenBrightness = Self.currentScreenBrightness() }
    }

    // MARK: - Reflowable EPUB Visual Panel

    @ViewBuilder
    private func reflowableVisualPanel(editor: EPUBPreferencesEditor, commit: @escaping () -> Void) -> some View {
        #if !targetEnvironment(macCatalyst)
        brightnessCard
        #endif
        themeSwatchesCard(theme: editor.theme, backgroundColor: editor.backgroundColor, textColor: editor.textColor, commit: commit)
        typographyQuickCard(fontSize: editor.fontSize, fontFamily: editor.fontFamily, commit: commit)
        PageTurnAnimationPickerCard(colorScheme: colorScheme, scroll: editor.scroll, commit: commit)
        layoutQuickCard(lineHeight: editor.lineHeight, pageMargins: editor.pageMargins, columnCount: editor.columnCount, publisherStyles: editor.publisherStyles, commit: commit)
        advancedTypographyCard(editor: editor, commit: commit)
    }

    private var brightnessCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(AppColors.secondaryText)
            Slider(value: $screenBrightness, in: 0.05...1.0)
                .tint(AppColors.accentBlue)
                .onChange(of: screenBrightness) { _, newValue in Self.applyScreenBrightness(newValue) }
            Image(systemName: "sun.max.fill").font(.system(size: 16, weight: .medium)).foregroundStyle(AppColors.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .readerPanelCard(colorScheme: colorScheme)
        .accessibilityLabel(NSLocalizedString("reader_prefs_brightness", comment: ""))
    }

    private func themeSwatchesCard(
        theme: AnyEnumPreference<ReadiumNavigator.Theme>,
        backgroundColor: AnyPreference<ReadiumNavigator.Color>,
        textColor: AnyPreference<ReadiumNavigator.Color>,
        commit: @escaping () -> Void
    ) -> some View {
        let previewPrefs = EPUBPreferences(backgroundColor: backgroundColor.value, textColor: textColor.value, theme: theme.value)
        let activePreset = ReaderPaperPreset.matching(preferences: previewPrefs, systemStyle: colorScheme == .dark ? .dark : .light)

        return VStack(alignment: .leading, spacing: 10) {
            panelSectionHeader(NSLocalizedString("reader_prefs_theme_section", comment: ""))
            HStack(spacing: 8) {
                ForEach(ReaderPaperPreset.allCases) { preset in
                    let isSelected = activePreset == preset
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        preset.apply(theme: theme, backgroundColor: backgroundColor, textColor: textColor)
                        PDFPaperThemeStore.current = preset
                        commit()
                    } label: {
                        VStack(spacing: 6) {
                            Text("Aa")
                                .font(.system(size: 19, weight: .semibold, design: .serif))
                                .foregroundStyle(preset.swiftUITextColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(preset.swiftUIBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(isSelected ? AppColors.accentBlue : SwiftUI.Color.primary.opacity(0.12), lineWidth: isSelected ? 2.2 : 0.75)
                                )
                            Text(preset.localizedTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
    }

    private func typographyQuickCard(
        fontSize: AnyRangePreference<Double>,
        fontFamily: AnyPreference<FontFamily?>,
        commit: @escaping () -> Void
    ) -> some View {
        let isChineseLocale = AppAppearancePreferences.locale.identifier.hasPrefix("zh")
        let latin: [FontFamily?] = [.literata, .georgia, .palatino, .baskerville]
        let supportedFonts: [FontFamily?] = [nil]
            + (isChineseLocale ? [.songti, .pingFang, .kaiti, .yuanti] + latin : latin + [.pingFang, .songti, .kaiti, .yuanti])
            + [.iaWriterDuospace, .openDyslexic]
        let currentFont = fontFamily.value ?? fontFamily.effectiveValue
        let specimen = isChineseLocale ? "永Aa" : "Aa"

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    panelSectionHeader(NSLocalizedString("reader_prefs_font_size", comment: ""))
                    Spacer()
                    Text(fontSize.format(value: fontSize.value ?? fontSize.effectiveValue))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppColors.accentBlue)
                }

                HStack(spacing: 0) {
                    fontSizeStepButton(pointSize: 15, suffix: " -") { fontSize.decrement(); commit() }
                    Rectangle().fill(SwiftUI.Color.primary.opacity(0.09)).frame(width: 1, height: 22)
                    fontSizeStepButton(pointSize: 22, suffix: " +") { fontSize.increment(); commit() }
                }
                .background(SwiftUI.Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                panelSectionHeader(NSLocalizedString("reader_prefs_typeface", comment: ""))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(supportedFonts.enumerated()), id: \.offset) { _, family in
                            let isSelected = currentFont == family
                            let needsDownload = bookFonts.needsDownload(family)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                awaitedFont = needsDownload ? family : nil
                                if let family, needsDownload {
                                    fetchFont(family)
                                } else {
                                    fontFamily.set(family)
                                    commit()
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    Text(specimen)
                                        .font(previewFont(for: family))
                                        .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.primaryText)
                                        .frame(height: 22)
                                    HStack(spacing: 3) {
                                        Text(fontDisplayName(for: family))
                                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                        if let family, needsDownload {
                                            ZStack {
                                                if bookFonts.arriving.contains(family) {
                                                    ProgressView().controlSize(.mini)
                                                } else {
                                                    Image(systemName: "arrow.down.circle").font(.system(size: 11, weight: .medium))
                                                }
                                            }
                                            .frame(width: 14, height: 14)
                                        }
                                    }
                                    .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.secondaryText)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(minWidth: 74)
                                .selectableChipStyle(isSelected: isSelected, colorScheme: colorScheme, cornerRadius: 11, strokeWidth: 1.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if supportedFonts.contains(where: bookFonts.needsDownload) {
                    Text(NSLocalizedString("reader_font_download_note", comment: ""))
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
        .alert(NSLocalizedString("reader_font_download_failed", comment: ""), isPresented: $fontDownloadFailed) {}
    }

    private func fontSizeStepButton(pointSize: CGFloat, suffix: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text("A")
                .font(.system(size: pointSize, weight: .semibold))
                .foregroundStyle(AppColors.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NSLocalizedString("prefs_font_size", comment: "") + suffix)
    }

    private func fetchFont(_ family: FontFamily) {
        Task {
            do {
                try await bookFonts.fetch(family)
                guard awaitedFont == family, !bookFonts.needsDownload(family),
                      let editor = model.editor as? EPUBPreferencesEditor else { return }
                awaitedFont = nil
                editor.fontFamily.set(family)
                model.commit()
            } catch {
                fontDownloadFailed = true
            }
        }
    }

    private func layoutQuickCard(
        lineHeight: AnyRangePreference<Double>,
        pageMargins: AnyRangePreference<Double>,
        columnCount: AnyEnumPreference<ColumnCount>,
        publisherStyles: AnyPreference<Bool>,
        commit: @escaping () -> Void
    ) -> some View {
        let currentLineHeight = lineHeight.value ?? lineHeight.effectiveValue
        let currentMargins = pageMargins.value ?? pageMargins.effectiveValue
        let currentColumns = columnCount.value ?? columnCount.effectiveValue
        let labels = [
            NSLocalizedString("reader_prefs_compact", comment: ""),
            NSLocalizedString("reader_prefs_comfortable", comment: ""),
            NSLocalizedString("reader_prefs_relaxed", comment: ""),
        ]

        return VStack(alignment: .leading, spacing: 14) {
            presetRow(
                titleKey: "reader_prefs_line_spacing",
                formattedValue: lineHeight.format(value: currentLineHeight),
                presets: Array(zip(labels, [1.2, 1.5, 1.85])),
                isSelected: { !(publisherStyles.value ?? publisherStyles.effectiveValue) && abs(currentLineHeight - $0) < 0.16 },
                onSelect: { value in
                    if publisherStyles.effectiveValue { publisherStyles.set(false) }
                    lineHeight.set(value)
                    commit()
                }
            )

            presetRow(
                titleKey: "reader_prefs_margins",
                formattedValue: pageMargins.format(value: currentMargins),
                presets: Array(zip(labels, [0.75, 1.15, 1.6])),
                isSelected: { abs(currentMargins - $0) < 0.2 },
                onSelect: { pageMargins.set($0); commit() }
            )

            if columnCount.isEffective {
                Divider()
                HStack {
                    Text(NSLocalizedString("prefs_columns", comment: ""))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppColors.primaryText)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { currentColumns },
                        set: { UIImpactFeedbackGenerator(style: .light).impactOccurred(); columnCount.set($0); commit() }
                    )) {
                        Text(NSLocalizedString("prefs_auto", comment: "")).tag(ColumnCount.auto)
                        Text("1").tag(ColumnCount.one)
                        Text("2").tag(ColumnCount.two)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
            }
        }
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
    }

    private func presetRow(
        titleKey: String,
        formattedValue: String,
        presets: [(String, Double)],
        isSelected: @escaping (Double) -> Bool,
        onSelect: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                panelSectionHeader(NSLocalizedString(titleKey, comment: ""))
                Spacer()
                Text(formattedValue)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppColors.secondaryText)
            }
            HStack(spacing: 8) {
                ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                    presetChip(title: preset.0, isSelected: isSelected(preset.1)) { onSelect(preset.1) }
                }
            }
        }
    }

    private func advancedTypographyCard(editor: EPUBPreferencesEditor, commit: @escaping () -> Void) -> some View {
        DisclosureGroup(isExpanded: $showAdvancedTypography) {
            VStack(spacing: 12) {
                Divider().padding(.top, 4)
                cleanToggleRow(title: NSLocalizedString("prefs_publisher_styles", comment: ""), preference: editor.publisherStyles, commit: commit)

                if !editor.publisherStyles.effectiveValue {
                    cleanPickerRow(title: NSLocalizedString("prefs_text_alignment", comment: ""), preference: editor.textAlign, commit: commit) { v in
                        switch v {
                        case nil: NSLocalizedString("prefs_default", comment: "")
                        case .center: NSLocalizedString("prefs_center", comment: "")
                        case .left: NSLocalizedString("prefs_left", comment: "")
                        case .right: NSLocalizedString("prefs_right", comment: "")
                        case .justify: NSLocalizedString("prefs_justify", comment: "")
                        case .start: NSLocalizedString("prefs_start", comment: "")
                        case .end: NSLocalizedString("prefs_end", comment: "")
                        }
                    }
                    cleanStepperRow(title: NSLocalizedString("prefs_line_height", comment: ""), preference: editor.lineHeight, commit: commit)
                    cleanStepperRow(title: NSLocalizedString("prefs_paragraph_spacing", comment: ""), preference: editor.paragraphSpacing, commit: commit)
                    cleanStepperRow(title: NSLocalizedString("prefs_paragraph_indent", comment: ""), preference: editor.paragraphIndent, commit: commit)
                    cleanStepperRow(title: NSLocalizedString("prefs_letter_spacing", comment: ""), preference: editor.letterSpacing, commit: commit)
                    cleanStepperRow(title: NSLocalizedString("prefs_word_spacing", comment: ""), preference: editor.wordSpacing, commit: commit)
                    cleanToggleRow(title: NSLocalizedString("prefs_hyphens", comment: ""), preference: editor.hyphens, commit: commit)
                    cleanToggleRow(title: NSLocalizedString("prefs_ligatures", comment: ""), preference: editor.ligatures, commit: commit)
                }

                Divider()

                cleanStepperRow(title: NSLocalizedString("prefs_font_weight", comment: ""), preference: editor.fontWeight, commit: commit)
                cleanToggleRow(title: NSLocalizedString("prefs_text_normalization", comment: ""), preference: editor.textNormalization, commit: commit)
                cleanToggleRow(title: NSLocalizedString("prefs_vertical_text", comment: ""), preference: editor.verticalText, commit: commit)
                cleanPickerRow(title: NSLocalizedString("prefs_reading_progression", comment: ""), preference: editor.readingProgression, commit: commit) {
                    $0 == .ltr ? NSLocalizedString("prefs_ltr", comment: "") : NSLocalizedString("prefs_rtl", comment: "")
                }
                cleanPickerRow(title: NSLocalizedString("prefs_image_filter", comment: ""), preference: editor.imageFilter, commit: commit) { v in
                    switch v {
                    case nil: NSLocalizedString("prefs_none", comment: "")
                    case .darken: NSLocalizedString("prefs_darken_colors", comment: "")
                    case .invert: NSLocalizedString("prefs_invert_colors", comment: "")
                    }
                }
                cleanColorRow(title: NSLocalizedString("prefs_text_color", comment: ""), preference: editor.textColor, commit: commit)
                cleanColorRow(title: NSLocalizedString("prefs_background_color", comment: ""), preference: editor.backgroundColor, commit: commit)
                cleanLanguageRow(title: NSLocalizedString("prefs_language", comment: ""), preference: editor.language, commit: commit)
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppColors.accentBlue)
                Text(NSLocalizedString("reader_prefs_advanced", comment: "")).font(.system(size: 14, weight: .semibold)).foregroundStyle(AppColors.primaryText)
            }
        }
        .tint(AppColors.secondaryText)
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
    }

    // MARK: - Fixed Layout / PDF & Audiobook Panels

    @ViewBuilder
    private func fixedLayoutPanel(
        commit: @escaping () -> Void,
        backgroundColor: AnyPreference<ReadiumNavigator.Color>? = nil,
        fit: AnyEnumPreference<ReadiumNavigator.Fit>? = nil,
        language: AnyPreference<Language?>? = nil,
        offsetFirstPage: AnyPreference<Bool>? = nil,
        nullableOffsetFirstPage: AnyPreference<Bool?>? = nil,
        pageSpacing: AnyRangePreference<Double>? = nil,
        readingProgression: AnyEnumPreference<ReadiumNavigator.ReadingProgression>? = nil,
        scroll: AnyPreference<Bool>? = nil,
        scrollAxis: AnyEnumPreference<ReadiumNavigator.Axis>? = nil,
        spread: AnyEnumPreference<ReadiumNavigator.Spread>? = nil,
        showsPDFThemePicker: Bool = false
    ) -> some View {
        #if !targetEnvironment(macCatalyst)
        brightnessCard
        #endif
        if showsPDFThemePicker {
            PDFPaperThemePickerCard(colorScheme: colorScheme)
        }
        PageTurnAnimationPickerCard(colorScheme: colorScheme, scroll: scroll, commit: commit)

        if scroll != nil || fit != nil || spread != nil {
            VStack(alignment: .leading, spacing: 14) {
                if let scrollAxis, (scroll?.effectiveValue ?? true) {
                    cleanPickerRow(title: NSLocalizedString("prefs_scroll_axis", comment: ""), preference: scrollAxis, commit: commit) {
                        $0 == .horizontal ? NSLocalizedString("prefs_horizontal", comment: "") : NSLocalizedString("prefs_vertical", comment: "")
                    }
                }
                if let fit {
                    cleanPickerRow(title: NSLocalizedString("prefs_fit", comment: ""), preference: fit, commit: commit) { v in
                        switch v {
                        case .auto: NSLocalizedString("prefs_auto", comment: "")
                        case .page: NSLocalizedString("prefs_page", comment: "")
                        case .width: NSLocalizedString("prefs_width", comment: "")
                        }
                    }
                }
                if let spread {
                    cleanPickerRow(title: NSLocalizedString("prefs_spread", comment: ""), preference: spread, commit: commit) { v in
                        switch v {
                        case .auto: NSLocalizedString("prefs_auto", comment: "")
                        case .never: NSLocalizedString("prefs_never", comment: "")
                        case .always: NSLocalizedString("prefs_always", comment: "")
                        }
                    }
                }
                if let offsetFirstPage {
                    cleanToggleRow(title: NSLocalizedString("prefs_offset_first_page", comment: ""), preference: offsetFirstPage, commit: commit)
                }
                if let nullableOffsetFirstPage {
                    menuPickerRow(
                        title: NSLocalizedString("prefs_offset_first_page", comment: ""),
                        isEffective: true,
                        selection: nullableOffsetFirstPage.binding(onSet: commit),
                        items: [nil, true, false] as [Bool?],
                        label: {
                            switch $0 {
                            case nil: NSLocalizedString("prefs_auto", comment: "")
                            case true: NSLocalizedString("prefs_yes", comment: "")
                            case false: NSLocalizedString("prefs_no", comment: "")
                            }
                        }
                    )
                }
                if let pageSpacing {
                    cleanStepperRow(title: NSLocalizedString("prefs_page_spacing", comment: ""), preference: pageSpacing, commit: commit)
                }
            }
            .padding(14)
            .readerPanelCard(colorScheme: colorScheme)
        }

        if readingProgression != nil || backgroundColor != nil || language != nil {
            VStack(alignment: .leading, spacing: 12) {
                if let readingProgression {
                    cleanPickerRow(title: NSLocalizedString("prefs_reading_progression", comment: ""), preference: readingProgression, commit: commit) {
                        $0 == .ltr ? NSLocalizedString("prefs_ltr", comment: "") : NSLocalizedString("prefs_rtl", comment: "")
                    }
                }
                if let backgroundColor {
                    cleanColorRow(title: NSLocalizedString("prefs_background_color", comment: ""), preference: backgroundColor, commit: commit)
                }
                if let language {
                    cleanLanguageRow(title: NSLocalizedString("prefs_language", comment: ""), preference: language, commit: commit)
                }
            }
            .padding(14)
            .readerPanelCard(colorScheme: colorScheme)
        }
    }

    private func audioPanel(commit: @escaping () -> Void, volume: AnyRangePreference<Double>? = nil, speed: AnyRangePreference<Double>? = nil) -> some View {
        VStack(spacing: 12) {
            if let volume { cleanStepperRow(title: NSLocalizedString("prefs_volume", comment: ""), preference: volume, commit: commit) }
            if let speed { cleanStepperRow(title: NSLocalizedString("prefs_speed", comment: ""), preference: speed, commit: commit) }
        }
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
    }

    // MARK: - Row Building Blocks

    private func panelSectionHeader(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(AppColors.secondaryText)
    }

    private func presetChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .selectableChipStyle(isSelected: isSelected, colorScheme: colorScheme, cornerRadius: 9, strokeWidth: 1.3)
        }
        .buttonStyle(.plain)
    }

    private func cleanToggleRow(title: String, preference: AnyPreference<Bool>, commit: @escaping () -> Void) -> some View {
        Toggle(title, isOn: preference.binding(onSet: commit))
            .font(.system(size: 14, weight: .medium))
            .tint(AppColors.actionFill)
            .opacity(preference.isEffective ? 1 : 0.5)
    }

    private func menuPickerRow<V: Hashable>(
        title: String,
        isEffective: Bool,
        selection: Binding<V>,
        items: [V],
        label: @escaping (V) -> String
    ) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isEffective ? AppColors.primaryText : AppColors.tertiaryText)
            Spacer()
            Picker("", selection: selection) {
                ForEach(items, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(AppColors.accentBlue)
        }
        .opacity(isEffective ? 1 : 0.5)
    }

    private func cleanPickerRow<V: Hashable>(
        title: String,
        preference: AnyEnumPreference<V>,
        commit: @escaping () -> Void,
        formatValue: @escaping (V) -> String
    ) -> some View {
        menuPickerRow(title: title, isEffective: preference.isEffective, selection: preference.binding(onSet: commit), items: preference.supportedValues, label: formatValue)
    }

    private func cleanStepperRow<V: Comparable>(title: String, preference: AnyRangePreference<V>, commit: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(preference.isEffective ? AppColors.primaryText : AppColors.tertiaryText)
                Text(preference.format(value: preference.value ?? preference.effectiveValue))
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AppColors.secondaryText)
            }
            Spacer()
            Stepper("", onIncrement: { preference.increment(); commit() }, onDecrement: { preference.decrement(); commit() })
                .labelsHidden()
        }
        .opacity(preference.isEffective ? 1 : 0.5)
    }

    private func cleanColorRow(title: String, preference: AnyPreference<ReadiumNavigator.Color>, commit: @escaping () -> Void) -> some View {
        ColorPicker(
            title,
            selection: Binding(
                get: { (preference.value ?? preference.effectiveValue).color },
                set: { preference.set(ReadiumNavigator.Color(color: $0)); commit() }
            ),
            supportsOpacity: false
        )
        .font(.system(size: 14, weight: .medium))
        .opacity(preference.isEffective ? 1 : 0.5)
    }

    private func cleanLanguageRow(title: String, preference: AnyPreference<Language?>, commit: @escaping () -> Void) -> some View {
        menuPickerRow(title: title, isEffective: preference.isEffective, selection: preference.binding(onSet: commit), items: languages) {
            $0?.localizedDescription() ?? NSLocalizedString("prefs_original", comment: "")
        }
    }

    private func previewFont(for family: FontFamily?) -> Font {
        switch family {
        case .songti: bookFonts.specimen(.songti, size: 17) ?? .custom("Songti SC", size: 17)
        case .pingFang: .custom("PingFang SC", size: 16)
        case .kaiti: bookFonts.specimen(.kaiti, size: 17) ?? .custom("Kaiti SC", size: 17)
        case .yuanti: bookFonts.specimen(.yuanti, size: 16) ?? .custom("Yuanti SC", size: 16)
        case .georgia: .custom("Georgia", size: 17)
        case .palatino: .custom("Palatino", size: 17)
        case .baskerville: .custom("Baskerville", size: 17)
        case .sansSerif: .system(size: 17, weight: .semibold, design: .default)
        case .iaWriterDuospace: .system(size: 17, weight: .semibold, design: .monospaced)
        case .accessibleDfA, .openDyslexic: .system(size: 17, weight: .semibold, design: .rounded)
        default: .system(size: 17, weight: .semibold, design: .serif)
        }
    }

    private func fontDisplayName(for family: FontFamily?) -> String {
        guard let family else { return NSLocalizedString("prefs_original", comment: "") }
        return switch family {
        case .songti: NSLocalizedString("prefs_font_songti", comment: "")
        case .pingFang: NSLocalizedString("prefs_font_pingfang", comment: "")
        case .kaiti: NSLocalizedString("prefs_font_kaiti", comment: "")
        case .yuanti: NSLocalizedString("prefs_font_yuanti", comment: "")
        case .sansSerif: NSLocalizedString("prefs_sans_serif", comment: "")
        case .iaWriterDuospace: "iA Writer"
        case .accessibleDfA: "Accessible"
        default: family.rawValue
        }
    }
}

private struct PageTurnAnimationPickerCard: View {
    let colorScheme: ColorScheme
    let scroll: AnyPreference<Bool>?
    let commit: () -> Void
    @AppStorage(PageTurnAnimationStyle.userDefaultsKey) private var selectedRaw = PageTurnAnimationStyle.defaultStyle.rawValue

    private var selected: PageTurnAnimationStyle {
        scroll?.effectiveValue == true ? .scroll : PageTurnAnimationStyle.savedPaginationStyle(selectedRaw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(NSLocalizedString("reader_prefs_page_turn_animation", comment: ""))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)

            HStack(spacing: 8) {
                ForEach(PageTurnAnimationStyle.allCases.filter { $0 != .scroll || scroll != nil }) { style in
                    let isSelected = selected == style
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if style != .scroll { selectedRaw = style.rawValue }
                        if let scroll, scroll.effectiveValue != (style == .scroll) {
                            scroll.set(style == .scroll)
                            commit()
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: style.systemImage).font(.system(size: 15, weight: .semibold))
                            Text(style.localizedTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.primaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .selectableChipStyle(isSelected: isSelected, colorScheme: colorScheme, cornerRadius: 11, strokeWidth: 1.5)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .disabled(scroll?.isEffective == false)
                }
            }
        }
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
    }
}

enum PDFPaperThemeStore {
    static let userDefaultsKey = "pagepilot_pdf_paper_preset"
    static let didChangeNotification = Notification.Name("PagePilot.pdfPaperPresetDidChange")

    static var storedPreset: ReaderPaperPreset? {
        UserDefaults.standard.string(forKey: userDefaultsKey)
            .flatMap(ReaderPaperPreset.init(rawValue:))
    }

    static func resolved(for systemStyle: UIUserInterfaceStyle) -> ReaderPaperPreset {
        storedPreset ?? (systemStyle == .dark ? .midnightInk : .morningPaper)
    }

    static var current: ReaderPaperPreset {
        get { storedPreset ?? .morningPaper }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: userDefaultsKey)
            NotificationCenter.default.post(name: didChangeNotification, object: newValue)
        }
    }

    static func selectAndSyncToEPUB(_ preset: ReaderPaperPreset) {
        current = preset
        Task {
            await syncPresetToSharedEPUB(preset)
        }
    }

    static func resetToSystem(syncToEPUB: Bool = false) {
        UserDefaults.standard.removeObject(forKey: userDefaultsKey)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
        if syncToEPUB {
            Task {
                await clearSharedEPUBTheme()
            }
        }
    }

    static func syncPresetToSharedEPUB(_ preset: ReaderPaperPreset) async {
        let store = UserDefaultsUserPreferencesStore<EPUBPreferences>()
        let sentinel = Book.Id(rawValue: 0)
        var prefs = (try? await store.preferences(for: sentinel)) ?? .empty
        preset.apply(to: &prefs)
        try? await store.savePreferences(prefs, of: sentinel)
    }

    static func clearSharedEPUBTheme() async {
        let store = UserDefaultsUserPreferencesStore<EPUBPreferences>()
        let sentinel = Book.Id(rawValue: 0)
        var prefs = (try? await store.preferences(for: sentinel)) ?? .empty
        prefs.theme = nil
        prefs.backgroundColor = nil
        prefs.textColor = nil
        try? await store.savePreferences(prefs, of: sentinel)
    }
}

private struct PDFPaperThemePickerCard: View {
    let colorScheme: ColorScheme
    @AppStorage(PDFPaperThemeStore.userDefaultsKey) private var selectedRaw = ""

    private var selected: ReaderPaperPreset {
        ReaderPaperPreset(rawValue: selectedRaw) ?? (colorScheme == .dark ? .midnightInk : .morningPaper)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(NSLocalizedString("reader_prefs_theme_section", comment: ""))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.secondaryText)

            HStack(spacing: 8) {
                ForEach(ReaderPaperPreset.allCases) { preset in
                    let isSelected = selected == preset
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        selectedRaw = preset.rawValue
                        PDFPaperThemeStore.selectAndSyncToEPUB(preset)
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(preset.swiftUIBackground)
                                    .frame(height: 30)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .stroke(SwiftUI.Color.primary.opacity(0.14), lineWidth: 0.75)
                                    )
                                Image(systemName: preset.iconName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(preset.swiftUITextColor)
                            }
                            Text(preset.localizedTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.primaryText)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                        .selectableChipStyle(isSelected: isSelected, colorScheme: colorScheme, cornerRadius: 11, strokeWidth: 1.5)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(14)
        .readerPanelCard(colorScheme: colorScheme)
    }
}

extension View {
    func readerPanelCard(colorScheme: ColorScheme, cornerRadius: CGFloat = 16, lightBorderOpacity: Double = 0.04) -> some View {
        background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(colorScheme == .dark ? SwiftUI.Color.white.opacity(0.06) : SwiftUI.Color.black.opacity(lightBorderOpacity), lineWidth: 1)
            )
    }

    fileprivate func selectableChipStyle(isSelected: Bool, colorScheme: ColorScheme, cornerRadius: CGFloat, strokeWidth: CGFloat) -> some View {
        background(
            isSelected
                ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.22 : 0.1)
                : SwiftUI.Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04),
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(isSelected ? AppColors.accentBlue : .clear, lineWidth: strokeWidth)
        )
    }
}

extension Preference {
    /// Creates a SwiftUI binding to modify the preference's value.
    func binding(onSet: @escaping () -> Void = {}) -> Binding<Value> {
        Binding(get: { value ?? effectiveValue }, set: { set($0); onSet() })
    }
}
