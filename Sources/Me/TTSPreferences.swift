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

struct TTSCuratedVoice: Identifiable, Hashable {
    let id: String
    let label: String
}

enum CustomTTSProviderPreset: String, CaseIterable, Identifiable {
    case azure
    case volcengine
    case google
    case elevenLabs
    case openai
    case siliconFlow
    case minimax
    case zhipu
    case fishAudio
    case deepgram

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .azure: return NSLocalizedString("tts_provider_name_azure", comment: "")
        case .volcengine: return NSLocalizedString("tts_provider_name_volcengine", comment: "")
        case .google: return "Google"
        case .elevenLabs: return "ElevenLabs"
        case .openai: return "OpenAI"
        case .siliconFlow: return NSLocalizedString("tts_provider_name_siliconflow", comment: "")
        case .minimax: return "MiniMax"
        case .zhipu: return NSLocalizedString("tts_provider_name_zhipu", comment: "")
        case .fishAudio: return "Fish Audio"
        case .deepgram: return "Deepgram"
        }
    }

    var shortTagline: String {
        switch self {
        case .azure: return NSLocalizedString("tts_provider_tag_azure", comment: "")
        case .volcengine: return NSLocalizedString("tts_provider_tag_volcengine", comment: "")
        case .google: return NSLocalizedString("tts_provider_tag_google", comment: "")
        case .elevenLabs: return NSLocalizedString("tts_provider_tag_elevenlabs", comment: "")
        case .openai: return NSLocalizedString("tts_provider_tag_openai", comment: "")
        case .siliconFlow: return NSLocalizedString("tts_provider_tag_siliconflow", comment: "")
        case .minimax: return NSLocalizedString("tts_provider_tag_minimax", comment: "")
        case .zhipu: return NSLocalizedString("tts_provider_tag_zhipu", comment: "")
        case .fishAudio: return NSLocalizedString("tts_provider_tag_fish", comment: "")
        case .deepgram: return NSLocalizedString("tts_provider_tag_deepgram", comment: "")
        }
    }

    var consoleURL: URL {
        switch self {
        case .azure: return URL(string: "https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices")!
        case .volcengine: return URL(string: "https://console.volcengine.com/speech/service/8")!
        case .google: return URL(string: "https://console.cloud.google.com/apis/credentials")!
        case .elevenLabs: return URL(string: "https://elevenlabs.io/app/settings/api-keys")!
        case .openai: return URL(string: "https://platform.openai.com/api-keys")!
        case .siliconFlow: return URL(string: "https://cloud.siliconflow.cn/account/ak")!
        case .minimax: return URL(string: "https://platform.minimaxi.com/user-center/basic-information/interface-key")!
        case .zhipu: return URL(string: "https://bigmodel.cn/usercenter/proj-mgmt/apikeys")!
        case .fishAudio: return URL(string: "https://fish.audio/go-api/")!
        case .deepgram: return URL(string: "https://console.deepgram.com/")!
        }
    }

    var defaultEndpoint: String {
        switch self {
        case .azure: return "https://eastasia.tts.speech.microsoft.com/cognitiveservices/v1"
        case .volcengine: return "https://openspeech.bytedance.com/api/v1/tts"
        case .google: return "https://texttospeech.googleapis.com/v1/text:synthesize"
        case .elevenLabs: return "https://api.elevenlabs.io/v1/text-to-speech"
        case .openai: return "https://api.openai.com/v1/audio/speech"
        case .siliconFlow: return "https://api.siliconflow.cn/v1/audio/speech"
        case .minimax: return "https://api.minimax.chat/v1/t2a_v2"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4/audio/speech"
        case .fishAudio: return "https://api.fish.audio/v1/tts"
        case .deepgram: return "https://api.deepgram.com/v1/speak"
        }
    }

    var defaultModel: String {
        switch self {
        case .azure: return "neural"
        case .volcengine: return "volcano_tts"
        case .google: return "wavenet"
        case .elevenLabs: return "eleven_multilingual_v2"
        case .openai: return "gpt-4o-mini-tts"
        case .siliconFlow: return "FunAudioLLM/CosyVoice2-0.5B"
        case .minimax: return "speech-02-hd"
        case .zhipu: return "glm-tts"
        case .fishAudio: return "speech-1.6"
        case .deepgram: return "aura-2"
        }
    }

    static let azureRegions: [(id: String, label: String)] = [
        ("eastasia", "East Asia (香港/东亚)"),
        ("southeastasia", "Southeast Asia (新加坡)"),
        ("japaneast", "Japan East (东京)"),
        ("eastus", "East US (美东)"),
        ("westus2", "West US 2 (美西)"),
        ("westeurope", "West Europe (西欧)"),
    ]

    var curatedVoices: [TTSCuratedVoice] {
        switch self {
        case .azure:
            return [
                .init(id: "zh-CN-XiaoxiaoNeural", label: "晓晓 · 温暖自然"),
                .init(id: "zh-CN-YunxiNeural", label: "云希 · 阳光男声"),
                .init(id: "zh-CN-YunjianNeural", label: "云健 · 磁性有声书"),
                .init(id: "zh-CN-XiaoyiNeural", label: "晓伊 · 灵动女声"),
                .init(id: "zh-CN-YunyangNeural", label: "云扬 · 专业播音"),
                .init(id: "en-US-AvaMultilingualNeural", label: "Ava · 多语种自然"),
                .init(id: "en-US-AndrewMultilingualNeural", label: "Andrew · 沉稳男声"),
            ]
        case .volcengine:
            return [
                .init(id: "BV700_V2_streaming", label: "灿灿 · 温暖女声"),
                .init(id: "BV701_streaming", label: "擎苍 · 磁性叙事"),
                .init(id: "BV001_streaming", label: "通用女声"),
                .init(id: "BV002_streaming", label: "通用男声"),
                .init(id: "BV102_streaming", label: "儒雅青年"),
                .init(id: "BV115_streaming", label: "古风少御"),
            ]
        case .google:
            return [
                .init(id: "cmn-CN-Wavenet-A", label: "中文女声 A · WaveNet"),
                .init(id: "cmn-CN-Wavenet-B", label: "中文男声 B · WaveNet"),
                .init(id: "cmn-CN-Wavenet-C", label: "中文男声 C · WaveNet"),
                .init(id: "cmn-CN-Wavenet-D", label: "中文女声 D · WaveNet"),
                .init(id: "en-US-Journey-F", label: "Journey · 自然女声"),
                .init(id: "en-US-Journey-D", label: "Journey · 沉稳男声"),
            ]
        case .elevenLabs:
            return [
                .init(id: "21m00Tcm4TlvDq8ikWAM", label: "Rachel · 温暖叙事"),
                .init(id: "EXAVITQu4vr4xnSDxMaL", label: "Sarah · 自然柔和"),
                .init(id: "pNInz6obpgDQGcFmaJgB", label: "Adam · 沉稳男声"),
                .init(id: "ErXwobaYiN019PkySvjV", label: "Antoni · 清晰男声"),
                .init(id: "AZnzlk1XvdvUeBnXmlld", label: "Domi · 表现力女声"),
            ]
        case .openai:
            return [
                .init(id: "alloy", label: "Alloy · 均衡中性"),
                .init(id: "nova", label: "Nova · 温暖女声"),
                .init(id: "onyx", label: "Onyx · 低沉男声"),
                .init(id: "coral", label: "Coral · 亲切女声"),
                .init(id: "ash", label: "Ash · 沉静男声"),
                .init(id: "sage", label: "Sage · 舒缓知性"),
                .init(id: "echo", label: "Echo · 清朗男声"),
                .init(id: "shimmer", label: "Shimmer · 柔和女声"),
            ]
        case .siliconFlow:
            return [
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:alex", label: "Alex · 沉稳男声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:anna", label: "Anna · 温柔女声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:bella", label: "Bella · 灵动女声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:benjamin", label: "Benjamin · 低沉男声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:charles", label: "Charles · 磁性男声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:claire", label: "Claire · 知性女声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:david", label: "David · 叙事男声"),
                .init(id: "FunAudioLLM/CosyVoice2-0.5B:diana", label: "Diana · 清澈女声"),
            ]
        case .minimax:
            return [
                .init(id: "audiobook_male_1", label: "有声书男声"),
                .init(id: "audiobook_female_1", label: "有声书女声"),
                .init(id: "presenter_male", label: "磁性播音男"),
                .init(id: "presenter_female", label: "知性播音女"),
                .init(id: "male-qn-qingse", label: "青涩青年"),
                .init(id: "female-shaonv", label: "温柔少女"),
                .init(id: "female-yujie", label: "知性御姐"),
            ]
        case .zhipu:
            return [
                .init(id: "tongtong", label: "彤彤 · 温暖女声"),
                .init(id: "chuichui", label: "锤锤 · 沉稳男声"),
                .init(id: "xiaochen", label: "小陈 · 自然男声"),
                .init(id: "jam", label: "Jam · 清亮男声"),
                .init(id: "kazi", label: "Kazi · 活力女声"),
                .init(id: "douji", label: "豆几 · 软萌女声"),
            ]
        case .fishAudio:
            return [
                .init(id: "default", label: "默认自然音色"),
            ]
        case .deepgram:
            return [
                .init(id: "aura-2-thalia-en", label: "Thalia · 清晰自然"),
                .init(id: "aura-2-orpheus-en", label: "Orpheus · 磁性男声"),
                .init(id: "aura-2-luna-en", label: "Luna · 柔和女声"),
                .init(id: "aura-2-apollo-en", label: "Apollo · 沉稳叙事"),
            ]
        }
    }

    var defaultVoice: String { curatedVoices.first?.id ?? "alloy" }
    var suggestedModels: [String] { [defaultModel] }
    var suggestedVoices: [String] { curatedVoices.map(\.id) }
    var requiresAPIKey: Bool { true }
    var needsAzureRegion: Bool { self == .azure }
    var needsVolcAppID: Bool { self == .volcengine }

    func voiceDisplayName(for voiceID: String) -> String {
        if let matched = curatedVoices.first(where: { $0.id == voiceID }) {
            return matched.label
        }
        return curatedVoices.first?.label ?? voiceID
    }
}

