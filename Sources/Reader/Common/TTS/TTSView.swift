//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Foundation
import ReadiumNavigator
import SwiftUI
import UIKit

private typealias Config = PublicationSpeechSynthesizer.Configuration

struct TTSControls: View {
    @ObservedObject var viewModel: TTSViewModel
    @State private var showSettings = false
    @State private var speedPresetIndex: Int = Self.nearestPresetIndex(for: TTSPreferences().rate)
    @Environment(\.colorScheme) private var colorScheme

    private struct SpeedPreset { let label: String; let rate: Float; let multiplier: Double }

    private static let presets: [SpeedPreset] = [
        .init(label: "0.8×", rate: max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 0.8), multiplier: 0.8),
        .init(label: "1.0×", rate: AVSpeechUtteranceDefaultSpeechRate, multiplier: 1.0),
        .init(label: "1.2×", rate: min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.15), multiplier: 1.2),
        .init(label: "1.5×", rate: min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.3), multiplier: 1.5),
        .init(label: "1.8×", rate: min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.45), multiplier: 1.8),
    ]

    private static func nearestPresetIndex(for rate: Float) -> Int {
        presets.enumerated().min { abs($0.element.rate - rate) < abs($1.element.rate - rate) }?.offset ?? 1
    }

    private var currentPreset: SpeedPreset {
        Self.presets[min(max(speedPresetIndex, 0), Self.presets.count - 1)]
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: cycleSpeed) {
                Text(currentPreset.label)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppColors.accentBlue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: NSLocalizedString("tts_speed_a11y", comment: ""), currentPreset.label))

            Spacer(minLength: 4)
            transportButton(icon: "backward.end.fill", action: viewModel.previous)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.pauseOrResume()
            } label: {
                Image(systemName: viewModel.state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(AppColors.accentGradient, in: Circle())
                    .shadow(color: AppColors.accentBlue.opacity(0.28), radius: 8, y: 3)
            }
            .buttonStyle(.plain)

            transportButton(icon: "forward.end.fill", action: viewModel.next)
            Spacer(minLength: 4)

            secondaryCircleButton(icon: "slider.horizontal.3", size: 15, weight: .semibold, haptic: false) { showSettings.toggle() }
                .sheet(isPresented: $showSettings) {
                    TTSSettings(viewModel: viewModel)
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                }

            secondaryCircleButton(icon: "xmark", size: 13, weight: .bold, haptic: true, action: viewModel.stop)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 420)
        .background(colorScheme == .dark ? .thickMaterial : .ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 0.75))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 18, y: 8)
    }

    private func transportButton(icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary).frame(width: 36, height: 36)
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
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func cycleSpeed() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        speedPresetIndex = (speedPresetIndex + 1) % Self.presets.count
        var prefs = TTSPreferences()
        prefs.rate = currentPreset.rate
        prefs.customSpeed = currentPreset.multiplier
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
