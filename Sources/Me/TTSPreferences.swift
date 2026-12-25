//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Foundation
import ReadiumNavigator
import ReadiumShared
import Security

enum TTSEngineMode: String, CaseIterable, Identifiable {
    case system
    case customAPI

    var id: String { rawValue }
}

enum CustomTTSProviderPreset: String, CaseIterable, Identifiable {
    case openai
    case siliconFlow
    case fishAudio
    case localSelfHosted
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openai: return "OpenAI"
        case .siliconFlow: return "SiliconFlow"
        case .fishAudio: return "Fish Audio"
        case .localSelfHosted: return "Kokoro / Local"
        case .custom: return NSLocalizedString("tts_preset_custom", comment: "")
        }
    }

    var defaultEndpoint: String {
        switch self {
        case .openai: return "https://api.openai.com/v1/audio/speech"
        case .siliconFlow: return "https://api.siliconflow.cn/v1/audio/speech"
        case .fishAudio: return "https://api.fish.audio/v1/tts"
        case .localSelfHosted: return "http://127.0.0.1:8880/v1/audio/speech"
        case .custom: return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-4o-mini-tts"
        case .siliconFlow: return "FunAudioLLM/CosyVoice2-0.5B"
        case .fishAudio: return "speech-1.6"
        case .localSelfHosted: return "kokoro"
        case .custom: return "tts-1"
        }
    }

    var defaultVoice: String {
        switch self {
        case .openai: return "alloy"
        case .siliconFlow: return "FunAudioLLM/CosyVoice2-0.5B:alex"
        case .fishAudio: return "default"
        case .localSelfHosted: return "af_heart"
        case .custom: return "alloy"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .openai: return ["gpt-4o-mini-tts", "tts-1", "tts-1-hd"]
        case .siliconFlow: return ["FunAudioLLM/CosyVoice2-0.5B", "fishaudio/fish-speech-1.5"]
        case .fishAudio: return ["speech-1.6", "speech-1.5"]
        case .localSelfHosted: return ["kokoro", "tts-1"]
        case .custom: return ["tts-1", "gpt-4o-mini-tts"]
        }
    }

    var suggestedVoices: [String] {
        switch self {
        case .openai: return ["alloy", "ash", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer"]
        case .siliconFlow:
            return [
                "FunAudioLLM/CosyVoice2-0.5B:alex",
                "FunAudioLLM/CosyVoice2-0.5B:anna",
                "FunAudioLLM/CosyVoice2-0.5B:bella",
                "FunAudioLLM/CosyVoice2-0.5B:benjamin",
                "FunAudioLLM/CosyVoice2-0.5B:charles",
                "FunAudioLLM/CosyVoice2-0.5B:claire",
            ]
        case .fishAudio: return ["default"]
        case .localSelfHosted: return ["af_heart", "af_bella", "zm_yunjian", "zf_xiaoxiao"]
        case .custom: return ["alloy", "nova", "echo"]
        }
    }

    var requiresAPIKey: Bool {
        self != .localSelfHosted
    }
}

struct CustomTTSConfiguration: Equatable {
    var preset: CustomTTSProviderPreset
    var endpoint: String
    var model: String
    var voice: String
    var speed: Double
    var apiKey: String

    var isReady: Bool {
        let trimmedEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEndpoint.isEmpty, CustomAPITTSClient.normalizedSpeechURL(from: trimmedEndpoint) != nil else {
            return false
        }
        if preset.requiresAPIKey {
            return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }
}

/// Secure Keychain storage for the user's custom TTS API key.
enum CustomTTSKeychain {
    private static let service = "com.panyang.PagePilot.customTTS"
    private static let account = "apiKey"

    static func loadAPIKey() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    static func saveAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}

/// Single source of truth for user-selected TTS preferences stored in UserDefaults + Keychain.
struct TTSPreferences {
    private enum Keys {
        static let engineMode = "tts_engine_mode"
        static let voiceId = "tts_preferred_voice"
        static let rate = "tts_rate"
        static let pitch = "tts_pitch"
        static let customPreset = "tts_custom_preset"
        static let customEndpoint = "tts_custom_endpoint"
        static let customModel = "tts_custom_model"
        static let customVoice = "tts_custom_voice"
        static let customSpeed = "tts_custom_speed"
    }

