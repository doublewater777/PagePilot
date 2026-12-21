//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import Security

// MARK: - Experiment Variant & Developer Override

enum PaywallExperimentVariant: String, CaseIterable, Identifiable, Codable, Sendable {
    case traditional = "traditional"
    case halfDayNoTrial = "half_day_no_trial"

    var id: String { rawValue }
    var prefersNoTrialPaywall: Bool { self == .halfDayNoTrial }
    var grantsHalfDayPass: Bool { self == .halfDayNoTrial }

    static func from(metadataValue: Any?) -> PaywallExperimentVariant? {
        switch (metadataValue as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "traditional", "control", "trial", "standard": return .traditional
        case "half_day_no_trial", "half_day", "halfday", "no_trial": return .halfDayNoTrial
        default: return nil
        }
    }
}

enum PaywallExperimentOverride: String, CaseIterable, Identifiable, Sendable {
    case automatic = "auto"
    case traditional = "traditional"
    case halfDayNoTrial = "half_day_no_trial"

    var id: String { rawValue }

    var forcedVariant: PaywallExperimentVariant? {
        switch self {
        case .automatic: return nil
        case .traditional: return .traditional
        case .halfDayNoTrial: return .halfDayNoTrial
        }
    }

    var localizedTitle: String {
        switch self {
        case .automatic: return NSLocalizedString("paywall_ab_override_auto", comment: "")
        case .traditional: return NSLocalizedString("paywall_ab_override_traditional", comment: "")
        case .halfDayNoTrial: return NSLocalizedString("paywall_ab_override_half_day", comment: "")
        }
    }
}

// MARK: - 12-Hour Free Pro Pass State

enum HalfDayProPassState: Equatable, Sendable {
    case notApplicable, eligible
    case active(startedAt: Date, expiresAt: Date)
    case expired(startedAt: Date, endedAt: Date)

    var isActive: Bool { if case .active = self { return true }; return false }
    var isExpired: Bool { if case .expired = self { return true }; return false }
    var isEligible: Bool { if case .eligible = self { return true }; return false }

    var startedAt: Date? {
        switch self {
        case .active(let start, _), .expired(let start, _): return start
        case .notApplicable, .eligible: return nil
        }
    }

    var expiresAt: Date? {
        switch self {
        case .active(_, let end), .expired(_, let end): return end
        case .notApplicable, .eligible: return nil
        }
    }

    var analyticsValue: String {
        switch self {
        case .notApplicable: return "not_applicable"
        case .eligible: return "eligible"
        case .active: return "active"
        case .expired: return "expired"
        }
    }

    func remainingSeconds(at now: Date = Date()) -> Int {
        guard case .active(_, let expiresAt) = self else { return 0 }
        return max(0, Int(ceil(expiresAt.timeIntervalSince(now))))
    }

    func isEndingSoon(at now: Date = Date()) -> Bool {
        guard case .active(_, let expiresAt) = self else { return false }
        let remaining = expiresAt.timeIntervalSince(now)
        return remaining > 0 && remaining <= PaywallExperimentPolicy.endingSoonThreshold
    }

    func remainingTimeText(at now: Date = Date(), bundle: Bundle = .main) -> String? {
        let seconds = remainingSeconds(at: now)
        guard seconds > 0 else { return nil }
        let (value, unit) = seconds >= 3600
            ? (max(1, (seconds + 1800) / 3600), "hour")
            : (max(1, (seconds + 59) / 60), "minute")
        let key = "half_day_remaining_\(unit)\(value == 1 ? "_singular" : "s")"
        return String(format: bundle.localizedString(forKey: key, value: nil, table: nil), value)
    }
}

// MARK: - Pure Experiment & Pass Policy

enum PaywallExperimentPolicy {
    static let experimentID = "paywall_ab_half_day_v1"
    static let defaultHalfDayPassDuration: TimeInterval = 12 * 60 * 60
    static let endingSoonThreshold: TimeInterval = 2 * 60 * 60
    static let noTrialOfferingSuffix = "_notrial"
    static let defaultNoTrialOfferingID = "default_notrial"

    /// Stable FNV-1a 64-bit 50/50 split from an anonymous sticky seed.
    static func stableBucketVariant(seed: String, experimentID: String = experimentID) -> PaywallExperimentVariant {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in "\(experimentID):\(seed)".utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return (hash & 1) == 0 ? .traditional : .halfDayNoTrial
    }

    static func resolveVariant(
        override: PaywallExperimentOverride,
        remoteVariant: PaywallExperimentVariant?,
        persistedVariant: PaywallExperimentVariant?,
        seed: String
    ) -> PaywallExperimentVariant {
        override.forcedVariant ?? remoteVariant ?? persistedVariant ?? stableBucketVariant(seed: seed)
    }

