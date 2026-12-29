//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Combine
import Foundation
import MediaPlayer
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

class AudiobookViewController: ReaderViewController<AudioNavigator>, AudioNavigatorDelegate {
    private let model: AudiobookViewModel
    private let preferencesStore: AnyUserPreferencesStore<AudioPreferences>
    private var commandTargets: [(MPRemoteCommand, Any)] = []

    override var isContinuousReadingActive: Bool { model.playback.state == .playing }

    init(
        publication: Publication,
        locator: Locator?,
        bookId: Book.Id,
        books: BookRepository,
        bookmarks: BookmarkRepository,
        initialPreferences: AudioPreferences,
        preferencesStore: AnyUserPreferencesStore<AudioPreferences>
    ) {
        self.preferencesStore = preferencesStore
        let navigator = AudioNavigator(
            publication: publication,
            initialLocation: locator,
            config: AudioNavigator.Configuration(preferences: initialPreferences)
        )
        let title = publication.metadata.title ?? ""
        let author = publication.metadata.authors.map(\.name).joined(separator: ", ")
        let chapterTitles = publication.readingOrder.map { $0.title }
        model = AudiobookViewModel(
            navigator: navigator,
            title: title,
            author: author,
            chapterTitles: chapterTitles,
            initialSpeed: initialPreferences.speed ?? 1.0
        )
        super.init(navigator: navigator, publication: publication, bookId: bookId, books: books, bookmarks: bookmarks)
        navigator.delegate = self
        model.onSpeedChanged = { [weak self] newSpeed in
            self?.updatePlaybackSpeed(newSpeed)
        }
    }

    deinit {
        tearDownCommandCenterControls()
    }

    private lazy var readerController = UIHostingController(rootView: AudiobookReader(model: model))

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.uiBackground
        readerController.view.backgroundColor = .clear

        addChild(readerController)
        view.addSubview(readerController.view)
        readerController.view.frame = view.bounds
        readerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        readerController.didMove(toParent: self)

        AVAudioSession.activateSpokenAudio()
        navigator.play()
        setupNowPlaying()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setupCommandCenterControls()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigator.pause()
        tearDownCommandCenterControls()
        NowPlayingInfo.shared.clear()
    }

    private func updatePlaybackSpeed(_ speed: Double) {
        Task {
            var prefs = (try? await preferencesStore.preferences(for: bookId)) ?? AudioPreferences()
            prefs.speed = speed
            try? await preferencesStore.savePreferences(prefs, of: bookId)
            await MainActor.run {
                self.navigator.submitPreferences(prefs)
            }
        }
    }

    override func presentUserPreferences() {
        Task {
            do {
                let preferences = try await preferencesStore.preferences(for: bookId)
                let userPrefs = UserPreferences(
                    model: UserPreferencesViewModel(bookId: bookId, preferences: preferences, configurable: navigator, store: preferencesStore),
                    onClose: { self.dismiss(animated: true) }
                )
                let vc = UIHostingController(rootView: userPrefs)
                vc.modalPresentationStyle = .formSheet
                present(vc, animated: true)
            } catch {
                moduleDelegate?.presentError(UserError(error), from: self)
            }
        }
    }

    // MARK: - AudioNavigatorDelegate

    func navigator(_ navigator: AudioNavigator, playbackDidChange info: MediaPlaybackInfo) {
        model.onPlaybackChanged(info: info, speed: navigator.settings.speed)
        NowPlayingInfo.shared.playback = .init(duration: info.duration, elapsedTime: info.time, rate: navigator.settings.speed)
        NowPlayingInfo.shared.media?.chapterNumber = info.resourceIndex
        let rcc = MPRemoteCommandCenter.shared()
        rcc.previousTrackCommand.isEnabled = navigator.canGoBackward
        rcc.nextTrackCommand.isEnabled = navigator.canGoForward
    }

    // MARK: - Command Center & Now Playing

    private func tearDownCommandCenterControls() {
        for (command, token) in commandTargets {
            command.removeTarget(token)
        }
        commandTargets.removeAll()
    }

    private func setupCommandCenterControls() {
        tearDownCommandCenterControls()
        Task {
            NowPlayingInfo.shared.media = await .init(
                title: publication.metadata.title ?? "",
                artist: publication.metadata.authors.map(\.name).joined(separator: ", "),
                artwork: try? publication.cover().get()
            )
        }

        let rcc = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ block: @escaping (AudioNavigator, MPRemoteCommandEvent) -> Void) {
            let token = command.addTarget { [weak self] event in
                guard let self else { return .noActionableNowPlayingItem }
                block(self.navigator, event)
                return .success
            }
            commandTargets.append((command, token))
        }

        on(rcc.playCommand) { nav, _ in nav.play() }
        on(rcc.pauseCommand) { nav, _ in nav.pause() }
        on(rcc.togglePlayPauseCommand) { nav, _ in nav.playPause() }
        on(rcc.previousTrackCommand) { nav, _ in Task { await nav.goBackward() } }
        on(rcc.nextTrackCommand) { nav, _ in Task { await nav.goForward() } }
        rcc.skipBackwardCommand.preferredIntervals = [10]
        on(rcc.skipBackwardCommand) { nav, _ in Task { await nav.seek(by: -10) } }
        rcc.skipForwardCommand.preferredIntervals = [30]
        on(rcc.skipForwardCommand) { nav, _ in Task { await nav.seek(by: +30) } }
        on(rcc.changePlaybackPositionCommand) { nav, event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return }
            Task { await nav.seek(to: event.positionTime) }
        }
    }

    private func setupNowPlaying() {
        let nowPlaying = NowPlayingInfo.shared
        nowPlaying.media = NowPlayingInfo.Media(
            title: publication.metadata.title ?? "",
            artist: publication.metadata.authors.map(\.name).joined(separator: ", "),
            chapterCount: publication.readingOrder.count
        )
        model.$cover.sink { nowPlaying.media?.artwork = $0 }.store(in: &subscriptions)
    }
}

