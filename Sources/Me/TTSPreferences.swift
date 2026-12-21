//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import AVFoundation
import Foundation
import ReadiumNavigator
import ReadiumShared

/// Single source of truth for user-selected TTS preferences stored in UserDefaults.
struct TTSPreferences {
    private enum Keys {
        static let voiceId = "tts_preferred_voice"
        static let rate = "tts_rate"
        static let pitch = "tts_pitch"
    }

    private var defaults: UserDefaults { .standard }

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
