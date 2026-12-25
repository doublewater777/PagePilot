//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import AVKit
import Foundation
import ReadiumNavigator
import SwiftUI
import UIKit

private typealias Config = PublicationSpeechSynthesizer.Configuration

struct TTSSpeedPreset: Identifiable, Equatable {
    let id: Int
    let label: String
    let rate: Float
    let multiplier: Double

    static let all: [TTSSpeedPreset] = [
        .init(id: 0, label: "0.8×", rate: max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 0.8), multiplier: 0.8),
        .init(id: 1, label: "1.0×", rate: AVSpeechUtteranceDefaultSpeechRate, multiplier: 1.0),
        .init(id: 2, label: "1.2×", rate: min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.15), multiplier: 1.2),
        .init(id: 3, label: "1.5×", rate: min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.3), multiplier: 1.5),
        .init(id: 4, label: "1.8×", rate: min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.45), multiplier: 1.8),
    ]

    static func currentIndexFromPreferences() -> Int {
        let prefs = TTSPreferences()
        if prefs.engineMode == .customAPI {
            return all.enumerated().min { abs($0.element.multiplier - prefs.customSpeed) < abs($1.element.multiplier - prefs.customSpeed) }?.offset ?? 1
        }
        return all.enumerated().min { abs($0.element.rate - prefs.rate) < abs($1.element.rate - prefs.rate) }?.offset ?? 1
    }
}

struct TTSControls: View {
    @ObservedObject var viewModel: TTSViewModel
    @State private var showSettings = false
    @State private var showListeningPlayer = false
    @State private var pendingOpenSettings = false
    @State private var speedPresetIndex: Int = TTSSpeedPreset.currentIndexFromPreferences()
    @Environment(\.colorScheme) private var colorScheme

    private var currentPreset: TTSSpeedPreset {
        TTSSpeedPreset.all[min(max(speedPresetIndex, 0), TTSSpeedPreset.all.count - 1)]
    }

    var body: some View {
        VStack(spacing: 8) {
            if let err = viewModel.errorMessage, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(NSLocalizedString("tts_error_open_settings", comment: "")) {
                        showSettings = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppColors.accentBlue)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: 420)
                .background(colorScheme == .dark ? .thickMaterial : .ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(SwiftUI.Color.orange.opacity(0.28), lineWidth: 0.75))
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(TTSSpeedPreset.all) { preset in
                        Button {
                            selectSpeed(index: preset.id)
                        } label: {
                            HStack {
                                Text(preset.label)
                                if preset.id == speedPresetIndex {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(currentPreset.label)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(AppColors.accentBlue)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                }
                .layoutPriority(1)
                .accessibilityLabel(String(format: NSLocalizedString("tts_speed_a11y", comment: ""), currentPreset.label))

                Spacer(minLength: 2)
                transportButton(icon: "backward.end.fill", action: viewModel.previous)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.pauseOrResume()
                } label: {
                    Image(systemName: viewModel.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: viewModel.state.isPlaying ? 0 : 1.5)
                        .frame(width: 42, height: 42)
                        .background(AppColors.accentGradient, in: Circle())
                        .shadow(color: AppColors.accentBlue.opacity(0.28), radius: 8, y: 3)
                }
                .buttonStyle(.plain)

                transportButton(icon: "forward.end.fill", action: viewModel.next)
                Spacer(minLength: 2)

                secondaryCircleButton(icon: "headphones", size: 14, weight: .semibold, haptic: true) { showListeningPlayer = true }
                    .sheet(isPresented: $showListeningPlayer, onDismiss: {
                        if pendingOpenSettings {
                            pendingOpenSettings = false
                            showSettings = true
                        }
                    }) {
                        TTSListeningSheet(
                            viewModel: viewModel,
                            speedPresetIndex: $speedPresetIndex,
                            onSelectSpeed: selectSpeed(index:),
                            onOpenSettings: {
                                pendingOpenSettings = true
                                showListeningPlayer = false
                            }
                        )
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                    }

                secondaryCircleButton(icon: "slider.horizontal.3", size: 14, weight: .semibold, haptic: false) { showSettings.toggle() }
                    .sheet(isPresented: $showSettings, onDismiss: {
                        speedPresetIndex = TTSSpeedPreset.currentIndexFromPreferences()
                    }) {
                        TTSSettings(viewModel: viewModel)
                            .presentationDetents([.large])
                            .presentationDragIndicator(.visible)
                    }

                secondaryCircleButton(icon: "xmark", size: 12.5, weight: .bold, haptic: true, action: viewModel.stop)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: 420)
            .modifier(TTSFloatingCapsuleStyle(colorScheme: colorScheme))
        }
    }

