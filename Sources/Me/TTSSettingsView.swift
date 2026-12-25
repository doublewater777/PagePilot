//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import SwiftUI
import UIKit

struct TTSSettingsView: View {
    var onConfigChanged: (() -> Void)? = nil

    @StateObject private var model = TTSSettingsModel()
    @State private var revealAPIKey = false
    @State private var showVoicePicker = false
    @Environment(\.colorScheme) private var colorScheme

    private static let quickSpeeds: [Double] = [0.8, 1.0, 1.2, 1.5, 1.8]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                editorialHeader
                engineSelectorRow

                if model.engineMode == .customAPI {
                    customAPICard
                } else {
                    systemVoiceCard
                }

                playbackAndPreviewCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(AppColors.paper.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showVoicePicker) {
            VoicePickerView(model: model, onSelect: { onConfigChanged?() })
        }
        .onAppear { model.load() }
        .onDisappear { model.stopPreview() }
        .onChange(of: model.engineMode) { _, _ in onConfigChanged?() }
    }

    // MARK: - Editorial Header

    private var editorialHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(meL10n("tts_settings_title"))
                .font(.system(size: 28, weight: .bold, design: .serif))
                .foregroundStyle(AppColors.primaryText)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Circle()
                    .fill(model.isEngineReady ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(model.statusBadgeText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
            )
        }
        .padding(.top, 4)
    }

    // MARK: - Engine Selector Cards

    private var engineSelectorRow: some View {
        HStack(spacing: 12) {
            engineCard(
                mode: .system,
                icon: "waveform",
                title: meL10n("tts_engine_system_title"),
                subtitle: meL10n("tts_engine_system_subtitle")
            )
            engineCard(
                mode: .customAPI,
                icon: "sparkles",
                title: meL10n("tts_engine_custom_title"),
                subtitle: meL10n("tts_engine_custom_subtitle")
            )
        }
    }

    private func engineCard(mode: TTSEngineMode, icon: String, title: String, subtitle: String) -> some View {
        let isSelected = model.engineMode == mode
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeInOut(duration: 0.2)) {
                model.setEngineMode(mode)
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isSelected ? AppColors.accentBlue : AppColors.secondaryText)
                        .frame(width: 28, height: 28, alignment: .leading)

                    Spacer()

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(AppColors.accentBlue)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        isSelected
                            ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.16 : 0.07)
                            : AppColors.cardBackground
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        isSelected
                            ? AppColors.accentBlue
                            : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)),
                        lineWidth: isSelected ? 1.6 : 0.75
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.04),
                radius: 10,
                y: 4
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Cloud AI Voice Card (Zero Manual URL / Model Setup)

    private var customAPICard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(meL10n("tts_provider_section_header"))
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(AppColors.secondaryText)
                .textCase(.uppercase)

            // 2-column built-in provider grid (8 major CN + global providers)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(CustomTTSProviderPreset.allCases) { preset in
                    let active = model.customPreset == preset
                    let configured = CustomTTSKeychain.hasAPIKey(for: preset)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        model.applyPreset(preset)
                        onConfigChanged?()
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(preset.displayName)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(active ? AppColors.accentBlue : AppColors.primaryText)
                                        .lineLimit(1)
                                    if configured {
                                        Circle()
                                            .fill(Color.green)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                                Text(preset.shortTagline)
                                    .font(.system(size: 11))
                                    .foregroundStyle(AppColors.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(AppColors.accentBlue)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(
                                    active
                                        ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.16 : 0.08)
                                        : (colorScheme == .dark ? Color.white.opacity(0.05) : AppColors.paper)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(
                                    active ? AppColors.accentBlue : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)),
                                    lineWidth: active ? 1.4 : 0.75
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 0) {
                // Curated Voice Picker (human-friendly names only)
                HStack(spacing: 10) {
                    Text(meL10n("tts_custom_voice"))
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 8)

                    Menu {
                        ForEach(model.customPreset.curatedVoices) { voice in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                model.customVoice = voice.id
                                model.persistCustomConfig()
                                onConfigChanged?()
                            } label: {
                                HStack {
                                    Text(voice.label)
                                    if model.customVoice == voice.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(model.customPreset.voiceDisplayName(for: model.customVoice))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppColors.primaryText)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppColors.accentBlue)
                        }
                    }
                }
                .padding(.vertical, 11)

                Divider().padding(.vertical, 2)

                if model.customPreset.needsAzureRegion {
                    HStack(spacing: 10) {
                        Text(meL10n("tts_azure_region"))
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(CustomTTSProviderPreset.azureRegions, id: \.id) { region in
                                Button {
                                    model.azureRegion = region.id
                                    model.persistCustomConfig()
                                    onConfigChanged?()
                                } label: {
                                    HStack {
                                        Text(region.label)
                                        if model.azureRegion == region.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(CustomTTSProviderPreset.azureRegions.first(where: { $0.id == model.azureRegion })?.label ?? model.azureRegion)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppColors.primaryText)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppColors.accentBlue)
                            }
                        }
                    }
                    .padding(.vertical, 11)
                    Divider().padding(.vertical, 2)
                }

                if model.customPreset.needsVolcAppID {
                    HStack(spacing: 10) {
                        Text("App ID")
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                            .frame(minWidth: 74, alignment: .leading)
                        TextField("Volcengine App ID", text: $model.volcAppID)
                            .font(.subheadline.monospaced())
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: model.volcAppID) { _, _ in
                                model.persistCustomConfig()
                                onConfigChanged?()
                            }
                    }
                    .padding(.vertical, 10)
                    Divider().padding(.vertical, 2)
                }

                apiKeyRow
            }

            HStack {
                Link(destination: model.customPreset.consoleURL) {
                    Label(
                        String(format: meL10n("tts_provider_get_key_format"), model.customPreset.displayName),
                        systemImage: "arrow.up.right.square"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.accentBlue)
                }
                Spacer()
            }

            Text(meL10n("tts_custom_api_footer"))
                .font(.caption)
                .foregroundStyle(AppColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .ttsSurfaceCard(colorScheme: colorScheme)
    }

    private func apiTextRow(
        label: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppColors.secondaryText)
                .frame(minWidth: 74, alignment: .leading)
            TextField(placeholder, text: text)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(keyboard)
                .onChange(of: text.wrappedValue) { _, _ in
                    model.persistCustomConfig()
                    onConfigChanged?()
                }
        }
        .padding(.vertical, 10)
    }

    private var apiKeyRow: some View {
        HStack(spacing: 10) {
            Text(meL10n("tts_custom_api_key"))
                .font(.subheadline)
                .foregroundStyle(AppColors.secondaryText)
                .frame(minWidth: 74, alignment: .leading)

            Group {
                if revealAPIKey {
                    TextField(meL10n("tts_custom_api_key_placeholder"), text: $model.customAPIKey)
                } else {
                    SecureField(meL10n("tts_custom_api_key_placeholder"), text: $model.customAPIKey)
                }
            }
            .font(.subheadline.monospaced())
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: model.customAPIKey) { _, _ in
                model.persistCustomConfig()
                onConfigChanged?()
            }

            Button {
                revealAPIKey.toggle()
            } label: {
                Image(systemName: revealAPIKey ? "eye.slash" : "eye")
                    .font(.system(size: 14))
                    .foregroundStyle(AppColors.secondaryText)
            }
            .buttonStyle(.plain)

            Button {
                if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                    model.customAPIKey = pasted
                    model.persistCustomConfig()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onConfigChanged?()
                }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 14))
                    .foregroundStyle(AppColors.accentBlue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(meL10n("tts_custom_paste_key")))
        }
        .padding(.vertical, 10)
    }

    private func apiSuggestionRow(
        label: String,
        placeholder: String,
        text: Binding<String>,
        suggestions: [String]
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppColors.secondaryText)
                .frame(minWidth: 74, alignment: .leading)

            TextField(placeholder, text: text)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: text.wrappedValue) { _, _ in
                    model.persistCustomConfig()
                    onConfigChanged?()
                }

            if !suggestions.isEmpty {
                Menu {
                    ForEach(suggestions, id: \.self) { option in
                        Button {
                            text.wrappedValue = option
                            model.persistCustomConfig()
                            onConfigChanged?()
                        } label: {
                            HStack {
                                Text(option)
                                if text.wrappedValue == option {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppColors.secondaryText)
                        .padding(5)
                        .background(
                            Circle().fill(colorScheme == .dark ? Color.white.opacity(0.08) : AppColors.paper)
                        )
                }
            }
        }
        .padding(.vertical, 10)
    }

    // MARK: - System Voice Card

    private var systemVoiceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(meL10n("tts_settings_voice_section"))
                .font(.system(size: 11.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(AppColors.secondaryText)
                .textCase(.uppercase)

            Button {
                showVoicePicker = true
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(meL10n("tts_settings_voice_label"))
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                        Text(model.selectedVoiceDisplayName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let badge = model.selectedVoiceQualityBadge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppColors.accentBlue.opacity(0.14), in: Capsule())
                            .foregroundStyle(AppColors.accentBlue)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppColors.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if model.showPremiumPrompt {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.orange)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(meL10n("tts_premium_prompt_title"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(meL10n("tts_premium_prompt_steps"))
                            .font(.caption2)
                            .foregroundStyle(AppColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button {
                        withAnimation { model.dismissPremiumPrompt() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppColors.secondaryText)
                            .padding(5)
                    }
                    .buttonStyle(.plain)
                }
                .padding(11)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.06) : AppColors.paper)
                )
            }
        }
        .padding(16)
        .ttsSurfaceCard(colorScheme: colorScheme)
    }

    // MARK: - Playback & Editorial Preview Card

    private var playbackAndPreviewCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(meL10n("tts_settings_rate"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppColors.primaryText)
                    Spacer()
                    Text(model.activeSpeedDisplay)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppColors.accentBlue)
                }

                if model.engineMode == .customAPI {
                    Slider(value: $model.customSpeed, in: 0.5...2.0, step: 0.05) { editing in
                        if !editing {
                            model.persistCustomConfig()
                            onConfigChanged?()
                        }
                    }
                    .tint(AppColors.accentBlue)
                } else {
                    Slider(
                        value: $model.rate,
                        in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate)
                    ) { editing in
                        if !editing {
                            model.persistRate()
                            onConfigChanged?()
                        }
                    }
                    .tint(AppColors.accentBlue)
                }

                HStack(spacing: 6) {
                    ForEach(Self.quickSpeeds, id: \.self) { speed in
                        let active = model.isQuickSpeedSelected(speed)
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            model.applyQuickSpeed(speed)
                            onConfigChanged?()
                        } label: {
                            Text(String(format: "%.1f×", speed))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(active ? .white : AppColors.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(
                                            active
                                                ? AppColors.accentBlue
                                                : (colorScheme == .dark ? Color.white.opacity(0.07) : AppColors.paper)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if model.engineMode == .system {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(meL10n("tts_settings_pitch"))
                            .font(.subheadline)
                            .foregroundStyle(AppColors.secondaryText)
                        Spacer()
                        Text(model.pitchDisplay)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    Slider(value: $model.pitch, in: 0.5...2.0) { editing in
                        if !editing {
                            model.persistPitch()
                            onConfigChanged?()
                        }
                    }
                    .tint(AppColors.accentBlue)
                }
            }

            // Editorial Quote Preview Strip
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("“\(meL10n("tts_settings_preview_text"))”")
                        .font(.system(size: 14.5, design: .serif))
                        .italic()
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(
                        model.isLoadingPreview
                            ? meL10n("tts_preview_loading")
                            : meL10n(model.isPreviewing ? "tts_settings_preview_stop" : "tts_preview_tap_hint")
                    )
                    .font(.caption)
                    .foregroundStyle(AppColors.secondaryText)
                }

                Spacer(minLength: 4)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.togglePreview()
                } label: {
                    ZStack {
                        Circle()
                            .fill(model.isPreviewing ? Color.red : AppColors.accentBlue)
                            .frame(width: 46, height: 46)
                            .shadow(
                                color: (model.isPreviewing ? Color.red : AppColors.accentBlue).opacity(0.28),
                                radius: 8,
                                y: 3
                            )
                        if model.isLoadingPreview {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                        } else {
                            Image(systemName: model.isPreviewing ? "stop.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: model.isPreviewing ? 0 : 1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.isLoadingPreview)
                .accessibilityLabel(Text(meL10n(model.isPreviewing ? "tts_settings_preview_stop" : "tts_settings_preview")))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.06) : AppColors.paper)
            )

            if let error = model.previewError, !error.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .ttsSurfaceCard(colorScheme: colorScheme)
    }
}

