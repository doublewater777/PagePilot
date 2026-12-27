//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import os
import UIKit

public struct PostHogConfiguration {
    public var apiKey: String?
    public var host: URL
    public var isEnabled: Bool
    public var debugLogging: Bool

    public static let defaultHost = URL(string: "https://us.i.posthog.com")!

    public init(apiKey: String? = nil, host: URL = defaultHost, isEnabled: Bool = true, debugLogging: Bool = true) {
        self.apiKey = apiKey
        self.host = host
        self.isEnabled = isEnabled
        self.debugLogging = debugLogging
    }

    public static func isRunningUnderUnitTests(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    public static func resolveFromEnvironment(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundle: Bundle = .main,
        isRunningUnitTests: Bool? = nil
    ) -> PostHogConfiguration {
        func value(_ envKey: String, _ plistKey: String) -> String? {
            let raw = environment[envKey] ?? (bundle.object(forInfoDictionaryKey: plistKey) as? String)
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
            return trimmed
        }
        let runningTests = isRunningUnitTests ?? isRunningUnderUnitTests(environment: environment)
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        return PostHogConfiguration(
            apiKey: value("POSTHOG_API_KEY", "PostHogAPIKey"),
            host: value("POSTHOG_HOST", "PostHogHost").flatMap(URL.init(string:)) ?? defaultHost,
            isEnabled: !runningTests,
            debugLogging: isDebug
        )
    }
}

/// Lightweight PostHog Capture API client (`https://posthog.com/docs/api/capture`).
public final class PostHogAnalytics {
    public static let shared = PostHogAnalytics()
    private static let logger = Logger(subsystem: "com.panyang.PagePilot", category: "PostHog")
    private static let distinctIdKey = "com.panyang.pagepilot.posthog.distinct_id"

    public private(set) var configuration: PostHogConfiguration
    public var session: URLSession

    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "com.panyang.pagepilot.posthog", qos: .utility)
    private let userDefaults: UserDefaults

    public init(
        configuration: PostHogConfiguration = .resolveFromEnvironment(),
        session: URLSession = .shared,
        userDefaults: UserDefaults = .standard
    ) {
        self.configuration = configuration
        self.session = session
        self.userDefaults = userDefaults
    }

    public static func configure(with config: PostHogConfiguration? = nil) {
        if let config { shared.configuration = config }
        guard shared.configuration.isEnabled else { shared.stopObserving(); return }
        shared.startObserving()
        #if DEBUG
        let msg = shared.configuration.apiKey == nil
            ? "[PostHog] Initialized in simulated/debug mode (no API key configured). Events will be logged locally."
            : "[PostHog] Initialized with host: \(shared.configuration.host.absoluteString)"
        print(msg)
        Self.logger.notice("\(msg, privacy: .public)")
        #endif
    }

    public func updateConfiguration(_ config: PostHogConfiguration) { configuration = config }

    public var distinctId: String {
        if let existing = userDefaults.string(forKey: Self.distinctIdKey) { return existing }
        let generated = UUID().uuidString
        userDefaults.set(generated, forKey: Self.distinctIdKey)
        return generated
    }

    public func identify(distinctId: String, userProperties: [String: Any]? = nil) {
        userDefaults.set(distinctId, forKey: Self.distinctIdKey)
        capture("$identify", properties: userProperties.map { ["$set": $0] } ?? [:])
    }

    public func reset() { userDefaults.removeObject(forKey: Self.distinctIdKey) }

