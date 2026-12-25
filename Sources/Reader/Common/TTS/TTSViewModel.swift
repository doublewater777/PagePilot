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

extension AVAudioSession {
    static func activateSpokenAudio() {
        let session = sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        if #available(iOS 27.0, *) {
            session.activate(options: []) { _, _ in }
        } else {
            try? session.setActive(true)
        }
    }
}

final class TTSViewModel: ObservableObject, Loggable {
    struct State: Equatable {
        var showControls = false
        var isPlaying = false
    }

    struct Settings: Equatable {
        let config: PublicationSpeechSynthesizer.Configuration
        let availableLanguages: [Language]
        let availableVoiceIds: [String]

        init(config: PublicationSpeechSynthesizer.Configuration, availableLanguages: [Language] = [], availableVoiceIds: [String] = []) {
            self.config = config
            self.availableLanguages = availableLanguages
            self.availableVoiceIds = availableVoiceIds
        }

        init(synthesizer: PublicationSpeechSynthesizer) {
            let voicesByLanguage = Dictionary(grouping: synthesizer.availableVoices, by: \.language)
            config = synthesizer.config
            availableLanguages = voicesByLanguage.keys.sorted { $0.localizedDescription() < $1.localizedDescription() }
            availableVoiceIds = synthesizer.config.defaultLanguage.flatMap { voicesByLanguage[$0]?.map(\.identifier) } ?? []
        }
    }

    @Published private(set) var state: State = .init()
    @Published private(set) var settings: Settings
    @Published var errorMessage: String?

    private let publication: Publication
    private let navigator: Navigator
    private let synthesizer: PublicationSpeechSynthesizer
    private let engineDelegate: TTSEngineDelegate
    private let hybridEngine: HybridTTSEngine
    @Published private(set) var playingUtterance: Locator?
    private let playingWordRangeSubject = PassthroughSubject<Locator, Never>()

    private var isMoving = false
    private var navigationGeneration = 0
    private var isNavigationSuspended = false
    private var navigationTask: Task<Void, Never>?
    private var remoteCommandTarget: Any?
    private var subscriptions: Set<AnyCancellable> = []

    init?(navigator: Navigator, publication: Publication) {
        let prefs = TTSPreferences()
        let engineDelegate = TTSEngineDelegate()
        let hybridEngine = HybridTTSEngine(engineDelegate: engineDelegate)
        guard let synthesizer = PublicationSpeechSynthesizer(
            publication: publication,
            config: prefs.readiumConfig,
            engineFactory: { hybridEngine }
        ) else { return nil }

        self.engineDelegate = engineDelegate
        self.hybridEngine = hybridEngine
        self.synthesizer = synthesizer
        self.settings = Settings(config: prefs.readiumConfig)
        self.navigator = navigator
        self.publication = publication
        synthesizer.delegate = self

        Task { [weak self] in
            let loadedSettings = await Task.detached(priority: .userInitiated) { Settings(synthesizer: synthesizer) }.value
            await MainActor.run { self?.settings = loadedSettings }
        }

        setupNowPlaying()

        if let decorable = navigator as? DecorableNavigator {
            $playingUtterance
                .removeDuplicates()
                .sink { locator in
                    let decorations = locator.map { [Decoration(id: "tts-utterance", locator: $0, style: .highlight(tint: .red))] } ?? []
                    decorable.apply(decorations: decorations, in: "tts")
                }
                .store(in: &subscriptions)
        }

        playingWordRangeSubject
            .removeDuplicates()
            .map { [weak self] locator in (self?.navigationGeneration ?? 0, locator) }
            .throttle(for: 1, scheduler: RunLoop.main, latest: true)
            .filter { [weak self] _ in self?.isMoving == false }
            .sink { [weak self] generation, locator in
                guard let self, !isNavigationSuspended, generation == navigationGeneration else { return }
                isMoving = true
                navigationTask = Task { [weak self] in
                    await navigator.go(to: locator)
                    self?.isMoving = false
                    self?.navigationTask = nil
                }
            }
            .store(in: &subscriptions)
    }

    func setConfig(_ config: PublicationSpeechSynthesizer.Configuration) {
        synthesizer.config = config
        settings = Settings(synthesizer: synthesizer)
    }

    func reloadPreferences() {
        let prefs = TTSPreferences()
        synthesizer.config = prefs.readiumConfig
        settings = Settings(synthesizer: synthesizer)
        errorMessage = nil
    }

    func voiceWithIdentifier(_ id: String) -> TTSVoice? { synthesizer.voiceWithIdentifier(id) }