    private func transportButton(icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func secondaryCircleButton(icon: String, size: CGFloat, weight: Font.Weight, haptic: Bool, action: @escaping () -> Void) -> some View {
        Button {
            if haptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(SwiftUI.Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func selectSpeed(index: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let clamped = min(max(index, 0), TTSSpeedPreset.all.count - 1)
        speedPresetIndex = clamped
        let preset = TTSSpeedPreset.all[clamped]
        var prefs = TTSPreferences()
        prefs.rate = preset.rate
        prefs.customSpeed = preset.multiplier
    }
}

private struct TTSFloatingCapsuleStyle: ViewModifier {
    let colorScheme: ColorScheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(colorScheme == .dark ? .thickMaterial : .ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(colorScheme == .dark ? SwiftUI.Color.white.opacity(0.12) : SwiftUI.Color.black.opacity(0.08), lineWidth: 0.75))
                .shadow(color: SwiftUI.Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 18, y: 8)
        }
    }
}

struct TTSSettings: View {
    @ObservedObject var viewModel: TTSViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TTSSettingsView {
                viewModel.reloadPreferences()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } }
            }
        }
    }
}

/// Apple-Music-style Lyrics Listening Player with 1-tap toggle to Warm Cover-Aura Studio.
struct TTSListeningSheet: View {
    @ObservedObject var viewModel: TTSViewModel
    @Binding var speedPresetIndex: Int
    let onSelectSpeed: (Int) -> Void
    let onOpenSettings: () -> Void

    @State private var showLyricsStage = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var currentPreset: TTSSpeedPreset {
        TTSSpeedPreset.all[min(max(speedPresetIndex, 0), TTSSpeedPreset.all.count - 1)]
    }

    private var activeVoiceLabel: String {
        let prefs = TTSPreferences()
        if prefs.engineMode == .customAPI {
            let voice = prefs.customVoice.isEmpty ? prefs.customPreset.defaultVoice : prefs.customVoice
            let shortVoice = voice.split(separator: "/").last.map(String.init) ?? voice
            return "\(prefs.customPreset.displayName) · \(shortVoice)"
        }
        return prefs.voiceId.flatMap { AVSpeechSynthesisVoice(identifier: $0)?.name }
            ?? NSLocalizedString("tts_engine_system_title", comment: "")
    }

    private var displayAuthor: String? {
        let trimmed = viewModel.bookAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if lowered == "unknown" || lowered == "未知" || lowered == "unknown author" {
            return nil
        }
        return trimmed
    }

    private var topContextTitle: String {
        if !viewModel.currentChapterTitle.isEmpty {
            return viewModel.currentChapterTitle
        }
        return NSLocalizedString("tts_listening_mode_title", comment: "")
    }

    private var progressPercentText: String {
        "\(Int((viewModel.readingProgression * 100).rounded()))%"
    }

    private var warmChipFill: SwiftUI.Color {
        colorScheme == .dark
            ? SwiftUI.Color.white.opacity(0.09)
            : SwiftUI.Color(red: 0.35, green: 0.27, blue: 0.17).opacity(0.08)
    }

