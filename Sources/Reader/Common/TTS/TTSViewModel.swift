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

enum TTSSleepTimerOption: Equatable, Hashable, CaseIterable, Identifiable {
    case off
    case endOfChapter
    case minutes15
    case minutes30
    case minutes45
    case minutes60

    var id: String {
        switch self {
        case .off: return "off"
        case .endOfChapter: return "chapter"
        case .minutes15: return "15"
        case .minutes30: return "30"
        case .minutes45: return "45"
        case .minutes60: return "60"
        }
    }

    var durationSeconds: Int? {
        switch self {
        case .off, .endOfChapter: return nil
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .minutes45: return 45 * 60
        case .minutes60: return 60 * 60
        }
    }

    var localizedTitle: String {
        switch self {
        case .off: return NSLocalizedString("tts_sleep_off", comment: "")
        case .endOfChapter: return NSLocalizedString("tts_sleep_end_of_chapter", comment: "")
        case .minutes15: return String(format: NSLocalizedString("tts_sleep_minutes_format", comment: ""), 15)
        case .minutes30: return String(format: NSLocalizedString("tts_sleep_minutes_format", comment: ""), 30)
        case .minutes45: return String(format: NSLocalizedString("tts_sleep_minutes_format", comment: ""), 45)
        case .minutes60: return String(format: NSLocalizedString("tts_sleep_minutes_format", comment: ""), 60)
        }
    }
}