    static func resolvedOfferingIdentifier(
        baseOfferingID: String?,
        variant: PaywallExperimentVariant,
        availableOfferingIDs: Set<String>
    ) -> String? {
        let base = baseOfferingID?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch variant {
        case .traditional:
            if let base, base.hasSuffix(noTrialOfferingSuffix) {
                let stripped = String(base.dropLast(noTrialOfferingSuffix.count))
                if !stripped.isEmpty, availableOfferingIDs.contains(stripped) { return stripped }
            }
            return base
        case .halfDayNoTrial:
            if let base, !base.isEmpty {
                if base.hasSuffix(noTrialOfferingSuffix), availableOfferingIDs.contains(base) { return base }
                let paired = base + noTrialOfferingSuffix
                if availableOfferingIDs.contains(paired) { return paired }
            }
            return availableOfferingIDs.contains(defaultNoTrialOfferingID) ? defaultNoTrialOfferingID : base
        }
    }

    static func evaluatePassState(
        variant: PaywallExperimentVariant,
        hasPaidPro: Bool,
        hasPriorSubscription: Bool,
        isMarkedIneligible: Bool,
        startedAt: Date?,
        duration: TimeInterval = defaultHalfDayPassDuration,
        now: Date = Date()
    ) -> HalfDayProPassState {
        guard variant.grantsHalfDayPass, !hasPaidPro, !hasPriorSubscription, !isMarkedIneligible else { return .notApplicable }
        guard let startedAt else { return .eligible }
        let expiresAt = startedAt.addingTimeInterval(max(60, duration))
        return now < expiresAt ? .active(startedAt: startedAt, expiresAt: expiresAt) : .expired(startedAt: startedAt, endedAt: expiresAt)
    }

    static func shouldShowActiveDeskBar(state: HalfDayProPassState, dismissedAt: Date?, now: Date = Date()) -> Bool {
        guard case .active(_, let expiresAt) = state, expiresAt > now else { return false }
        guard let dismissedAt else { return true }
        return expiresAt.timeIntervalSince(dismissedAt) > endingSoonThreshold && expiresAt.timeIntervalSince(now) <= endingSoonThreshold
    }

    static func shouldPresentExpiredPaywall(state: HalfDayProPassState, hasPaidPro: Bool, hasShownExpiredPaywall: Bool) -> Bool {
        state.isExpired && !hasPaidPro && !hasShownExpiredPaywall
    }

    static func remotePassDuration(from metadata: [String: Any]) -> TimeInterval? {
        let raw = metadata["free_pass_hours"]
        let hours = (raw as? Double)
            ?? (raw as? Int).map(Double.init)
            ?? (raw as? String).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return hours.flatMap { $0 > 0 ? $0 * 3600 : nil }
    }
}

// MARK: - Keychain Sync Bridge

private struct PaywallExperimentKeychainRecord: Codable, Equatable {
    var bucketSeed: String
    var assignedVariant: String?
    var passStartedAtEpoch: TimeInterval?
    var isIneligible: Bool
}