    var body: some View {
        ZStack(alignment: .top) {
            AppColors.paper.ignoresSafeArea()

            // Subtle warm cover-sampled radial ambient glow
            coverAuraBackdrop

            VStack(spacing: 0) {
                if showLyricsStage {
                    lyricsTopHeader
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, 10)

                    lyricsScrollStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 18) {
                            // Quiet top header: chapter context + close button
                            ZStack {
                                Text(topContextTitle)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(AppColors.secondaryText)
                                    .lineLimit(1)
                                    .padding(.horizontal, 52)

                                HStack {
                                    Spacer()
                                    SheetCloseButton { dismiss() }
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 14)

                            coverHeroView
                                .padding(.top, 4)

                            VStack(spacing: 4) {
                                Text(viewModel.bookTitle)
                                    .font(.system(size: 22, weight: .bold, design: .serif))
                                    .foregroundStyle(AppColors.primaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                if let author = displayAuthor {
                                    Text(author)
                                        .font(.subheadline)
                                        .foregroundStyle(AppColors.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 28)

                            VStack(spacing: 10) {
                                voiceBadgeButton
                                Text(
                                    viewModel.currentSentenceText.isEmpty
                                        ? NSLocalizedString("tts_listening_preparing", comment: "")
                                        : viewModel.currentSentenceText
                                )
                                .font(.system(size: 18, design: .serif))
                                .lineSpacing(6)
                                .foregroundStyle(AppColors.primaryText)
                                .multilineTextAlignment(.leading)
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                                .padding(.horizontal, 26)
                            }
                        }
                        .padding(.bottom, 10)
                    }
                }

                // Actionable Error Recovery Card (never leaves the user stuck)
                if let err = viewModel.errorMessage, !err.isEmpty {
                    errorRecoveryCard(message: err)
                        .padding(.bottom, 10)
                }

                // Anchored Bottom Control Deck (Progress Bar + Transport + 5-item Utility Bar)
                bottomControlDeck
            }
        }
    }

    private var voiceBadgeButton: some View {
        Button(action: onOpenSettings) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(viewModel.state.isPlaying ? AppColors.accentBlue : AppColors.secondaryText)
                Text(activeVoiceLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background(warmChipFill, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var lyricsTopHeader: some View {
        HStack(spacing: 14) {
            Button {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    showLyricsStage = false
                }
            } label: {
                Group {
                    if let cover = viewModel.coverImage {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: SwiftUI.Color(red: 0.28, green: 0.20, blue: 0.10).opacity(colorScheme == .dark ? 0.45 : 0.20), radius: 8, y: 4)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppColors.accentGradient)
                            .frame(width: 48, height: 66)
                            .overlay {
                                Image(systemName: "headphones")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                    }
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.bookTitle)
                    .font(.system(size: 18, weight: .bold, design: .serif))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(1)
                Button(action: onOpenSettings) {
                    HStack(spacing: 5) {
                        if !viewModel.currentChapterTitle.isEmpty {
                            Text(viewModel.currentChapterTitle)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text(activeVoiceLabel)
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.secondaryText)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)
            SheetCloseButton { dismiss() }
        }
    }

    private var lyricsScrollStage: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 22) {
                    Spacer().frame(height: 36)

                    if viewModel.chapterLyrics.isEmpty {
                        Text(
                            viewModel.currentSentenceText.isEmpty
                                ? NSLocalizedString("tts_listening_preparing", comment: "")
                                : viewModel.currentSentenceText
                        )
                        .font(.system(size: 22, weight: .semibold, design: .serif))
                        .lineSpacing(8)
                        .foregroundStyle(AppColors.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(viewModel.chapterLyrics) { line in
                            let isActive = line.id == viewModel.activeLyricIndex
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.jumpToLyric(line)
                            } label: {
                                lyricLineText(line: line, isActive: isActive)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(line.id)
                            .scaleEffect(isActive ? 1.0 : 0.985, anchor: .leading)
                            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: viewModel.activeLyricIndex)
                        }
                    }

                    Spacer().frame(height: 72)
                }
                .padding(.horizontal, 26)
            }
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 34)
                    SwiftUI.Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 44)
                }
            )
            .onAppear {
                if let active = viewModel.activeLyricIndex {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.spring(response: 0.48, dampingFraction: 0.88)) {
                            proxy.scrollTo(active, anchor: .center)
                        }
                    }
                }
            }
            .onChange(of: viewModel.activeLyricIndex) { _, newIndex in
                guard let newIndex else { return }
                withAnimation(.spring(response: 0.48, dampingFraction: 0.88)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func lyricLineText(line: TTSLyricLine, isActive: Bool) -> some View {
        let baseFont: Font = isActive
            ? .system(size: 21.5, weight: .semibold, design: .serif)
            : .system(size: 19, weight: .regular, design: .serif)

        if isActive,
           let spoken = Optional(viewModel.currentSentenceText.trimmingCharacters(in: .whitespacesAndNewlines)),
           !spoken.isEmpty,
           spoken.count < line.text.count,
           let range = line.text.range(of: spoken) {
            let attr: AttributedString = {
                var a = AttributedString(line.text)
                a.foregroundColor = AppColors.primaryText.opacity(0.45)
                if let attrRange = Range(range, in: a) {
                    a[attrRange].foregroundColor = AppColors.primaryText
                }
                return a
            }()
            Text(attr)
                .font(baseFont)
                .lineSpacing(8)
                .multilineTextAlignment(.leading)
        } else {
            Text(line.text)
                .font(baseFont)
                .lineSpacing(7.5)
                .foregroundStyle(isActive ? AppColors.primaryText : AppColors.primaryText.opacity(0.30))
                .multilineTextAlignment(.leading)
        }
    }

    private var bottomControlDeck: some View {
        VStack(spacing: 14) {
            // Thin Royal Blue Reading Progress Bar
            VStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(colorScheme == .dark ? SwiftUI.Color.white.opacity(0.12) : SwiftUI.Color.black.opacity(0.08))
                            .frame(height: 4)
                        Capsule()
                            .fill(AppColors.accentBlue)
                            .frame(width: max(8, geo.size.width * CGFloat(viewModel.readingProgression)), height: 4)
                    }
                }
                .frame(height: 4)

                HStack {
                    Text(progressPercentText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppColors.secondaryText)
                    Spacer()
                    if !viewModel.currentChapterTitle.isEmpty {
                        Text(viewModel.currentChapterTitle)
                            .font(.caption)
                            .foregroundStyle(AppColors.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 26)

            // Primary Transport Controls
            HStack(spacing: 38) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.previous()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    viewModel.pauseOrResume()
                } label: {
                    Image(systemName: viewModel.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: viewModel.state.isPlaying ? 0 : 2)
                        .frame(width: 68, height: 68)
                        .background(AppColors.accentGradient, in: Circle())
                        .shadow(color: AppColors.accentBlue.opacity(0.34), radius: 16, y: 6)
                }
                .buttonStyle(.plain)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.next()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(AppColors.primaryText)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // Clean Bottom Utility Bar: Speed Menu, Sleep Menu, Voice Settings, Lyrics/Cover Toggle, AirPlay
            HStack(spacing: 9) {
                Menu {
                    ForEach(TTSSpeedPreset.all) { preset in
                        Button {
                            onSelectSpeed(preset.id)
                        } label: {
                            HStack {
                                Text(preset.label)
                                if preset.id == speedPresetIndex {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(currentPreset.label)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(AppColors.primaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(warmChipFill, in: Capsule())
                }

                Menu {
                    ForEach(TTSSleepTimerOption.allCases) { option in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.setSleepTimer(option)
                        } label: {
                            HStack {
                                Text(option.localizedTitle)
                                if viewModel.sleepTimerOption == option {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "moon.zzz")
                            .font(.system(size: 13, weight: .semibold))
                        Text(viewModel.sleepTimerFormattedCountdown ?? NSLocalizedString("tts_sleep_short", comment: ""))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(viewModel.sleepTimerOption == .off ? AppColors.primaryText : AppColors.accentBlue)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .padding(.horizontal, 8)
                    .background(warmChipFill, in: Capsule())
                }

                Button(action: onOpenSettings) {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform")
                            .font(.system(size: 13, weight: .semibold))
                        Text(NSLocalizedString("tts_voice", comment: ""))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(AppColors.primaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .padding(.horizontal, 8)
                    .background(warmChipFill, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        showLyricsStage.toggle()
                    }
                } label: {
                    Image(systemName: showLyricsStage ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(showLyricsStage ? AppColors.accentBlue : AppColors.primaryText)
                        .frame(width: 40, height: 40)
                        .background(showLyricsStage ? AppColors.accentBlue.opacity(0.14) : warmChipFill, in: Circle())
                }
                .buttonStyle(.plain)

                AirPlayRoutePickerButton(tintColor: UIColor.label)
                    .frame(width: 40, height: 40)
                    .background(warmChipFill, in: Circle())
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var coverAuraBackdrop: some View {
        if let cover = viewModel.coverImage {
            Image(uiImage: cover)
                .resizable()
                .scaledToFill()
                .frame(width: 320, height: 320)
                .blur(radius: 68)
                .opacity(colorScheme == .dark ? 0.22 : 0.30)
                .mask(
                    RadialGradient(
                        colors: [.white, .white.opacity(0.4), .clear],
                        center: .center,
                        startRadius: 20,
                        endRadius: 175
                    )
                )
                .offset(y: 44)
                .allowsHitTesting(false)
        }
    }

    private var coverHeroView: some View {
        Group {
            if let cover = viewModel.coverImage {
                let ratio = cover.size.height > 0 ? (cover.size.width / cover.size.height) : 0.68
                let coverHeight: CGFloat = 236
                let coverWidth = min(220, max(130, coverHeight * ratio))
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: coverWidth, height: coverHeight)
                    .overlay(alignment: .leading) {
                        LinearGradient(
                            colors: [
                                SwiftUI.Color.black.opacity(0.20),
                                SwiftUI.Color.white.opacity(0.18),
                                SwiftUI.Color.black.opacity(0.08),
                                .clear,
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 12)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(SwiftUI.Color.white.opacity(colorScheme == .dark ? 0.12 : 0.40), lineWidth: 0.75)
                    )
                    .shadow(color: SwiftUI.Color(red: 0.28, green: 0.20, blue: 0.10).opacity(colorScheme == .dark ? 0.50 : 0.24), radius: 22, y: 11)
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppColors.accentGradient)
                    .frame(width: 164, height: 224)
                    .overlay {
                        Image(systemName: "headphones")
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .shadow(color: AppColors.accentBlue.opacity(0.28), radius: 20, y: 10)
            }
        }
    }

    private func errorRecoveryCard(message: String) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppColors.primaryText)
                    .multilineTextAlignment(.leading)
            }
            HStack(spacing: 10) {
                Button(action: onOpenSettings) {
                    Text(NSLocalizedString("tts_error_open_settings", comment: ""))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AppColors.accentBlue, in: Capsule())
                }
                .buttonStyle(.plain)

                if TTSPreferences().engineMode == .customAPI {
                    Button {
                        var prefs = TTSPreferences()
                        prefs.engineMode = .system
                        viewModel.reloadPreferences()
                        viewModel.pauseOrResume()
                    } label: {
                        Text(NSLocalizedString("tts_error_fallback_system", comment: ""))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppColors.accentBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppColors.accentBlue.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(SwiftUI.Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 22)
    }
}

private struct AirPlayRoutePickerButton: UIViewRepresentable {
    let tintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = UIColor(red: 0.169, green: 0.361, blue: 0.902, alpha: 1.0)
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
    }
}