struct CustomTTSConfiguration: Equatable {
    var preset: CustomTTSProviderPreset
    var endpoint: String
    var model: String
    var voice: String
    var speed: Double
    var apiKey: String
    var azureRegion: String = "eastasia"
    var volcAppID: String = ""

    var isReady: Bool {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return false }
        if preset == .volcengine {
            return !volcAppID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }
}

/// Secure per-provider Keychain storage so switching between TTS providers keeps each key intact.
enum CustomTTSKeychain {
    private static let service = "com.panyang.PagePilot.customTTS"
    private static let legacyAccount = "apiKey"

    private static func account(for preset: CustomTTSProviderPreset) -> String {
        "apiKey.\(preset.rawValue)"
    }

    static func loadAPIKey(for preset: CustomTTSProviderPreset) -> String {
        readAccount(account(for: preset)) ?? ""
    }

    static func saveAPIKey(_ key: String, for preset: CustomTTSProviderPreset) {
        writeAccount(key, account: account(for: preset))
    }

    static func hasAPIKey(for preset: CustomTTSProviderPreset) -> Bool {
        !loadAPIKey(for: preset).isEmpty
    }

    static func loadAPIKey() -> String { readAccount(legacyAccount) ?? "" }
    static func saveAPIKey(_ key: String) { writeAccount(key, account: legacyAccount) }

