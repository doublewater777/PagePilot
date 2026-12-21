//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation

/// Bridges the Reader's active reading-session lifecycle into the Watch application context.
/// A per-process token ensures an interrupted session is never treated as active after relaunch.
enum WatchReadingSessionContext {
    enum Keys {
        static let isActive = "readingSessionActive"
        static let startedAt = "readingSessionStartedAt"
        static let startProgress = "readingSessionStartProgress"
    }

    private enum StorageKeys {
        static let isActive = "watch_reading_session_active"
        static let startedAt = "watch_reading_session_started_at"
        static let startProgress = "watch_reading_session_start_progress"
        static let processToken = "watch_reading_session_process_token"
    }

    private static let defaults = UserDefaults.standard
    private static let processToken = UUID().uuidString

    private static var isActiveInCurrentProcess: Bool {
        defaults.string(forKey: StorageKeys.processToken) == processToken && defaults.bool(forKey: StorageKeys.isActive)
    }

    static var contextValues: [String: Any] {
        let active = isActiveInCurrentProcess
        if active {
            let service = WatchPageTurnService.shared
            refreshLiveActivity(title: service.currentBookTitle, progression: service.currentBookProgress)
        }
        return [
            Keys.isActive: active,
            Keys.startedAt: active ? defaults.double(forKey: StorageKeys.startedAt) : 0.0,
            Keys.startProgress: active ? defaults.double(forKey: StorageKeys.startProgress) : 0.0,
        ]
    }

    /// Starts a Watch-visible session only for a visual Reader (audiobooks intentionally no-op).
    static func begin(at startDate: Date, progression: Double) {
        let service = WatchPageTurnService.shared
        guard service.isReaderReady else { return }
        defaults.set(true, forKey: StorageKeys.isActive)
        defaults.set(startDate.timeIntervalSince1970, forKey: StorageKeys.startedAt)
        defaults.set(clampProgress(progression), forKey: StorageKeys.startProgress)
        defaults.set(processToken, forKey: StorageKeys.processToken)
        refreshLiveActivity(title: service.currentBookTitle, progression: progression)
        publishCurrentReaderContext()
    }

    static func end() {
        guard isActiveInCurrentProcess else { return }
        let startedAt = Date(timeIntervalSince1970: defaults.double(forKey: StorageKeys.startedAt))
        defaults.set(false, forKey: StorageKeys.isActive)
        defaults.removeObject(forKey: StorageKeys.startedAt)
        defaults.removeObject(forKey: StorageKeys.startProgress)
        defaults.removeObject(forKey: StorageKeys.processToken)
        Task { @MainActor in await ReadingLiveActivityCoordinator.shared.end(startedAt: startedAt) }
        publishCurrentReaderContext()
    }

    private static func refreshLiveActivity(title: String, progression: Double) {
        guard isActiveInCurrentProcess else { return }
        let startedAt = Date(timeIntervalSince1970: defaults.double(forKey: StorageKeys.startedAt))
        let progression = clampProgress(progression)
        Task { @MainActor in
            guard isActiveInCurrentProcess,
                  defaults.double(forKey: StorageKeys.startedAt) == startedAt.timeIntervalSince1970 else { return }
            await ReadingLiveActivityCoordinator.shared.sync(title: title, progression: progression, startedAt: startedAt)
        }
    }

    private static func publishCurrentReaderContext() {
        let service = WatchPageTurnService.shared
        service.updateProgress(title: service.currentBookTitle, progression: service.currentBookProgress)
    }

    private static func clampProgress(_ value: Double) -> Double { min(max(value, 0.0), 1.0) }
}
