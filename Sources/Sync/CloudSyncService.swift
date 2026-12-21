//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CloudKit
import Foundation
import UIKit

/// Bidirectional iCloud sync for the user's private PagePilot library.
final actor CloudSyncService: CKSyncEngineDelegate {
    static let containerIdentifier = "iCloud.com.panyang.PagePilot"
    static let zoneName = "PagePilotSync"

    private let store: CloudSyncStore
    private let defaults: UserDefaults
    private let zone = CKRecordZone(zoneName: CloudSyncService.zoneName)

    private var syncEngine: CKSyncEngine?
    private var observerTasks: [Task<Void, Never>] = []
    private var enqueueTask: Task<Void, Never>?
    private var status: CloudSyncStatus = .starting
    private var canPersistEngineState = true
    private var fetchError: String?
    private var skippedSaves = Set<CKRecord.ID>()
    private var sendError: CloudSyncStatus?
    private var fetching = false
    private var sending = false
    private var manualSyncInProgress = false
    private var configuring = false
    private var accountAvailable = true

    init(db: Database, defaults: UserDefaults = .standard, readingStatsStore: ReadingStatsStore? = .shared) {
        store = CloudSyncStore(db: db, readingStatsStore: readingStatsStore)
        self.defaults = defaults
    }

    deinit {
        observerTasks.forEach { $0.cancel() }
        enqueueTask?.cancel()
    }

    func start() async {
        installObserversIfNeeded()
        await configureForCurrentPreference()
    }

    func currentStatus() -> CloudSyncStatus { status }

    func syncNow() async {
        guard canSync else { await setStatus(.disabled); return }
        guard !manualSyncInProgress else { return }
        manualSyncInProgress = true
        defer { manualSyncInProgress = false }
        if syncEngine == nil { await configureForCurrentPreference() }
        guard let syncEngine else { return }

        await setStatus(.syncing)
        do {
            try await enqueueDirtyChanges()
            try await syncEngine.fetchChanges()
            try await enqueueDirtyChanges()
            try await syncEngine.sendChanges()
            try await updateSettledStatus()
        } catch {
            await setStatus(.failed(error.localizedDescription))
        }
    }

    // MARK: - Lifecycle

    private func configureForCurrentPreference() async {
        guard canSync else {
            await syncEngine?.cancelOperations()
            syncEngine = nil
            await setStatus(.disabled)
            return
        }
        guard syncEngine == nil, !configuring else { return }
        configuring = true
        defer { configuring = false }
        fetching = false
        sending = false
        fetchError = nil
        sendError = nil
        accountAvailable = true
        await setStatus(.starting)

        do {
            try await store.prepareStableIDs()
            guard canSync else { return }
            let container = CKContainer(identifier: Self.containerIdentifier)
            var configuration = CKSyncEngine.Configuration(
                database: container.privateCloudDatabase,
                stateSerialization: loadStateSerialization(),
                delegate: self
            )
            configuration.automaticallySync = true
            configuration.subscriptionID = "PagePilotSyncSubscription"

            let engine = CKSyncEngine(configuration)
            syncEngine = engine
            engine.state.add(pendingDatabaseChanges: [.saveZone(zone)])
            try await enqueueDirtyChanges()
            try await engine.fetchChanges()
            if !(try await store.pendingChanges(limit: 1)).isEmpty {
                try await engine.sendChanges()
            }
            try await updateSettledStatus()
        } catch let error as CKError where error.code == .notAuthenticated {
            accountAvailable = false
            await setStatus(.unavailable("iCloud account unavailable"))
        } catch {
            await setStatus(.failed(error.localizedDescription))
        }
    }

    private func installObserversIfNeeded() {
        guard observerTasks.isEmpty else { return }
        let bindings: [(Notification.Name, @Sendable (CloudSyncService) async -> Void)] = [
            (.cloudSyncLocalDataDidChange, { await $0.scheduleEnqueue() }),
            (UIApplication.willEnterForegroundNotification, { await $0.syncNow() }),
            (.cloudSyncPreferenceDidChange, { await $0.configureForCurrentPreference() }),
            (.proAccessDidChange, { await $0.configureForCurrentPreference() }),
        ]
        observerTasks = bindings.map { name, action in
            Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) {
                    guard !Task.isCancelled, let self else { break }
                    await action(self)
                }
            }
        }
    }

    private func scheduleEnqueue() {
        guard canSync else { return }
        enqueueTask?.cancel()
        enqueueTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            try? await self.enqueueDirtyChanges()
        }
    }

    private func enqueueDirtyChanges() async throws {
        guard canSync, let syncEngine else { return }
        let changes = try await store.pendingChanges(limit: 400)
        guard !changes.isEmpty else { return }

        let existing = Set(syncEngine.state.pendingRecordZoneChanges)
        let additions: [CKSyncEngine.PendingRecordZoneChange] = changes.compactMap { change in
            let recordID = CKRecord.ID(recordName: change.syncID, zoneID: zone.zoneID)
            let pending: CKSyncEngine.PendingRecordZoneChange = switch change.kind {
            case .save: .saveRecord(recordID)
            case .delete: .deleteRecord(recordID)
            }
            return existing.contains(pending) ? nil : pending
        }
        if !additions.isEmpty { syncEngine.state.add(pendingRecordZoneChanges: additions) }
    }

    // MARK: - CKSyncEngineDelegate

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard canSync else { return nil }
        let scope = context.options.scope
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { change in
            if case .saveRecord(let id) = change, skippedSaves.contains(id) { return false }
            return scope.contains(change)
        }
        let store = self.store
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { recordID in
            do {
                if let record = try await store.record(for: recordID) { return record }
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            } catch {
                await self.recordPreparationFailed(error, for: recordID)
                return nil
            }
        }
    }

    private func recordPreparationFailed(_ error: Error, for id: CKRecord.ID) async {
        skippedSaves.insert(id)
        await setSendFailure(error, for: id)
    }

    private func setSendFailure(_ error: Error, for id: CKRecord.ID) async {
        let failure = CloudSyncStatus.failed(error.localizedDescription, recordName: id.recordName)
        sendError = failure
        await setStatus(failure)
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard canSync, self.syncEngine === syncEngine else { return }
        switch event {
        case .stateUpdate(let event):
            if canPersistEngineState { saveStateSerialization(event.stateSerialization) }
        case .accountChange(let event):
            await handleAccountChange(event, syncEngine: syncEngine)
        case .fetchedDatabaseChanges(let event):
            await handleFetchedDatabaseChanges(event, syncEngine: syncEngine)
        case .fetchedRecordZoneChanges(let event):
            await handleFetchedRecordZoneChanges(event, syncEngine: syncEngine)
        case .sentRecordZoneChanges(let event):
            await handleSentRecordZoneChanges(event, syncEngine: syncEngine)
        case .willFetchChanges:
            fetchError = nil
            fetching = true
            await showActivityIfAvailable()
        case .willSendChanges:
            skippedSaves.removeAll()
            sendError = nil
            sending = true
            await showActivityIfAvailable()
        case .didFetchChanges:
            fetching = false
            await updateSettledStatusIgnoringErrors()
        case .didSendChanges:
            sending = false
            await updateSettledStatusIgnoringErrors()
        case .sentDatabaseChanges(let result):
            if let error = result.failedZoneSaves.first?.error ?? result.failedZoneDeletes.values.first {
                sendError = .failed(error.localizedDescription)
                await setStatus(.failed(error.localizedDescription))
            }
        case .didFetchRecordZoneChanges(let result):
            if let error = result.error, error.code != .zoneNotFound {
                fetchError = error.localizedDescription
                await setStatus(.failed(error.localizedDescription))
            }
        case .willFetchRecordZoneChanges:
            break
        @unknown default:
            break
        }
    }

    private func handleFetchedRecordZoneChanges(
        _ event: CKSyncEngine.Event.FetchedRecordZoneChanges,
        syncEngine: CKSyncEngine
    ) async {
        do {
            let localWins = try await store.applyFetchedRecords(event.modifications.map(\.record))
            for deletion in event.deletions { try await store.applyRemoteDeletion(deletion.recordID) }
            if !localWins.isEmpty {
                syncEngine.state.add(pendingRecordZoneChanges: localWins.map { .saveRecord($0) })
            }
            canPersistEngineState = true
        } catch {
            canPersistEngineState = false
            await setStatus(.failed(error.localizedDescription))
        }
    }

    private func handleFetchedDatabaseChanges(
        _ event: CKSyncEngine.Event.FetchedDatabaseChanges,
        syncEngine: CKSyncEngine
    ) async {
        guard event.deletions.contains(where: { $0.zoneID == zone.zoneID }) else { return }
        do {
            try await republishLocalLibrary(using: syncEngine)
        } catch {
            await setStatus(.failed(error.localizedDescription))
        }
    }

    private func handleSentRecordZoneChanges(
        _ event: CKSyncEngine.Event.SentRecordZoneChanges,
        syncEngine: CKSyncEngine
    ) async {
        do {
            for record in event.savedRecords { try await store.acknowledgeSavedRecord(record) }
            for recordID in event.deletedRecordIDs { try await store.acknowledgeDeletedRecord(recordID) }

            var recordRetries: [CKSyncEngine.PendingRecordZoneChange] = []
            var databaseRetries: [CKSyncEngine.PendingDatabaseChange] = []

            for failure in event.failedRecordSaves {
                let recordID = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    if let serverRecord = failure.error.serverRecord {
                        if try await store.applyRemoteRecord(serverRecord) { recordRetries.append(.saveRecord(recordID)) }
                    } else {
                        recordRetries.append(.saveRecord(recordID))
                    }
                case .zoneNotFound:
                    try await store.clearMetadata(for: recordID)
                    databaseRetries.append(.saveZone(zone))
                    recordRetries.append(.saveRecord(recordID))
                case .unknownItem:
                    try await store.clearMetadata(for: recordID)
                    recordRetries.append(.saveRecord(recordID))
                default:
                    await setSendFailure(failure.error, for: recordID)
                }
            }

            let transientErrors: Set<CKError.Code> = [
                .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                .notAuthenticated, .accountTemporarilyUnavailable, .requestRateLimited, .operationCancelled,
            ]
            for (recordID, error) in event.failedRecordDeletes {
                switch error.code {
                case .unknownItem:
                    try await store.acknowledgeDeletedRecord(recordID)
                case .zoneNotFound:
                    databaseRetries.append(.saveZone(zone))
                    recordRetries.append(.deleteRecord(recordID))
                case let code where transientErrors.contains(code):
                    await setSendFailure(error, for: recordID)
                default:
                    if try await store.isDeletePending(recordID) { recordRetries.append(.deleteRecord(recordID)) }
                    await setStatus(.failed(error.localizedDescription))
                }
            }

            if !databaseRetries.isEmpty { syncEngine.state.add(pendingDatabaseChanges: databaseRetries) }
            if !recordRetries.isEmpty { syncEngine.state.add(pendingRecordZoneChanges: recordRetries) }
            try await enqueueDirtyChanges()
            try await updateSettledStatus()
        } catch {
            await setStatus(.failed(error.localizedDescription))
        }
    }

    private func handleAccountChange(_ event: CKSyncEngine.Event.AccountChange, syncEngine: CKSyncEngine) async {
        switch event.changeType {
        case .signOut:
            accountAvailable = false
            await setStatus(.unavailable("iCloud account unavailable"))
        case .signIn, .switchAccounts:
            do {
                accountAvailable = true
                try await republishLocalLibrary(using: syncEngine)
                try await updateSettledStatus()
            } catch {
                await setStatus(.failed(error.localizedDescription))
            }
        @unknown default:
            break
        }
    }

    private func republishLocalLibrary(using syncEngine: CKSyncEngine) async throws {
        try await store.markEverythingDirtyAndClearServerMetadata()
        syncEngine.state.add(pendingDatabaseChanges: [.saveZone(zone)])
        try await enqueueDirtyChanges()
    }

    // MARK: - State / status

    private var canSync: Bool {
        CloudSyncAccessPolicy.canSync(
            isEnabled: CloudSyncPreferences.isEnabled(in: defaults),
            hasProAccess: ProPurchaseManager.shared.hasProAccess
        )
    }

    private func loadStateSerialization() -> CKSyncEngine.State.Serialization? {
        defaults.data(forKey: CloudSyncPreferences.stateSerializationKey)
            .flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
    }

    private func saveStateSerialization(_ state: CKSyncEngine.State.Serialization) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: CloudSyncPreferences.stateSerializationKey)
        }
    }

    private func showActivityIfAvailable() async {
        guard accountAvailable, canPersistEngineState else { return }
        if case .failed = status { return }
        await setStatus(.syncing)
    }

    private func updateSettledStatusIgnoringErrors() async {
        do { try await updateSettledStatus() }
        catch { await setStatus(.failed(error.localizedDescription)) }
    }

    private func updateSettledStatus() async throws {
        guard canSync, accountAvailable, canPersistEngineState, !fetching, !sending else { return }
        if let failure = fetchError.map({ CloudSyncStatus.failed($0) }) ?? sendError {
            await setStatus(failure)
            return
        }
        if try await store.pendingChanges(limit: 1).isEmpty {
            try await store.cleanDeletedDriveFiles()
            let date = Date()
            defaults.set(date, forKey: CloudSyncPreferences.lastSuccessfulSyncKey)
            await setStatus(.synced(date))
        } else {
            if case .failed = status { return }
            await setStatus(.queued)
        }
    }

    private func setStatus(_ newStatus: CloudSyncStatus) async {
        guard status != newStatus else { return }
        status = newStatus
        await MainActor.run {
            NotificationCenter.default.post(name: .cloudSyncStatusDidChange, object: newStatus)
        }
    }
}