    private static func readAccount(_ account: String) -> String? {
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
            return nil
        }
        return value
    }

    private static func writeAccount(_ key: String, account: String) {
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
        static let customVoicePrefix = "tts_provider_voice_"
        static let customSpeed = "tts_custom_speed"
        static let azureRegion = "tts_azure_region"
        static let volcAppID = "tts_volc_app_id"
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
            return isChinese ? .azure : .openai
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.customPreset) }
    }

    var azureRegion: String {
        get { defaults.string(forKey: Keys.azureRegion) ?? "eastasia" }
        set { defaults.set(newValue.isEmpty ? "eastasia" : newValue, forKey: Keys.azureRegion) }
    }

    var volcAppID: String {
        get { defaults.string(forKey: Keys.volcAppID) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.volcAppID) }
    }

    var customEndpoint: String { customPreset.defaultEndpoint }
    var customModel: String { customPreset.defaultModel }

    func savedVoice(for preset: CustomTTSProviderPreset) -> String {
        if let saved = defaults.string(forKey: Keys.customVoicePrefix + preset.rawValue),
           preset.curatedVoices.contains(where: { $0.id == saved }) {
            return saved
        }
        return preset.defaultVoice
    }

    func setSavedVoice(_ voice: String, for preset: CustomTTSProviderPreset) {
        defaults.set(voice, forKey: Keys.customVoicePrefix + preset.rawValue)
    }

    var customVoice: String {
        get { savedVoice(for: customPreset) }
        set { setSavedVoice(newValue, for: customPreset) }
    }

    var customSpeed: Double {
        get {
            let v = defaults.double(forKey: Keys.customSpeed)
            return v == 0 ? 1.0 : min(max(v, 0.5), 2.0)
        }
        set { defaults.set(min(max(newValue, 0.5), 2.0), forKey: Keys.customSpeed) }
    }

    var customAPIKey: String {
        get { CustomTTSKeychain.loadAPIKey(for: customPreset) }
        set { CustomTTSKeychain.saveAPIKey(newValue, for: customPreset) }
    }

    var customConfig: CustomTTSConfiguration {
        get {
            CustomTTSConfiguration(
                preset: customPreset,
                endpoint: customPreset.defaultEndpoint,
                model: customPreset.defaultModel,
                voice: customVoice,
                speed: customSpeed,
                apiKey: customAPIKey,
                azureRegion: azureRegion,
                volcAppID: volcAppID
            )
        }
        set {
            customPreset = newValue.preset
            setSavedVoice(newValue.voice, for: newValue.preset)
            customSpeed = newValue.speed
            azureRegion = newValue.azureRegion
            volcAppID = newValue.volcAppID
            CustomTTSKeychain.saveAPIKey(newValue.apiKey, for: newValue.preset)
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

// MARK: - Multi-Provider Cloud TTS Client & Audio Player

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
        if url.path.lowercased() == "/v1" {
            return url.appendingPathComponent("audio/speech")
        }
        return url
    }

    static func buildRequest(text: String, config: CustomTTSConfiguration) throws -> URLRequest {
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.preset.requiresAPIKey && apiKey.isEmpty {
            throw CustomAPITTSError.missingAPIKey
        }

        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? config.preset.defaultModel
            : config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice = config.voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? config.preset.defaultVoice
            : config.voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedSpeed = min(max(config.speed, 0.5), 2.0)

        switch config.preset {
        case .azure:
            let region = config.azureRegion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "eastasia" : config.azureRegion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: "https://\(region).tts.speech.microsoft.com/cognitiveservices/v1") else {
                throw CustomAPITTSError.invalidEndpoint
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue(apiKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
            request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
            request.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
            request.setValue("PagePilot-iOS", forHTTPHeaderField: "User-Agent")

            let langCode = voice.split(separator: "-").prefix(2).joined(separator: "-")
            let ratePct = Int(((clampedSpeed - 1.0) * 100).rounded())
            let rateString = ratePct >= 0 ? "+\(ratePct)%" : "\(ratePct)%"
            let escapedText = xmlEscape(text)
            let ssml = """
            <speak version='1.0' xml:lang='\(langCode.isEmpty ? "zh-CN" : langCode)'>\
            <voice name='\(voice)'><prosody rate='\(rateString)'>\(escapedText)</prosody></voice></speak>
            """
            request.httpBody = Data(ssml.utf8)
            return request

        case .volcengine:
            let appID = config.volcAppID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appID.isEmpty else { throw CustomAPITTSError.missingAPIKey }
            guard let url = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer;\(apiKey)", forHTTPHeaderField: "Authorization")
            let payload: [String: Any] = [
                "app": [
                    "appid": appID,
                    "token": apiKey,
                    "cluster": model,
                ],
                "user": ["uid": "pagepilot-reader"],
                "audio": [
                    "voice_type": voice,
                    "encoding": "mp3",
                    "speed_ratio": clampedSpeed,
                    "volume_ratio": 1.0,
                    "pitch_ratio": 1.0,
                ],
                "request": [
                    "reqid": UUID().uuidString,
                    "text": text,
                    "operation": "query",
                ],
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request

        case .google:
            guard let baseURL = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let url = components?.url else { throw CustomAPITTSError.invalidEndpoint }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let langCode = voice.split(separator: "-").prefix(2).joined(separator: "-")
            let payload: [String: Any] = [
                "input": ["text": text],
                "voice": [
                    "languageCode": langCode.isEmpty ? "cmn-CN" : langCode,
                    "name": voice,
                ],
                "audioConfig": [
                    "audioEncoding": "MP3",
                    "speakingRate": clampedSpeed,
                ],
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request

        case .elevenLabs:
            guard let baseURL = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            let encodedVoice = voice.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? voice
            let url = baseURL.appendingPathComponent(encodedVoice)
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
            request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
            let payload: [String: Any] = [
                "text": text,
                "model_id": model,
                "voice_settings": ["speed": clampedSpeed],
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request

        case .minimax:
            guard let url = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            let payload: [String: Any] = [
                "model": model,
                "text": text,
                "stream": false,
                "output_format": "hex",
                "voice_setting": [
                    "voice_id": voice,
                    "speed": clampedSpeed,
                    "vol": 1.0,
                    "pitch": 0,
                ],
                "audio_setting": [
                    "sample_rate": 32000,
                    "bitrate": 128000,
                    "format": "mp3",
                    "channel": 1,
                ],
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request

        case .fishAudio:
            guard let url = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue(model, forHTTPHeaderField: "model")
            var payload: [String: Any] = [
                "text": text,
                "format": "mp3",
                "prosody": ["speed": clampedSpeed],
            ]
            if voice != "default" {
                payload["reference_id"] = voice
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request

        case .deepgram:
            guard let baseURL = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "model", value: voice),
                URLQueryItem(name: "encoding", value: "mp3"),
            ]
            guard let url = components?.url else { throw CustomAPITTSError.invalidEndpoint }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
            return request

        case .siliconFlow, .zhipu, .openai:
            guard let url = normalizedSpeechURL(from: config.endpoint) else { throw CustomAPITTSError.invalidEndpoint }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 30
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            let payload: [String: Any] = [
                "model": model,
                "input": text,
                "voice": voice,
                "speed": clampedSpeed,
                "response_format": "mp3",
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request
        }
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
        switch config.preset {
        case .minimax:
            return try decodeMiniMaxAudio(from: data)
        case .volcengine:
            return try decodeVolcengineAudio(from: data)
        case .google:
            return try decodeGoogleAudio(from: data)
        default:
            guard !data.isEmpty else { throw CustomAPITTSError.emptyAudio }
            return data
        }
    }

    static func decodeVolcengineAudio(from data: Data) throws -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CustomAPITTSError.emptyAudio
        }
        if let code = json["code"] as? Int, code != 3000 {
            throw CustomAPITTSError.serverError(statusCode: code, message: json["message"] as? String)
        }
        guard let b64 = json["data"] as? String, let audio = Data(base64Encoded: b64), !audio.isEmpty else {
            throw CustomAPITTSError.emptyAudio
        }
        return audio
    }

    static func decodeGoogleAudio(from data: Data) throws -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let b64 = json["audioContent"] as? String,
              let audio = Data(base64Encoded: b64), !audio.isEmpty else {
            throw CustomAPITTSError.emptyAudio
        }
        return audio
    }

    static func decodeMiniMaxAudio(from data: Data) throws -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CustomAPITTSError.emptyAudio
        }
        if let baseResp = json["base_resp"] as? [String: Any],
           let code = baseResp["status_code"] as? Int, code != 0 {
            throw CustomAPITTSError.serverError(statusCode: code, message: baseResp["status_msg"] as? String)
        }
        guard let payload = json["data"] as? [String: Any],
              let hexString = payload["audio"] as? String,
              let audioData = decodeHexString(hexString),
              !audioData.isEmpty else {
            throw CustomAPITTSError.emptyAudio
        }
        return audioData
    }

    static func decodeHexString(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0, !chars.isEmpty else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            bytes.append((hi << 4) | lo)
            i += 2
        }
        return Data(bytes)
    }

    private static func xmlEscape(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return String(msg.prefix(160))
            }
            if let detail = json["detail"] as? [String: Any], let msg = detail["message"] as? String {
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
                if Task.isCancelled {
                    lock.unlock()
                    cont.resume(throwing: CancellationError())
                    return
                }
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
