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
        model = AudiobookViewModel(navigator: navigator)
        super.init(navigator: navigator, publication: publication, bookId: bookId, books: books, bookmarks: bookmarks)
        navigator.delegate = self
    }

    private lazy var readerController = UIHostingController(rootView: AudiobookReader(model: model))

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        addChild(readerController)
        view.addSubview(readerController.view)
        readerController.view.frame = view.bounds
        readerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        readerController.didMove(toParent: self)

        AVAudioSession.activateSpokenAudio()
        navigator.play()
        setupNowPlaying()
        setupCommandCenterControls()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigator.pause()
        NowPlayingInfo.shared.clear()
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
        model.onPlaybackChanged(info: info)
        NowPlayingInfo.shared.playback = .init(duration: info.duration, elapsedTime: info.time, rate: navigator.settings.speed)
        NowPlayingInfo.shared.media?.chapterNumber = info.resourceIndex
        let rcc = MPRemoteCommandCenter.shared()
        rcc.previousTrackCommand.isEnabled = navigator.canGoBackward
        rcc.nextTrackCommand.isEnabled = navigator.canGoForward
    }

    // MARK: - Command Center & Now Playing

    private func setupCommandCenterControls() {
        Task {
            NowPlayingInfo.shared.media = await .init(
                title: publication.metadata.title ?? "",
                artist: publication.metadata.authors.map(\.name).joined(separator: ", "),
                artwork: try? publication.cover().get()
            )
        }

        let rcc = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ block: @escaping (AudioNavigator, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                guard let self else { return .noActionableNowPlayingItem }
                block(self.navigator, event)
                return .success
            }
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
    let navigator: AudioNavigator
    @Published var cover: UIImage?
    @Published var playback: MediaPlaybackInfo = .init()

    init(navigator: AudioNavigator) {
        self.navigator = navigator
        Task { cover = try? await navigator.publication.cover().get() }
    }

    func onPlaybackChanged(info: MediaPlaybackInfo) { playback = info }
}

struct AudiobookReader: View {
    @ObservedObject var model: AudiobookViewModel

    var body: some View {
        VStack {
            Spacer()
            if let cover = model.cover {
                Image(uiImage: cover).resizable().aspectRatio(contentMode: .fit).padding(.bottom)
            }
            if model.playback.state == .loading {
                ProgressView().progressViewStyle(.circular)
            } else {
                if let duration = model.playback.duration, duration > 0 {
                    TimeSlider(
                        time: Binding(get: { model.playback.time }, set: { v in Task { await model.navigator.seek(to: v) } }),
                        duration: duration
                    )
                }
                HStack(spacing: 16) {
                    Spacer()
                    IconButton(systemName: "gobackward.10") { Task { await model.navigator.seek(by: -10) } }
                    IconButton(systemName: "backward.fill") { Task { await model.navigator.goBackward() } }
                        .disabled(!model.navigator.canGoBackward)
                    IconButton(systemName: model.playback.state != .paused ? "pause.fill" : "play.fill") { model.navigator.playPause() }
                    IconButton(systemName: "forward.fill") { Task { await model.navigator.goForward() } }
                        .disabled(!model.navigator.canGoForward)
                    IconButton(systemName: "goforward.30") { Task { await model.navigator.seek(by: 30) } }
                    Spacer()
                }
            }
        }
        .padding(40)
    }
}

struct TimeSlider: View {
    @Binding var time: Double
    let duration: Double
    @State private var isEditing = false
    @State private var progress: Double = 0

    var body: some View {
        Slider(
            value: $progress,
            label: { EmptyView() },
            minimumValueLabel: { Text(formatTime(time)) },
            maximumValueLabel: { Text(formatTime(duration)) },
            onEditingChanged: { editing in
                isEditing = editing
                if !editing { time = progress * duration }
            }
        )
        .onChange(of: time) { _, newValue in
            if !isEditing { progress = newValue / duration }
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