    private var defaults: UserDefaults { .standard }

    var engineMode: TTSEngineMode {
        get { defaults.string(forKey: Keys.engineMode).flatMap(TTSEngineMode.init(rawValue:)) ?? .system }
        set { defaults.set(newValue.rawValue, forKey: Keys.engineMode) }
    }

    var voiceId: String? {
        get { defaults.string(forKey: Keys.voiceId).flatMap { $0.isEmpty ? nil : $0 } }
        set { defaults.set(newValue, forKey: Keys.voiceId) }
    }

    var rate: Float {
        get { let v = defaults.float(forKey: Keys.rate); return v == 0 ? AVSpeechUtteranceDefaultSpeechRate : v }
        set { defaults.set(newValue, forKey: Keys.rate) }
    }

    var pitch: Float {
        get { let v = defaults.float(forKey: Keys.pitch); return v == 0 ? 1.0 : v }
        set { defaults.set(newValue, forKey: Keys.pitch) }
    }

    var customPreset: CustomTTSProviderPreset {
        get {
            if let saved = defaults.string(forKey: Keys.customPreset).flatMap(CustomTTSProviderPreset.init(rawValue:)) {
                return saved
            }
            let isChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
            return isChinese ? .siliconFlow : .openai
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.customPreset) }
    }

    var customEndpoint: String {
        get { defaults.string(forKey: Keys.customEndpoint) ?? customPreset.defaultEndpoint }
        set { defaults.set(newValue, forKey: Keys.customEndpoint) }
    }

    var customModel: String {
        get { defaults.string(forKey: Keys.customModel) ?? customPreset.defaultModel }
        set { defaults.set(newValue, forKey: Keys.customModel) }
    }

    var customVoice: String {
        get { defaults.string(forKey: Keys.customVoice) ?? customPreset.defaultVoice }
        set { defaults.set(newValue, forKey: Keys.customVoice) }
    }

    var customSpeed: Double {
        get {
            let v = defaults.double(forKey: Keys.customSpeed)
            return v == 0 ? 1.0 : min(max(v, 0.5), 2.0)
        }
        set { defaults.set(min(max(newValue, 0.5), 2.0), forKey: Keys.customSpeed) }
    }

    var customAPIKey: String {
        get { CustomTTSKeychain.loadAPIKey() }
        set { CustomTTSKeychain.saveAPIKey(newValue) }
    }

    var customConfig: CustomTTSConfiguration {
        get {
            CustomTTSConfiguration(
                preset: customPreset,
                endpoint: customEndpoint,
                model: customModel,
                voice: customVoice,
                speed: customSpeed,
                apiKey: customAPIKey
            )
        }
        set {
            customPreset = newValue.preset
            customEndpoint = newValue.endpoint
            customModel = newValue.model
            customVoice = newValue.voice
            customSpeed = newValue.speed
            customAPIKey = newValue.apiKey
        }
    }

    var readiumConfig: PublicationSpeechSynthesizer.Configuration {
        var config = PublicationSpeechSynthesizer.Configuration()
        if let id = voiceId {
            config.voiceIdentifier = id
            if let voice = AVSpeechSynthesisVoice(identifier: id) {
                config.defaultLanguage = Language(code: .bcp47(voice.language))
            }
        }
        return config
    }
}

// MARK: - OpenAI-Compatible Custom TTS Client & Audio Player

enum CustomAPITTSError: LocalizedError {
    case invalidEndpoint
    case missingAPIKey
    case emptyAudio
    case serverError(statusCode: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return NSLocalizedString("tts_custom_error_endpoint", comment: "")
        case .missingAPIKey:
            return NSLocalizedString("tts_custom_error_key", comment: "")
        case .emptyAudio:
            return NSLocalizedString("tts_custom_error_empty", comment: "")
        case let .serverError(statusCode, message):
            if let message, !message.isEmpty {
                return "HTTP \(statusCode): \(message)"
            }
            return "HTTP \(statusCode)"
        }
    }
}