    @objc func start() {
        AVAudioSession.activateSpokenAudio()
        if let visual = navigator as? VisualNavigator {
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let locator = await visual.firstVisibleElementLocator() {
                    self.synthesizer.start(from: locator)
                } else {
                    NowPlayingInfo.shared.clear()
                }
            }
        } else {
            synthesizer.start(from: navigator.currentLocation)
        }
        Task {
            NowPlayingInfo.shared.media = await .init(
                title: publication.metadata.title ?? "",
                artist: publication.metadata.authors.map(\.name).joined(separator: ", "),
                artwork: try? publication.cover().get()
            )
        }
    }

    func restart(from locator: Locator) {
        AVAudioSession.activateSpokenAudio()
        synthesizer.start(from: locator)
    }

    func suspendNavigation() async {
        navigationGeneration &+= 1
        isNavigationSuspended = true
        let task = navigationTask
        task?.cancel()
        await task?.value
        navigationTask = nil
        isMoving = false
    }

    func resumeNavigation() {
        navigationGeneration &+= 1
        isNavigationSuspended = false
    }

    @objc func stop() { synthesizer.stop() }
    @objc func pauseOrResume() { synthesizer.pauseOrResume() }
    @objc func pause() { synthesizer.pause() }
    @objc func previous() { synthesizer.previous() }
    @objc func next() { synthesizer.next() }

    private func setupNowPlaying() {
        remoteCommandTarget = MPRemoteCommandCenter.shared().togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, self.state.showControls else { return .noActionableNowPlayingItem }
            self.pauseOrResume()
            return .success
        }
    }

    deinit {
        if let target = remoteCommandTarget {
            MPRemoteCommandCenter.shared().togglePlayPauseCommand.removeTarget(target)
        }
    }
}

extension TTSViewModel: PublicationSpeechSynthesizerDelegate {
    func publicationSpeechSynthesizer(_ synthesizer: PublicationSpeechSynthesizer, stateDidChange synthesizerState: PublicationSpeechSynthesizer.State) {
        switch synthesizerState {
        case .stopped:
            state = .init(showControls: false, isPlaying: false)
            playingUtterance = nil
            NowPlayingInfo.shared.clear()
        case let .playing(utterance, range: wordRange):
            state = .init(showControls: true, isPlaying: true)
            playingUtterance = utterance.locator
            if let wordRange { playingWordRangeSubject.send(wordRange) }
        case let .paused(utterance):
            state = .init(showControls: true, isPlaying: false)
            playingUtterance = utterance.locator
        }
    }

    func publicationSpeechSynthesizer(_ synthesizer: PublicationSpeechSynthesizer, utterance: PublicationSpeechSynthesizer.Utterance, didFailWithError error: PublicationSpeechSynthesizer.Error) {
        log(.error, error)
        Task { @MainActor [weak self] in
            self?.errorMessage = error.localizedDescription
        }
    }
}

/// Switches seamlessly between Apple's on-device `AVTTSEngine` and a user-configured OpenAI-compatible Custom TTS API.
final class HybridTTSEngine: TTSEngine {
    private let avEngine: AVTTSEngine
    private let customPlayer = CustomTTSAudioPlayer()

    init(engineDelegate: TTSEngineDelegate) {
        let engine = AVTTSEngine()
        engine.delegate = engineDelegate
        self.avEngine = engine
    }

    var availableVoices: [TTSVoice] {
        avEngine.availableVoices
    }

    func voiceWithIdentifier(_ identifier: String) -> TTSVoice? {
        avEngine.voiceWithIdentifier(identifier)
    }

    func speak(
        _ utterance: TTSUtterance,
        onSpeakRange: @escaping (Range<String.Index>) -> Void
    ) async -> Result<Void, TTSError> {
        let prefs = TTSPreferences()
        guard prefs.engineMode == .customAPI else {
            return await avEngine.speak(utterance, onSpeakRange: onSpeakRange)
        }

        let trimmed = utterance.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .success(())
        }

        if utterance.delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(utterance.delay * 1_000_000_000))
            if Task.isCancelled { return .success(()) }
        }

        let config = prefs.customConfig
        do {
            let audioData = try await CustomAPITTSClient.synthesize(text: trimmed, config: config)
            if Task.isCancelled { return .success(()) }
            await MainActor.run {
                onSpeakRange(utterance.text.startIndex..<utterance.text.endIndex)
            }
            try await customPlayer.play(data: audioData)
            return .success(())
        } catch is CancellationError {
            customPlayer.stop()
            return .success(())
        } catch {
            return .failure(.other(error))
        }
    }
}

/// Applies user-selected rate and pitch to every utterance produced by Readium's `AVTTSEngine`.
final class TTSEngineDelegate: AVTTSEngineDelegate {
    func avTTSEngine(_ engine: AVTTSEngine, didCreateUtterance utterance: AVSpeechUtterance) {
        let prefs = TTSPreferences()
        utterance.rate = min(max(prefs.rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.pitchMultiplier = min(max(prefs.pitch, 0.5), 2.0)
    }
}
