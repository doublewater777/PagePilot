//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import WatchConnectivity

/// Persisted settings for Apple Watch page turn behavior, synced via WCSession application context.
struct WatchPageTurnSettings {
    private enum Keys {
        static let controlTarget = "watch_control_target"
        static let defaultTargetMigration = "watch_default_target_iphone_migrated"
        static let doubleTapPageTurn = "watch_double_tap_page_turn"
        static let remoteControlStyle = RemoteTurnControlStyle.userDefaultsKey
    }

    enum ControlTarget: String, CaseIterable, Identifiable {
        case iPhone = "iphone"
        case iPad = "ipad"
        var id: String { rawValue }
        var localizedName: String { meL10n(self == .iPad ? "watch_target_ipad" : "watch_target_iphone") }
    }

    private var defaults: UserDefaults { .standard }

    init() {}

    var controlTarget: ControlTarget {
        get { defaults.string(forKey: Keys.controlTarget).flatMap(ControlTarget.init(rawValue:)) ?? .iPhone }
        set { defaults.set(newValue.rawValue, forKey: Keys.controlTarget) }
    }

    var doubleTapPageTurn: Bool {
        get { defaults.object(forKey: Keys.doubleTapPageTurn) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.doubleTapPageTurn) }
    }

    var remoteControlStyle: RemoteTurnControlStyle {
        get { defaults.string(forKey: Keys.remoteControlStyle).flatMap(RemoteTurnControlStyle.init(rawValue:)) ?? .blindTap }
        set { defaults.set(newValue.rawValue, forKey: Keys.remoteControlStyle) }
    }

    var crownSensitivity: Double { WatchCrownTurnAccumulator.defaultBaseThreshold }

    var watchContext: [String: Any] {
        var context: [String: Any] = [
            Keys.controlTarget: controlTarget.rawValue,
            Keys.doubleTapPageTurn: doubleTapPageTurn,
            RemoteTurnControlStyle.watchContextKey: remoteControlStyle.rawValue,
        ]
        context.merge(WatchReadingSessionContext.contextValues) { _, newValue in newValue }
        return context
    }

    func syncToWatch() {
        guard WCSession.isSupported(),
              WCSession.default.activationState == .activated,
              WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled else { return }
        do {
            try WCSession.default.updateApplicationContext(watchContext)
        } catch let error as WCError where error.code == .watchAppNotInstalled {
            // Expected when the Watch app is not installed; ignore.
        } catch {
            print("WatchPageTurnSettings: Failed to sync to watch: \(error)")
        }
    }

    static func migrateDefaultTargetIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Keys.defaultTargetMigration) else { return }
        let rawTarget = defaults.string(forKey: Keys.controlTarget)
        if rawTarget == nil || rawTarget == ControlTarget.iPad.rawValue {
            defaults.set(ControlTarget.iPhone.rawValue, forKey: Keys.controlTarget)
        }
        defaults.set(true, forKey: Keys.defaultTargetMigration)
    }
}