enum CustomAPITTSClient {
    /// Normalizes a user-entered base URL or full speech endpoint.
    /// e.g. `https://api.openai.com/v1` -> `https://api.openai.com/v1/audio/speech`
    static func normalizedSpeechURL(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme, (scheme == "https" || scheme == "http"), url.host != nil else {
            return nil
        }
        let path = url.path.lowercased()
        if path.isEmpty || path == "/v1" {
            return url.appendingPathComponent("audio/speech")
        }
        return url
    }

    static func buildRequest(text: String, config: CustomTTSConfiguration) throws -> URLRequest {
        guard let url = normalizedSpeechURL(from: config.endpoint) else {
            throw CustomAPITTSError.invalidEndpoint
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.preset.requiresAPIKey && apiKey.isEmpty {
            throw CustomAPITTSError.missingAPIKey
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice = config.voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedSpeed = min(max(config.speed, 0.5), 2.0)

        let payload: [String: Any]
        if config.preset == .fishAudio && url.path.lowercased().hasSuffix("/v1/tts") {
            var dict: [String: Any] = [
                "text": text,
                "format": "mp3",
            ]
            if !voice.isEmpty && voice != "default" {
                dict["reference_id"] = voice
            }
            payload = dict
            if !model.isEmpty {
                request.setValue(model, forHTTPHeaderField: "model")
            }
        } else {
            payload = [
                "model": model.isEmpty ? "tts-1" : model,
                "input": text,
                "voice": voice.isEmpty ? "alloy" : voice,
                "speed": clampedSpeed,
                "response_format": "mp3",
            ]
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    static func synthesize(text: String, config: CustomTTSConfiguration, session: URLSession = .shared) async throws -> Data {
        let request = try buildRequest(text: text, config: config)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CustomAPITTSError.emptyAudio
        }
        guard (200...299).contains(http.statusCode) else {
            let serverMsg = extractErrorMessage(from: data)
            throw CustomAPITTSError.serverError(statusCode: http.statusCode, message: serverMsg)
        }
        guard !data.isEmpty else {
            throw CustomAPITTSError.emptyAudio
        }
        return data
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return String(msg.prefix(160))
            }
            if let msg = json["message"] as? String {
                return String(msg.prefix(160))
            }
            if let detail = json["detail"] as? String {
                return String(detail.prefix(160))
            }
        }
        if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return String(raw.prefix(160))
        }
        return nil
    }
}

/// Plays synthesized audio data asynchronously with full Swift Concurrency cancellation support.
final class CustomTTSAudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var continuation: CheckedContinuation<Void, Error>?
    private let lock = NSLock()

    func play(data: Data) async throws {
        stop()
        let audioPlayer = try AVAudioPlayer(data: data)
        audioPlayer.delegate = self
        audioPlayer.prepareToPlay()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                lock.lock()
                self.player = audioPlayer
                self.continuation = cont
                let started = audioPlayer.play()
                if !started {
                    self.player = nil
                    self.continuation = nil
                    lock.unlock()
                    cont.resume(throwing: CustomAPITTSError.emptyAudio)
                    return
                }
                lock.unlock()
            }
        } onCancel: { [weak self] in
            self?.stop()
        }
    }

    func stop() {
        lock.lock()
        let currentPlayer = player
        let currentCont = continuation
        player = nil
        continuation = nil
        lock.unlock()

        currentPlayer?.stop()
        currentCont?.resume(throwing: CancellationError())
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        lock.lock()
        let currentCont = continuation
        self.player = nil
        self.continuation = nil
        lock.unlock()
        currentCont?.resume(returning: ())
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        lock.lock()
        let currentCont = continuation
        self.player = nil
        self.continuation = nil
        lock.unlock()
        currentCont?.resume(throwing: error ?? CustomAPITTSError.emptyAudio)
    }
}