    public func startObserving() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .analyticsEventLogged, object: nil, queue: nil) { [weak self] notification in
            guard let self, let userInfo = notification.userInfo,
                  let eventName = userInfo["event_name"] as? String else { return }
            self.capture(eventName, properties: userInfo["parameters"] as? [String: Any] ?? [:])
        }
    }

    public func stopObserving() {
        if let obs = observer { NotificationCenter.default.removeObserver(obs); observer = nil }
    }

    public func capture(_ event: String, properties: [String: Any]? = nil) {
        guard configuration.isEnabled else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let defaults = self.defaultProperties()
            self.queue.async { [weak self] in
                self?.sendEvent(name: event, customProperties: properties ?? [:], defaults: defaults)
            }
        }
    }

    public func screen(_ title: String, properties: [String: Any]? = nil) {
        var props = properties ?? [:]
        props["$screen_name"] = title
        capture("$screen", properties: props)
    }

    public func recordPostureChange(size: CGSize) {
        var properties: [String: Any] = [
            "width": size.width,
            "height": size.height,
            "aspect_ratio": size.height > 0 ? size.width / size.height : 0,
        ]
        if let state = Self.duoState(for: size) { properties["duo_state"] = state }
        capture("duo_posture_changed", properties: properties)
    }

    @discardableResult
    public func sendTestEvent(context: String = "manual_check") -> String {
        let testId = UUID().uuidString
        capture("posthog_test_event", properties: [
            "test_id": testId,
            "test_context": context,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ])
        return testId
    }

    // MARK: - Private Payload & Dispatch

    private static func duoState(for size: CGSize) -> String? {
        let (w, h) = (size.width, size.height)
        if (w == 669 && h == 951) || (w == 951 && h == 669) { return "unfolded" }
        if (w == 466 && h == 678) || (w == 678 && h == 466) { return "folded" }
        return nil
    }

    private func sendEvent(name: String, customProperties: [String: Any], defaults: [String: Any]) {
        let allProperties = defaults.merging(customProperties) { _, custom in custom }
        let payload: [String: Any] = [
            "api_key": configuration.apiKey ?? "simulated_key",
            "event": name,
            "distinct_id": distinctId,
            "properties": allProperties,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]

        if configuration.debugLogging {
            let mode = configuration.apiKey != nil ? "Live" : "Simulated"
            let logMsg = "[\(mode)] Captured '\(name)' with \(allProperties.count) properties: \(allProperties)"
            print("[PostHog] \(logMsg)")
            Self.logger.notice("[PostHog] \(logMsg, privacy: .public)")
        }

        guard let apiKey = configuration.apiKey, !apiKey.isEmpty else { return }
        guard JSONSerialization.isValidJSONObject(payload) else {
            Self.logger.error("Dropped PostHog event with invalid JSON properties: \(name)")
            return
        }

        var captureUrl = configuration.host
        if !captureUrl.path.hasSuffix("/capture/") && !captureUrl.path.hasSuffix("/capture") {
            captureUrl = captureUrl.appendingPathComponent("capture/")
        }

        var request = URLRequest(url: captureUrl)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        } catch {
            print("[PostHog] Error serializing payload for '\(name)': \(error)")
            return
        }

        session.dataTask(with: request) { data, response, error in
            if let error {
                print("[PostHog] Network error capturing '\(name)': \(error.localizedDescription)")
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                print("[PostHog] HTTP \(http.statusCode) error capturing '\(name)': \(body)")
            } else {
                #if DEBUG
                print("[PostHog] Successfully dispatched '\(name)' to PostHog.")
                #endif
            }
        }.resume()
    }

    @MainActor
    private func defaultProperties() -> [String: Any] {
        let screenBounds = DuoLayoutPolicy.activeDisplayScreen()?.bounds ?? .zero
        var props: [String: Any] = [
            "$lib": "posthog-ios-light",
            "$lib_version": "1.0.0",
            "$os": "iOS",
            "$os_version": UIDevice.current.systemVersion,
            "$device_id": distinctId,
            "$device_model": UIDevice.current.model,
            "$screen_width": screenBounds.width,
            "$screen_height": screenBounds.height,
            "is_duo": UIDevice.current.name.localizedCaseInsensitiveContains("Duo") || Self.duoState(for: screenBounds.size) != nil,
        ]
        if let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String { props["$app_version"] = appVersion }
        if let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String { props["$app_build"] = buildNumber }

        // Read Paywall A/B cohort directly from UserDefaults without touching ProPurchaseManager.shared.
        let keys = PaywallExperimentStore.Keys.self
        let override = userDefaults.string(forKey: keys.overrideMode).flatMap(PaywallExperimentOverride.init(rawValue:)) ?? .automatic
        let remote = userDefaults.string(forKey: keys.remoteVariant).flatMap(PaywallExperimentVariant.init(rawValue:))
        let persisted = userDefaults.string(forKey: keys.assignedVariant).flatMap(PaywallExperimentVariant.init(rawValue:))
        let resolvedVariant: PaywallExperimentVariant? = override.forcedVariant
            ?? remote
            ?? (PaywallExperimentPolicy.isLocalSplitEnabled ? persisted : (persisted != nil ? .traditional : nil))
        if let variant = resolvedVariant {
            let storedDuration = userDefaults.double(forKey: keys.remoteDurationSeconds)
            let offerState = PaywallExperimentPolicy.evaluateOfferState(
                variant: variant,
                hasPaidPro: userDefaults.bool(forKey: "entitlements_isPro"),
                hasPriorSubscription: false,
                isMarkedIneligible: userDefaults.bool(forKey: keys.offerIneligible),
                startedAt: userDefaults.object(forKey: keys.offerStartedAt) as? Date,
                duration: storedDuration >= 60 ? storedDuration : PaywallExperimentPolicy.defaultSpecialOfferDuration
            )
            props["paywall_experiment_id"] = PaywallExperimentPolicy.experimentID
            props["paywall_ab_variant"] = variant.rawValue
            props["welcome_offer_state"] = offerState.analyticsValue
        }
        return props
    }
}
