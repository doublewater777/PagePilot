//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import SwiftUI

struct TTSSettingsView: View {
    @StateObject private var model = TTSSettingsModel()

    var body: some View {
        List {
            if model.showPremiumPrompt {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").foregroundStyle(.yellow).font(.title3.weight(.semibold))
                            Text(meL10n("tts_premium_prompt_title")).font(.headline)
                        }
                        Text(meL10n("tts_premium_prompt_body")).font(.subheadline).foregroundStyle(.secondary)
                        Text(meL10n("tts_premium_prompt_steps")).font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                        Button { model.dismissPremiumPrompt() } label: {
                            Text(meL10n("tts_premium_prompt_dismiss")).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(.top, 4)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                NavigationLink { VoicePickerView(model: model) } label: {
                    HStack {
                        Text(meL10n("tts_settings_voice_label"))
                        Spacer()
                        Text(model.selectedVoiceDisplayName).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } header: { Text(meL10n("tts_settings_voice_section")) }
            footer: { Text(meL10n("tts_settings_voice_footer")) }

            Section(meL10n("tts_settings_speed_section")) {
                sliderRow(
                    titleKey: "tts_settings_rate",
                    valueText: model.rateDisplay,
                    value: $model.rate,
                    range: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate),
                    minIcon: "tortoise.fill",
                    maxIcon: "hare.fill",
                    onCommit: model.persistRate
                )
                sliderRow(
                    titleKey: "tts_settings_pitch",
                    valueText: model.pitchDisplay,
                    value: $model.pitch,
                    range: 0.5...2.0,
                    minIcon: "arrow.down",
                    maxIcon: "arrow.up",
                    onCommit: model.persistPitch
                )
                Button(role: .destructive, action: model.resetRateAndPitch) {
                    Label(meL10n("tts_settings_reset"), systemImage: "arrow.counterclockwise")
                }
            }

            Section {
                Button(action: model.togglePreview) {
                    HStack {
                        Image(systemName: model.isPreviewing ? "stop.fill" : "play.fill")
                        Text(meL10n(model.isPreviewing ? "tts_settings_preview_stop" : "tts_settings_preview"))
                        Spacer()
                    }
                }
                .foregroundStyle(model.isPreviewing ? Color.red : Color.accentColor)
            } footer: { Text(meL10n("tts_settings_preview_footer")) }
        }
        .meSettingsList()
        .navigationTitle(meL10n("tts_settings_title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.load() }
        .onDisappear { model.stopPreview() }
    }

    private func sliderRow(
        titleKey: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>,
        minIcon: String, maxIcon: String, onCommit: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(meL10n(titleKey)).font(.subheadline)
                Spacer()
                Text(valueText).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Image(systemName: minIcon).foregroundStyle(.secondary).font(.caption)
                Slider(value: value, in: range) { if !$0 { onCommit() } }
                Image(systemName: maxIcon).foregroundStyle(.secondary).font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Voice Picker

private struct VoicePickerView: View {
    @ObservedObject var model: TTSSettingsModel

    var body: some View {
        List {
            Section {
                voiceRow(title: meL10n("tts_default"), badge: nil, isSelected: model.selectedVoiceId == nil) {
                    model.selectVoice(nil)
                }
            } footer: { Text(meL10n("tts_settings_default_voice_footer")) }

            ForEach(model.voiceLanguages, id: \.self) { language in
                Section(language) {
                    ForEach(model.voices(for: language), id: \.identifier) { voice in
                        voiceRow(title: voice.name, badge: qualityBadge(voice.quality), isSelected: model.selectedVoiceId == voice.identifier) {
                            model.selectVoice(voice.identifier)
                        }
                    }
                }
            }
        }
        .meSettingsList(maxWidth: nil)
        .navigationTitle(meL10n("tts_settings_voice_section"))
        .navigationBarTitleDisplayMode(.inline)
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

    private func qualityBadge(_ quality: AVSpeechSynthesisVoiceQuality) -> String? {
        switch quality {
        case .premium: return meL10n("tts_quality_premium")
        case .enhanced: return meL10n("tts_quality_enhanced")
        default: return nil
        }
    }
}

// MARK: - Model

@MainActor
final class TTSSettingsModel: ObservableObject {
    @Published var rate: Double
    @Published var pitch: Double
    @Published private(set) var selectedVoiceId: String?
    @Published private(set) var isPreviewing = false
    @Published private(set) var showPremiumPrompt: Bool

    private var allVoices: [AVSpeechSynthesisVoice] = []
    private let synthesizer = AVSpeechSynthesizer()
    private let synthesizerDelegate = PreviewDelegate()

    init() {
        let prefs = TTSPreferences()
        rate = Double(prefs.rate)
        pitch = Double(prefs.pitch)
        selectedVoiceId = prefs.voiceId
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

    var selectedVoiceDisplayName: String {
        selectedVoiceId.flatMap { AVSpeechSynthesisVoice(identifier: $0) }?.name ?? meL10n("tts_default")
    }

    var rateDisplay: String {
        let minRate = Double(AVSpeechUtteranceMinimumSpeechRate)
        let maxRate = Double(AVSpeechUtteranceMaximumSpeechRate)
        return "\(Int(((rate - minRate) / (maxRate - minRate)) * 100))%"
    }

    var pitchDisplay: String { String(format: "%.2f×", pitch) }

    func persistRate() { var prefs = TTSPreferences(); prefs.rate = Float(rate) }
    func persistPitch() { var prefs = TTSPreferences(); prefs.pitch = Float(pitch) }

    func selectVoice(_ id: String?) {
        var prefs = TTSPreferences()
        prefs.voiceId = id
        selectedVoiceId = id
        showPremiumPrompt = Self.shouldShowPremiumPrompt(voiceId: id)
    }

    func resetRateAndPitch() {
        rate = Double(AVSpeechUtteranceDefaultSpeechRate)
        pitch = 1.0
        persistRate()
        persistPitch()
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

    func togglePreview() { isPreviewing ? stopPreview() : playPreview() }

    func playPreview() {
        stopPreview()
        let utterance = AVSpeechUtterance(string: meL10n("tts_settings_preview_text"))
        utterance.rate = Float(rate)
        utterance.pitchMultiplier = Float(pitch)
        if let id = selectedVoiceId, let voice = AVSpeechSynthesisVoice(identifier: id) { utterance.voice = voice }
        isPreviewing = true
        synthesizer.speak(utterance)
    }

    func stopPreview() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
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