private extension View {
    func ttsSurfaceCard(colorScheme: ColorScheme) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(colorScheme == .dark ? AppColors.cardBackground : Color(red: 1.0, green: 0.992, blue: 0.976))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        colorScheme == .dark ? Color.white.opacity(0.08) : Color(red: 0.31, green: 0.24, blue: 0.16).opacity(0.07),
                        lineWidth: 0.75
                    )
            )
            .shadow(
                color: Color(red: 0.24, green: 0.16, blue: 0.07).opacity(colorScheme == .dark ? 0.24 : 0.045),
                radius: 14,
                y: 4
            )
    }
}

// MARK: - System Voice Picker

private struct VoicePickerView: View {
    @ObservedObject var model: TTSSettingsModel
    var onSelect: (() -> Void)? = nil
    @State private var query = ""

    private var filteredLanguages: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return model.voiceLanguages }
        return model.voiceLanguages.filter { lang in
            lang.localizedStandardContains(q)
                || model.voices(for: lang).contains { $0.name.localizedStandardContains(q) }
        }
    }

    var body: some View {
        List {
            Section {
                voiceRow(title: meL10n("tts_default"), badge: nil, isSelected: model.selectedVoiceId == nil) {
                    model.selectVoice(nil)
                    onSelect?()
                }
            } footer: { Text(meL10n("tts_settings_default_voice_footer")) }

            ForEach(filteredLanguages, id: \.self) { language in
                let voices = filteredVoices(for: language)
                if !voices.isEmpty {
                    Section(language) {
                        ForEach(voices, id: \.identifier) { voice in
                            voiceRow(
                                title: voice.name,
                                badge: model.qualityBadge(voice.quality),
                                isSelected: model.selectedVoiceId == voice.identifier
                            ) {
                                model.selectVoice(voice.identifier)
                                onSelect?()
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query)
        .meSettingsList(maxWidth: nil)
        .navigationTitle(meL10n("tts_settings_voice_section"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func filteredVoices(for language: String) -> [AVSpeechSynthesisVoice] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = model.voices(for: language)
        guard !q.isEmpty, !language.localizedStandardContains(q) else { return list }
        return list.filter { $0.name.localizedStandardContains(q) }
    }

    private func voiceRow(title: String, badge: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(.tint).font(.system(size: 16, weight: .semibold))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Model

@MainActor
final class TTSSettingsModel: ObservableObject {
    @Published var engineMode: TTSEngineMode
    @Published var rate: Double
    @Published var pitch: Double
    @Published var customPreset: CustomTTSProviderPreset
    @Published var customEndpoint: String
    @Published var customModel: String
    @Published var customVoice: String
    @Published var customSpeed: Double
    @Published var customAPIKey: String
    @Published var azureRegion: String
    @Published var volcAppID: String

    @Published private(set) var selectedVoiceId: String?
    @Published private(set) var isPreviewing = false
    @Published private(set) var isLoadingPreview = false
    @Published private(set) var previewError: String?
    @Published private(set) var showPremiumPrompt: Bool

    private var allVoices: [AVSpeechSynthesisVoice] = []
    private let synthesizer = AVSpeechSynthesizer()
    private let synthesizerDelegate = PreviewDelegate()
    private let customPlayer = CustomTTSAudioPlayer()
    private var previewTask: Task<Void, Never>?

    init() {
        let prefs = TTSPreferences()
        engineMode = prefs.engineMode
        rate = Double(prefs.rate)
        pitch = Double(prefs.pitch)
        selectedVoiceId = prefs.voiceId
        customPreset = prefs.customPreset
        customEndpoint = prefs.customEndpoint
        customModel = prefs.customModel
        customVoice = prefs.customVoice
        customSpeed = prefs.customSpeed
        customAPIKey = prefs.customAPIKey
        azureRegion = prefs.azureRegion
        volcAppID = prefs.volcAppID
        showPremiumPrompt = Self.shouldShowPremiumPrompt(voiceId: prefs.voiceId)
        synthesizer.delegate = synthesizerDelegate
        synthesizerDelegate.onFinish = { [weak self] in
            Task { @MainActor in self?.isPreviewing = false }
        }
    }

    func load() {
        guard allVoices.isEmpty else { return }
        allVoices = AVSpeechSynthesisVoice.speechVoices().sorted {
            let (l, r) = (displayLanguage(for: $0), displayLanguage(for: $1))
            return l != r ? l < r : $0.name < $1.name
        }
    }

    var voiceLanguages: [String] { Array(Set(allVoices.map(displayLanguage))).sorted() }
    func voices(for language: String) -> [AVSpeechSynthesisVoice] { allVoices.filter { displayLanguage(for: $0) == language } }

    var currentCustomConfig: CustomTTSConfiguration {
        CustomTTSConfiguration(
            preset: customPreset,
            endpoint: customEndpoint,
            model: customModel,
            voice: customVoice,
            speed: customSpeed,
            apiKey: customAPIKey,
            azureRegion: azureRegion,
            volcAppID: volcAppID
        )
    }

    var isEngineReady: Bool {
        engineMode == .system || currentCustomConfig.isReady
    }

    var statusBadgeText: String {
        switch engineMode {
        case .system:
            return meL10n("tts_status_system_ready")
        case .customAPI:
            return currentCustomConfig.isReady
                ? meL10n("tts_status_custom_ready")
                : meL10n("tts_status_custom_setup")
        }
    }

    var selectedVoiceDisplayName: String {
        selectedVoiceId.flatMap { AVSpeechSynthesisVoice(identifier: $0) }?.name ?? meL10n("tts_default")
    }

    var selectedVoiceQualityBadge: String? {
        guard let id = selectedVoiceId, let voice = AVSpeechSynthesisVoice(identifier: id) else { return nil }
        return qualityBadge(voice.quality)
    }

    func qualityBadge(_ quality: AVSpeechSynthesisVoiceQuality) -> String? {
        switch quality {
        case .premium: return meL10n("tts_quality_premium")
        case .enhanced: return meL10n("tts_quality_enhanced")
        default: return nil
        }
    }

    var activeSpeedDisplay: String {
        if engineMode == .customAPI {
            return String(format: "%.2f×", customSpeed)
        }
        let ratio = rate / Double(AVSpeechUtteranceDefaultSpeechRate)
        return String(format: "%.1f×", max(0.5, min(2.0, ratio)))
    }

    var pitchDisplay: String { String(format: "%.2f×", pitch) }

    func isQuickSpeedSelected(_ speed: Double) -> Bool {
        if engineMode == .customAPI {
            return abs(customSpeed - speed) < 0.06
        }
        let targetRate = Self.systemRate(forMultiplier: speed)
        return abs(rate - Double(targetRate)) < 0.03
    }

    func applyQuickSpeed(_ speed: Double) {
        customSpeed = speed
        rate = Double(Self.systemRate(forMultiplier: speed))
        persistCustomConfig()
        persistRate()
    }

    static func systemRate(forMultiplier multiplier: Double) -> Float {
        let base = AVSpeechUtteranceDefaultSpeechRate
        let mapped: Float
        switch multiplier {
        case ..<0.9: mapped = base * 0.82
        case ..<1.1: mapped = base
        case ..<1.35: mapped = base * 1.15
        case ..<1.65: mapped = base * 1.30
        default: mapped = base * 1.45
        }
        return min(max(mapped, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    func setEngineMode(_ mode: TTSEngineMode) {
        stopPreview()
        previewError = nil
        engineMode = mode
        var prefs = TTSPreferences()
        prefs.engineMode = mode
    }

    func applyPreset(_ preset: CustomTTSProviderPreset) {
        let prefs = TTSPreferences()
        customPreset = preset
        customEndpoint = preset.defaultEndpoint
        customModel = preset.defaultModel
        customVoice = prefs.savedVoice(for: preset)
        customAPIKey = CustomTTSKeychain.loadAPIKey(for: preset)
        previewError = nil
        persistCustomConfig()
    }

    func persistCustomConfig() {
        var prefs = TTSPreferences()
        prefs.customConfig = currentCustomConfig
    }

    func persistRate() { var prefs = TTSPreferences(); prefs.rate = Float(rate) }
    func persistPitch() { var prefs = TTSPreferences(); prefs.pitch = Float(pitch) }

    func selectVoice(_ id: String?) {
        var prefs = TTSPreferences()
        prefs.voiceId = id
        selectedVoiceId = id
        showPremiumPrompt = Self.shouldShowPremiumPrompt(voiceId: id)
    }

    func dismissPremiumPrompt() {
        UserDefaults.standard.set(true, forKey: "tts_premium_prompt_dismissed")
        showPremiumPrompt = false
    }

    private static func shouldShowPremiumPrompt(voiceId: String?) -> Bool {
        guard !UserDefaults.standard.bool(forKey: "tts_premium_prompt_dismissed") else { return false }
        let voice = voiceId.flatMap { AVSpeechSynthesisVoice(identifier: $0) }
            ?? AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier)
        guard let voice else { return false }
        return voice.quality != .premium && voice.quality != .enhanced
    }

    func togglePreview() {
        if isPreviewing || isLoadingPreview {
            stopPreview()
        } else {
            playPreview()
        }
    }

    func playPreview() {
        stopPreview()
        previewError = nil
        AVAudioSession.activateSpokenAudio()

        if engineMode == .customAPI {
            persistCustomConfig()
            let config = currentCustomConfig
            let sampleText = meL10n("tts_settings_preview_text")
            isLoadingPreview = true
            previewTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let data = try await CustomAPITTSClient.synthesize(text: sampleText, config: config)
                    if Task.isCancelled { return }
                    self.isLoadingPreview = false
                    self.isPreviewing = true
                    try await self.customPlayer.play(data: data)
                    self.isPreviewing = false
                } catch is CancellationError {
                    self.isLoadingPreview = false
                    self.isPreviewing = false
                } catch {
                    self.isLoadingPreview = false
                    self.isPreviewing = false
                    self.previewError = error.localizedDescription
                }
            }
            return
        }

        let utterance = AVSpeechUtterance(string: meL10n("tts_settings_preview_text"))
        utterance.rate = Float(rate)
        utterance.pitchMultiplier = Float(pitch)
        if let id = selectedVoiceId, let voice = AVSpeechSynthesisVoice(identifier: id) { utterance.voice = voice }
        isPreviewing = true
        synthesizer.speak(utterance)
    }

    func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        customPlayer.stop()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        isLoadingPreview = false
        isPreviewing = false
    }

    private func displayLanguage(for voice: AVSpeechSynthesisVoice) -> String {
        Locale.current.localizedString(forLanguageCode: voice.language) ?? voice.language
    }
}

private final class PreviewDelegate: NSObject, AVSpeechSynthesizerDelegate {
    var onFinish: (() -> Void)?
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { onFinish?() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { onFinish?() }
}