@MainActor
class AudiobookViewModel: ObservableObject {
    static let speedSteps: [Double] = [0.8, 1.0, 1.25, 1.5, 1.75, 2.0]

    let navigator: AudioNavigator
    let title: String
    let author: String
    private let chapterTitles: [String?]
    var onSpeedChanged: ((Double) -> Void)?

    @Published var cover: UIImage?
    @Published var playback: MediaPlaybackInfo = .init()
    @Published var speed: Double

    var currentChapterTitle: String? {
        let idx = playback.resourceIndex
        guard chapterTitles.indices.contains(idx) else { return nil }
        return chapterTitles[idx]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    init(
        navigator: AudioNavigator,
        title: String,
        author: String,
        chapterTitles: [String?],
        initialSpeed: Double = 1.0
    ) {
        self.navigator = navigator
        self.title = title
        self.author = author
        self.chapterTitles = chapterTitles
        self.speed = initialSpeed
        Task { cover = try? await navigator.publication.cover().get() }
    }

    func onPlaybackChanged(info: MediaPlaybackInfo, speed: Double) {
        playback = info
        if abs(self.speed - speed) > 0.01 {
            self.speed = speed
        }
    }

    func cycleSpeed() {
        let nextIndex = Self.speedSteps.firstIndex(where: { $0 > speed + 0.01 }) ?? 0
        let nextSpeed = Self.speedSteps[nextIndex]
        speed = nextSpeed
        onSpeedChanged?(nextSpeed)
    }

    var formattedSpeed: String {
        if abs(speed.rounded() - speed) < 0.01 {
            return "\(Int(speed.rounded()))×"
        }
        return String(format: "%.2g×", speed)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct AudiobookReader: View {
    @ObservedObject var model: AudiobookViewModel

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 16)

            Group {
                if let cover = model.cover {
                    Image(uiImage: cover)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AppColors.cardBackground)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            Image(systemName: "headphones")
                                .font(.system(size: 48, weight: .light))
                                .foregroundStyle(AppColors.secondaryText)
                        }
                }
            }
            .frame(maxWidth: 260, maxHeight: 260)
            .shadow(color: Color.black.opacity(0.14), radius: 18, y: 10)

            VStack(spacing: 6) {
                if !model.title.isEmpty {
                    Text(model.title)
                        .font(.system(.title3, design: .serif, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                if !model.author.isEmpty {
                    Text(model.author)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(1)
                }
                if let chapter = model.currentChapterTitle {
                    Text(chapter)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppColors.accentBlue)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 12)

            if model.playback.state == .loading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .padding(.vertical, 24)
            } else {
                if let duration = model.playback.duration, duration > 0 {
                    TimeSlider(
                        time: Binding(get: { model.playback.time }, set: { v in Task { await model.navigator.seek(to: v) } }),
                        duration: duration
                    )
                }

                HStack(spacing: 20) {
                    IconButton(systemName: "gobackward.10") { Task { await model.navigator.seek(by: -10) } }
                    IconButton(systemName: "backward.fill") { Task { await model.navigator.goBackward() } }
                        .disabled(!model.navigator.canGoBackward)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        model.navigator.playPause()
                    } label: {
                        Image(systemName: model.playback.state != .paused ? "pause.fill" : "play.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(AppColors.primaryButtonForeground)
                            .frame(width: 64, height: 64)
                            .background(AppColors.primaryButtonFill, in: Circle())
                    }
                    .buttonStyle(.plain)

                    IconButton(systemName: "forward.fill") { Task { await model.navigator.goForward() } }
                        .disabled(!model.navigator.canGoForward)
                    IconButton(systemName: "goforward.30") { Task { await model.navigator.seek(by: 30) } }
                }

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.cycleSpeed()
                } label: {
                    Text(model.formattedSpeed)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppColors.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(AppColors.cardBackground, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 16)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.paper.ignoresSafeArea())
    }
}

struct TimeSlider: View {
    @Binding var time: Double
    let duration: Double
    @State private var isEditing = false
    @State private var progress: Double

    init(time: Binding<Double>, duration: Double) {
        _time = time
        self.duration = duration
        let initial = duration > 0 ? min(max(time.wrappedValue / duration, 0), 1) : 0
        _progress = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 4) {
            Slider(
                value: $progress,
                onEditingChanged: { editing in
                    isEditing = editing
                    if !editing { time = progress * duration }
                }
            )
            .tint(AppColors.accentBlue)

            HStack {
                Text(formatTime(isEditing ? progress * duration : time))
                Spacer()
                Text(formatTime(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(AppColors.secondaryText)
        }
        .onAppear {
            if duration > 0, !isEditing {
                progress = min(max(time / duration, 0), 1)
            }
        }
        .onChange(of: time) { _, newValue in
            if duration > 0, !isEditing {
                progress = min(max(newValue / duration, 0), 1)
            }
        }
    }

    func formatTime(_ time: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .positional
        formatter.zeroFormattingBehavior = .pad
        formatter.allowedUnits = time > 3600 ? [.hour, .minute, .second] : [.minute, .second]
        return formatter.string(from: time) ?? "00:00"
    }
}