struct TTSLyricLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let locator: Locator

    static func == (lhs: TTSLyricLine, rhs: TTSLyricLine) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text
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
    @Published private(set) var currentSentenceText: String = ""
    @Published private(set) var currentChapterTitle: String = ""
    @Published private(set) var readingProgression: Double = 0
    @Published private(set) var chapterLyrics: [TTSLyricLine] = []
    @Published private(set) var activeLyricIndex: Int?
    @Published private(set) var sleepTimerOption: TTSSleepTimerOption = .off
    @Published private(set) var sleepTimerRemainingSeconds: Int?
    @Published private(set) var coverImage: UIImage?
    let bookTitle: String
    let bookAuthor: String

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
    private var sleepTimerTask: Task<Void, Never>?
    private var sleepTimerChapterHref: AnyURL?
    private var loadedLyricsHref: AnyURL?
    private var lyricsLoadTask: Task<Void, Never>?
    private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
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
        self.bookTitle = publication.metadata.title ?? ""
        self.bookAuthor = publication.metadata.authors.map(\.name).joined(separator: ", ")
        synthesizer.delegate = self

        Task { [weak self] in
            if let cover = try? await publication.cover().get() {
                await MainActor.run { self?.coverImage = cover }
            }
        }

        Task { [weak self] in
            let loadedSettings = await Task.detached(priority: .userInitiated) { Settings(synthesizer: synthesizer) }.value
            await MainActor.run { self?.settings = loadedSettings }
        }

        setupNowPlaying()

        if let decorable = navigator as? DecorableNavigator {
            $playingUtterance
                .removeDuplicates()
                .sink { locator in
                    let tint = UIColor(red: 0.169, green: 0.361, blue: 0.902, alpha: 1.0)
                    let decorations = locator.map { [Decoration(id: "tts-utterance", locator: $0, style: .highlight(tint: tint))] } ?? []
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
        errorMessage = nil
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
        Task { @MainActor [weak self] in
            guard let self else { return }
            let artwork = try? await self.publication.cover().get()
            guard self.state.showControls else { return }
            NowPlayingInfo.shared.media = .init(
                title: self.publication.metadata.title ?? "",
                artist: self.publication.metadata.authors.map(\.name).joined(separator: ", "),
                artwork: artwork
            )
        }
    }

    func restart(from locator: Locator) {
        errorMessage = nil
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

    @objc func stop() {
        cancelSleepTimer()
        synthesizer.stop()
    }
    @objc func pauseOrResume() { synthesizer.pauseOrResume() }
    @objc func pause() { synthesizer.pause() }
    @objc func previous() { synthesizer.previous() }
    @objc func next() { synthesizer.next() }

    func setSleepTimer(_ option: TTSSleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerChapterHref = nil
        sleepTimerOption = option
        if option == .endOfChapter {
            sleepTimerRemainingSeconds = nil
            sleepTimerChapterHref = playingUtterance?.href ?? navigator.currentLocation?.href
            return
        }
        guard let total = option.durationSeconds else {
            sleepTimerRemainingSeconds = nil
            return
        }
        let deadline = Date().addingTimeInterval(TimeInterval(total))
        sleepTimerRemainingSeconds = total
        sleepTimerTask = Task { [weak self] in
            while true {
                let remaining = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
                await MainActor.run {
                    self?.sleepTimerRemainingSeconds = remaining
                }
                if remaining <= 0 { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.sleepTimerOption == option else { return }
                self.sleepTimerOption = .off
                self.sleepTimerRemainingSeconds = nil
                self.pause()
            }
        }
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerChapterHref = nil
        sleepTimerOption = .off
        sleepTimerRemainingSeconds = nil
    }

    var sleepTimerFormattedCountdown: String? {
        if sleepTimerOption == .endOfChapter {
            return NSLocalizedString("tts_sleep_end_of_chapter", comment: "")
        }
        guard let sec = sleepTimerRemainingSeconds, sec > 0 else { return nil }
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }

    func jumpToLyric(_ line: TTSLyricLine) {
        activeLyricIndex = line.id
        restart(from: line.locator)
    }

    private func loadChapterLyricsIfNeeded(for locator: Locator, currentUtteranceText: String) {
        let targetHref = locator.href
        if let loaded = loadedLyricsHref, loaded.isEquivalentTo(targetHref), !chapterLyrics.isEmpty {
            updateActiveLyricIndex(for: currentUtteranceText)
            return
        }

        loadedLyricsHref = targetHref
        lyricsLoadTask?.cancel()
        let pub = publication
        lyricsLoadTask = Task { [weak self] in
            let link = pub.readingOrder.first { $0.url().isEquivalentTo(targetHref) }
            let startLocator = Locator(href: targetHref, mediaType: link?.mediaType ?? locator.mediaType)
            guard let content = pub.content(from: startLocator) else { return }
            let iterator = content.iterator()
            var lines: [TTSLyricLine] = []
            var idx = 0
            for _ in 0..<500 {
                if Task.isCancelled { return }
                guard let element = try? await iterator.next() else { break }
                if !element.locator.href.isEquivalentTo(targetHref), !lines.isEmpty { break }
                if let text = (element as? TextualContentElement)?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty {
                    lines.append(TTSLyricLine(id: idx, text: text, locator: element.locator))
                    idx += 1
                }
            }
            if Task.isCancelled { return }
            await MainActor.run {
                guard let self, self.loadedLyricsHref?.isEquivalentTo(targetHref) == true else { return }
                self.chapterLyrics = lines
                self.updateActiveLyricIndex(for: self.currentSentenceText.isEmpty ? currentUtteranceText : self.currentSentenceText)
            }
        }
    }

    private func updateActiveLyricIndex(for utteranceText: String) {
        let needle = utteranceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, !chapterLyrics.isEmpty else { return }

        // Prefer searching near the current active index so repeated phrases stay monotonic
        let startSearch = max(0, (activeLyricIndex ?? 0) - 2)
        let orderedIndices = Array(startSearch..<chapterLyrics.count) + Array(0..<startSearch)

        if let exact = orderedIndices.first(where: { chapterLyrics[$0].text == needle }) {
            activeLyricIndex = exact
            return
        }
        if let contains = orderedIndices.first(where: {
            chapterLyrics[$0].text.contains(needle) || needle.contains(chapterLyrics[$0].text)
        }) {
            activeLyricIndex = contains
            return
        }
        // Fallback: prefix match on first 16 chars
        let shortPrefix = String(needle.prefix(16))
        if shortPrefix.count >= 4, let partial = orderedIndices.first(where: { chapterLyrics[$0].text.contains(shortPrefix) }) {
            activeLyricIndex = partial
        }
    }

    private func updateProgressMetadata(from locator: Locator, utteranceText: String) {
        if let title = locator.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            currentChapterTitle = title
        } else if let fallback = navigator.currentLocation?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
            currentChapterTitle = fallback
        }
        let prog = locator.locations.totalProgression
            ?? locator.locations.progression
            ?? navigator.currentLocation?.locations.totalProgression
            ?? navigator.currentLocation?.locations.progression
            ?? 0
        readingProgression = min(max(prog, 0), 1)
        loadChapterLyricsIfNeeded(for: locator, currentUtteranceText: utteranceText)
    }

    private func setupNowPlaying() {
        let center = MPRemoteCommandCenter.shared()
        let register: (MPRemoteCommand, @escaping @MainActor () -> Void) -> Void = { [weak self] cmd, action in
            cmd.isEnabled = true
            let token = cmd.addTarget { [weak self] _ in
                guard let self, self.state.showControls else { return .noActionableNowPlayingItem }
                Task { @MainActor in action() }
                return .success
            }
            self?.remoteCommandTargets.append((cmd, token))
        }
        register(center.togglePlayPauseCommand) { [weak self] in self?.pauseOrResume() }
        register(center.playCommand) { [weak self] in if self?.state.isPlaying == false { self?.pauseOrResume() } }
        register(center.pauseCommand) { [weak self] in self?.pause() }
        register(center.nextTrackCommand) { [weak self] in self?.next() }
        register(center.previousTrackCommand) { [weak self] in self?.previous() }
    }

    deinit {
        sleepTimerTask?.cancel()
        lyricsLoadTask?.cancel()
        for (cmd, token) in remoteCommandTargets {
            cmd.removeTarget(token)
            cmd.isEnabled = false
        }
    }
}