private enum PaywallExperimentKeychainBridge {
    private static func baseQuery(synchronizable: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.panyang.PagePilot.paywall_ab_v1",
            kSecAttrAccount as String: "experiment_state",
            kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
        ]
    }

    static func load() -> PaywallExperimentKeychainRecord? { query(synchronizable: true) ?? query(synchronizable: false) }

    static func save(_ record: PaywallExperimentKeychainRecord) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        if !upsert(data, synchronizable: true) { _ = upsert(data, synchronizable: false) }
    }

    static func deleteAll() {
        for sync in [true, false] { SecItemDelete(baseQuery(synchronizable: sync) as CFDictionary) }
    }

    private static func query(synchronizable: Bool) -> PaywallExperimentKeychainRecord? {
        var q = baseQuery(synchronizable: synchronizable)
        q[kSecReturnData as String] = kCFBooleanTrue!
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PaywallExperimentKeychainRecord.self, from: data)
    }

    @discardableResult
    private static func upsert(_ data: Data, synchronizable: Bool) -> Bool {
        let base = baseQuery(synchronizable: synchronizable)
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(base as CFDictionary, attrs as CFDictionary) == errSecSuccess { return true }
        return SecItemAdd(base.merging(attrs) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Stateful Experiment & Half-Day Pass Store

final class PaywallExperimentStore {
    enum Keys {
        static let bucketSeed = "pagepilot_paywall_ab_seed_v1"
        static let assignedVariant = "pagepilot_paywall_ab_variant_v1"
        static let overrideMode = "pagepilot_paywall_ab_override_v1"
        static let remoteVariant = "pagepilot_paywall_ab_remote_variant_v1"
        static let remoteDurationSeconds = "pagepilot_paywall_ab_remote_pass_seconds_v1"
        static let passStartedAt = "pagepilot_half_day_pass_started_at_v1"
        static let passIneligible = "pagepilot_half_day_pass_ineligible_v1"
        static let deskBarDismissedAt = "pagepilot_half_day_bar_dismissed_at_v1"
        static let expiredPaywallShown = "pagepilot_half_day_expired_paywall_shown_v1"
        static let assignmentLogged = "pagepilot_paywall_ab_assignment_logged_v1"
        static let passExpiredLogged = "pagepilot_half_day_pass_expired_logged_v1"

        static let passKeys = [passStartedAt, passIneligible, deskBarDismissedAt, expiredPaywallShown, passExpiredLogged]
        static let resetKeys = [assignedVariant, overrideMode, remoteVariant, remoteDurationSeconds, assignmentLogged] + passKeys
    }

    private let defaults: UserDefaults
    private let keychainEnabled: Bool
    private let nowProvider: () -> Date

    init(defaults: UserDefaults = .standard, keychainEnabled: Bool = true, nowProvider: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.keychainEnabled = keychainEnabled
        self.nowProvider = nowProvider
        reconcileWithKeychainIfNeeded()
    }

    private func setOrRemove(_ value: Any?, forKey key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func enumValue<T: RawRepresentable>(forKey key: String) -> T? where T.RawValue == String {
        defaults.string(forKey: key).flatMap(T.init(rawValue:))
    }

    // MARK: - Variant & Override

    var overrideMode: PaywallExperimentOverride {
        get { enumValue(forKey: Keys.overrideMode) ?? .automatic }
        set { setOrRemove(newValue == .automatic ? nil : newValue.rawValue, forKey: Keys.overrideMode) }
    }

    var remoteVariant: PaywallExperimentVariant? {
        get { enumValue(forKey: Keys.remoteVariant) }
        set { setOrRemove(newValue?.rawValue, forKey: Keys.remoteVariant) }
    }

    var persistedVariant: PaywallExperimentVariant? {
        get { enumValue(forKey: Keys.assignedVariant) }
        set { setOrRemove(newValue?.rawValue, forKey: Keys.assignedVariant); persistToKeychainIfNeeded() }
    }

    var bucketSeed: String {
        if let existing = defaults.string(forKey: Keys.bucketSeed), !existing.isEmpty { return existing }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: Keys.bucketSeed)
        persistToKeychainIfNeeded()
        return generated
    }

    var currentVariant: PaywallExperimentVariant {
        PaywallExperimentPolicy.resolveVariant(override: overrideMode, remoteVariant: remoteVariant, persistedVariant: persistedVariant, seed: bucketSeed)
    }

    var effectivePassDuration: TimeInterval {
        let stored = defaults.double(forKey: Keys.remoteDurationSeconds)
        return stored >= 60 ? stored : PaywallExperimentPolicy.defaultHalfDayPassDuration
    }

    @discardableResult
    func ensureAssignmentPersisted() -> (variant: PaywallExperimentVariant, shouldLogAssignment: Bool) {
        let resolved = currentVariant
        if overrideMode == .automatic, persistedVariant == nil { persistedVariant = resolved }
        let shouldLog = !defaults.bool(forKey: Keys.assignmentLogged)
        if shouldLog { defaults.set(true, forKey: Keys.assignmentLogged) }
        return (resolved, shouldLog)
    }

    func applyRemoteOfferingMetadata(_ metadata: [String: Any]) {
        remoteVariant = PaywallExperimentVariant.from(metadataValue: metadata["paywall_ab_variant"])
        setOrRemove(PaywallExperimentPolicy.remotePassDuration(from: metadata), forKey: Keys.remoteDurationSeconds)
    }

    // MARK: - 12-Hour Pass State

    var passStartedAt: Date? {
        get { defaults.object(forKey: Keys.passStartedAt) as? Date }
        set { setOrRemove(newValue, forKey: Keys.passStartedAt); persistToKeychainIfNeeded() }
    }

    var isIneligibleForPass: Bool {
        get { defaults.bool(forKey: Keys.passIneligible) }
        set { defaults.set(newValue, forKey: Keys.passIneligible); persistToKeychainIfNeeded() }
    }

    var deskBarDismissedAt: Date? {
        get { defaults.object(forKey: Keys.deskBarDismissedAt) as? Date }
        set { setOrRemove(newValue, forKey: Keys.deskBarDismissedAt) }
    }

    var hasShownExpiredPaywall: Bool {
        get { defaults.bool(forKey: Keys.expiredPaywallShown) }
        set { defaults.set(newValue, forKey: Keys.expiredPaywallShown) }
    }

    func passState(hasPaidPro: Bool, hasPriorSubscription: Bool, now: Date? = nil) -> HalfDayProPassState {
        PaywallExperimentPolicy.evaluatePassState(
            variant: currentVariant, hasPaidPro: hasPaidPro, hasPriorSubscription: hasPriorSubscription,
            isMarkedIneligible: isIneligibleForPass, startedAt: passStartedAt,
            duration: effectivePassDuration, now: now ?? nowProvider()
        )
    }

    @discardableResult
    func activatePassIfEligible(hasPaidPro: Bool, hasPriorSubscription: Bool, now: Date? = nil) -> HalfDayProPassState? {
        let timestamp = now ?? nowProvider()
        if hasPaidPro || hasPriorSubscription { markIneligibleForHalfDayPass(); return nil }
        guard passState(hasPaidPro: false, hasPriorSubscription: false, now: timestamp).isEligible else { return nil }
        passStartedAt = timestamp
        defaults.removeObject(forKey: Keys.deskBarDismissedAt)
        defaults.set(false, forKey: Keys.expiredPaywallShown)
        defaults.set(false, forKey: Keys.passExpiredLogged)
        return passState(hasPaidPro: false, hasPriorSubscription: false, now: timestamp)
    }

    func markIneligibleForHalfDayPass() { if !isIneligibleForPass { isIneligibleForPass = true } }
    func markDeskBarDismissed(now: Date? = nil) { deskBarDismissedAt = now ?? nowProvider() }
    func markExpiredPaywallShown() { hasShownExpiredPaywall = true }

    func consumeExpiredAnalyticsEventIfNeeded(state: HalfDayProPassState) -> Bool {
        guard state.isExpired, !defaults.bool(forKey: Keys.passExpiredLogged) else { return false }
        defaults.set(true, forKey: Keys.passExpiredLogged)
        return true
    }

    // MARK: - Testing & Reset

    func expirePassImmediatelyForTesting(now: Date? = nil) {
        isIneligibleForPass = false
        passStartedAt = (now ?? nowProvider()).addingTimeInterval(-(effectivePassDuration + 60))
        defaults.set(false, forKey: Keys.expiredPaywallShown)
        defaults.set(false, forKey: Keys.passExpiredLogged)
    }

    func resetPassForTesting() {
        Keys.passKeys.forEach(defaults.removeObject(forKey:))
        persistToKeychainIfNeeded()
    }

    func resetAllLocalState() {
        Keys.resetKeys.forEach(defaults.removeObject(forKey:))
        if keychainEnabled { PaywallExperimentKeychainBridge.deleteAll() }
    }

    // MARK: - Keychain Reconciliation

    private func reconcileWithKeychainIfNeeded() {
        guard keychainEnabled, let record = PaywallExperimentKeychainBridge.load() else { return }
        if !record.bucketSeed.isEmpty { defaults.set(record.bucketSeed, forKey: Keys.bucketSeed) }
        if let raw = record.assignedVariant, PaywallExperimentVariant(rawValue: raw) != nil,
           defaults.string(forKey: Keys.assignedVariant) == nil {
            defaults.set(raw, forKey: Keys.assignedVariant)
        }
        if record.isIneligible { defaults.set(true, forKey: Keys.passIneligible) }
        if let epoch = record.passStartedAtEpoch {
            let keychainDate = Date(timeIntervalSince1970: epoch)
            if (defaults.object(forKey: Keys.passStartedAt) as? Date).map({ keychainDate < $0 }) ?? true {
                defaults.set(keychainDate, forKey: Keys.passStartedAt)
            }
        }
    }

    private func persistToKeychainIfNeeded() {
        guard keychainEnabled else { return }
        let seed = defaults.string(forKey: Keys.bucketSeed) ?? UUID().uuidString
        defaults.set(seed, forKey: Keys.bucketSeed)
        PaywallExperimentKeychainBridge.save(PaywallExperimentKeychainRecord(
            bucketSeed: seed,
            assignedVariant: defaults.string(forKey: Keys.assignedVariant),
            passStartedAtEpoch: (defaults.object(forKey: Keys.passStartedAt) as? Date)?.timeIntervalSince1970,
            isIneligible: defaults.bool(forKey: Keys.passIneligible)
        ))
    }
}