extension TTSViewModel: PublicationSpeechSynthesizerDelegate {
    func publicationSpeechSynthesizer(_ synthesizer: PublicationSpeechSynthesizer, stateDidChange synthesizerState: PublicationSpeechSynthesizer.State) {
        switch synthesizerState {
        case .stopped:
            state = .init(showControls: false, isPlaying: false)
            playingUtterance = nil
            currentSentenceText = ""
            NowPlayingInfo.shared.clear()
        case let .playing(utterance, range: wordRange):
            if sleepTimerOption == .endOfChapter {
                if let startHref = sleepTimerChapterHref, utterance.locator.href != startHref {
                    cancelSleepTimer()
                    pause()
                    return
                } else if sleepTimerChapterHref == nil {
                    sleepTimerChapterHref = utterance.locator.href
                }
            }
            state = .init(showControls: true, isPlaying: true)
            errorMessage = nil
            playingUtterance = utterance.locator
            currentSentenceText = utterance.text
            updateProgressMetadata(from: utterance.locator, utteranceText: utterance.text)
            if let wordRange { playingWordRangeSubject.send(wordRange) }
        case let .paused(utterance):
            state = .init(showControls: true, isPlaying: false)
            playingUtterance = utterance.locator
            currentSentenceText = utterance.text
            updateProgressMetadata(from: utterance.locator, utteranceText: utterance.text)
        }
    }

    func publicationSpeechSynthesizer(_ synthesizer: PublicationSpeechSynthesizer, utterance: PublicationSpeechSynthesizer.Utterance, didFailWithError error: PublicationSpeechSynthesizer.Error) {
        log(.error, error)
        let friendlyMessage: String = {
            if case let .engine(ttsError) = error {
                if case let .other(underlying) = ttsError {
                    if let localized = (underlying as? LocalizedError)?.errorDescription, !localized.isEmpty {
                        return localized
                    }
                    return underlying.localizedDescription
                }
            }
            return error.localizedDescription
        }()
        Task { @MainActor [weak self] in
            self?.errorMessage = friendlyMessage
        }
    }
}

/// Switches seamlessly between Apple's on-device `AVTTSEngine` and a user-configured OpenAI-compatible Custom TTS API.
final class HybridTTSEngine: TTSEngine {
    private let avEngine: AVTTSEngine
    private let customPlayer = CustomTTSAudioPlayer()
    private let cacheLock = NSLock()
    private var audioCache: [String: Data] = [:]
    private var cacheOrder: [String] = []
    private let maxCachedUtterances = 24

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

    private func cachedAudio(for key: String) -> Data? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return audioCache[key]
    }

    private func storeAudio(_ data: Data, for key: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        audioCache[key] = data
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > maxCachedUtterances {
            let oldest = cacheOrder.removeFirst()
            audioCache.removeValue(forKey: oldest)
        }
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
        let cacheKey = "\(config.endpoint)|\(config.model)|\(config.voice)|\(config.speed)|\(trimmed)"
        do {
            let audioData: Data
            if let hit = cachedAudio(for: cacheKey) {
                audioData = hit
            } else {
                audioData = try await CustomAPITTSClient.synthesize(text: trimmed, config: config)
                storeAudio(audioData, for: cacheKey)
            }
            if Task.isCancelled { return .success(()) }
            await MainActor.run {
                onSpeakRange(utterance.text.startIndex..<utterance.text.endIndex)
            }
            try await customPlayer.play(data: audioData)
            return .success(())
        } catch is CancellationError {
            customPlayer.stop()
            return .success(())
        } catch let urlError as URLError where urlError.code == .cancelled {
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
