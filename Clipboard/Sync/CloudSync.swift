//
//  CloudSync.swift
//  Clipboard
//
//  Sends the history to the person's private iCloud database and takes in what their other devices send. Only the app
//  does this: the extensions save to the shared store, and `DatabaseManager+Sync` finds what they changed.
//

import CloudKit
import UIKit

import ClipboardKit

@MainActor
final class CloudSync: ObservableObject
{
    enum Status: Equatable
    {
        case off
        case syncing
        /// Everything here is in iCloud.
        case upToDate
        case waiting(Int)
        case noAccount
        case storageFull
        case failed(String)
    }

    static let shared = CloudSync()

    /// Only builds from Xcode have it until it's been tried against iCloud and its schema is in production (#51).
    #if DEBUG
    static let isAvailable = true
    #else
    static let isAvailable = false
    #endif

    static let containerIdentifier = "iCloud.com.oliverames.clipboard"

    @Published private(set) var status = Status.off

    private var engine: CKSyncEngine?
    private var worker: SyncWorker?
    private var updateTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    private init() {}

    /// Call this once the store has loaded.
    func start()
    {
        guard Self.isAvailable else { return }

        // A vendor's ID changes when a backup is restored to another phone, and an ID kept with the settings wouldn't.
        UserDefaults.shared.syncDeviceID = UIDevice.current.identifierForVendor?.uuidString ?? UserDefaults.shared.syncDeviceID ?? UUID().uuidString

        self.observer = NotificationCenter.default.addObserver(forName: DatabaseManager.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CloudSync.shared.scheduleUpdate() }
        }
        if UserDefaults.shared.syncsWithICloud { self.connect() }
    }

    func setEnabled(_ isEnabled: Bool)
    {
        UserDefaults.shared.syncsWithICloud = isEnabled
        if isEnabled { self.connect() } else { self.disconnect() }
    }

    func syncNow() async
    {
        guard let engine = self.engine else { return }
        await self.update()
        do
        {
            try await engine.fetchChanges()
            try await engine.sendChanges()
        }
        catch { self.show(error) }
    }

    /// Deletes everything from iCloud and turns syncing off everywhere. Each device keeps the clippings it has.
    func deleteFromICloud() async throws
    {
        self.disconnect()
        defer { if UserDefaults.shared.syncsWithICloud { self.connect() } } // It failed, so go on as before.
        let results = try await CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase.modifyRecordZones(saving: [], deleting: [SyncWorker.zoneID])
        do { try results.deleteResults[SyncWorker.zoneID]?.get() }
        catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {} // It's gone already.
        self.stopForGood()
    }

    private func connect()
    {
        // Test clippings aren't the person's.
        guard self.engine == nil, !TestStore.isActive else { return }

        let worker = SyncWorker(device: UserDefaults.shared.syncDeviceID ?? "")
        let configuration = CKSyncEngine.Configuration(database: CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase, stateSerialization: SyncWorker.savedState, delegate: worker)
        let isFirstTime = SyncWorker.savedState == nil
        let engine = CKSyncEngine(configuration)
        if isFirstTime { engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncWorker.zoneID))]) }

        self.worker = worker
        self.engine = engine
        self.status = .syncing
        Task {
            // What other devices have comes first, so that copies both have are matched before any are sent.
            if isFirstTime { await self.syncNow() } else { await self.update() }
        }
    }

    private func disconnect()
    {
        self.updateTask?.cancel()
        self.engine = nil
        self.worker = nil
        self.status = .off
    }

    /// Forgets what iCloud has. Turning sync on again starts over.
    fileprivate func stopForGood()
    {
        self.disconnect()
        UserDefaults.shared.syncsWithICloud = false
        SyncWorker.savedState = nil
        SyncWorker.hasUsedZone = false
        try? DatabaseManager.shared.forgetSync()
    }

    /// Several changes often come together.
    private func scheduleUpdate()
    {
        guard self.engine != nil else { return }
        self.updateTask?.cancel()
        self.updateTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self.update()
        }
    }

    /// Tells the engine what to send. Asking again for something that's already waiting does nothing.
    private func update() async
    {
        guard let engine = self.engine, let worker = self.worker else { return }
        await worker.addPendingChanges(to: engine)
        await self.updateStatus()
    }

    /// The engine doesn't say whether what it did worked, so this goes by what's still waiting.
    fileprivate func updateStatus() async
    {
        let accountStatus = try? await CKContainer(identifier: Self.containerIdentifier).accountStatus()
        guard let engine = self.engine else { return }

        let count = engine.state.pendingRecordZoneChanges.count
        if accountStatus != .available { self.status = .noAccount }
        else if count == 0 { self.status = .upToDate }
        else
        {
            switch self.status
            {
            case .storageFull, .failed: break // The reason they're waiting.
            default: self.status = .waiting(count)
            }
        }
    }

    fileprivate func show(_ status: Status)
    {
        if self.engine != nil { self.status = status }
    }

    fileprivate func show(_ error: Error)
    {
        switch (error as? CKError)?.code
        {
        case .notAuthenticated?, .accountTemporarilyUnavailable?: self.show(.noAccount)
        case .quotaExceeded?: self.show(.storageFull)
        case .networkUnavailable?, .networkFailure?, .requestRateLimited?, .serviceUnavailable?, .zoneBusy?, .operationCancelled?: break // The engine tries again by itself.
        default: self.show(.failed(error.localizedDescription))
        }
    }
}

extension CloudSync.Status
{
    var title: String {
        switch self
        {
        case .off: return NSLocalizedString("Off", comment: "")
        case .syncing: return NSLocalizedString("Syncing…", comment: "")
        case .upToDate: return NSLocalizedString("Everything Is in iCloud", comment: "")
        case .waiting(let count): return String(format: NSLocalizedString("%d Waiting to Send", comment: "The number of clippings and lists"), count)
        case .noAccount: return NSLocalizedString("Sign in to iCloud in Settings", comment: "")
        case .storageFull: return NSLocalizedString("iCloud storage is full", comment: "")
        case .failed(let reason): return reason
        }
    }
}

/// Answers the engine. It calls these one at a time.
private final class SyncWorker: CKSyncEngineDelegate, @unchecked Sendable
{
    static let zoneID = CKRecordZone.ID(zoneName: "Clipboard")

    private static let stateKey = "SyncEngineState"
    private static let userKey = "SyncUserID"

    /// Whether this device has seen the zone. If it's gone after that, someone deleted it.
    static var hasUsedZone: Bool {
        get { UserDefaults.shared.bool(forKey: "SyncHasUsedZone") }
        set { UserDefaults.shared.set(newValue, forKey: "SyncHasUsedZone") }
    }

    private let device: String
    private let database = DatabaseManager.shared

    /// The state of each record when it was handed to the engine.
    private var sentStates = [CKRecord.ID: String]()
    private let lock = NSLock()

    init(device: String)
    {
        self.device = device
    }

    static var savedState: CKSyncEngine.State.Serialization? {
        get { UserDefaults.shared.data(forKey: self.stateKey).flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) } }
        set { UserDefaults.shared.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: self.stateKey) }
    }

    func addPendingChanges(to engine: CKSyncEngine) async
    {
        do
        {
            let changes = try self.database.syncChanges(device: self.device)

            // Undo or unlocking a list can take back a deletion that wasn't sent yet.
            let deletions = Set(changes.deletions.map(\.recordID))
            engine.state.remove(pendingRecordZoneChanges: engine.state.pendingRecordZoneChanges.filter { if case .deleteRecord(let id) = $0 { return !deletions.contains(id) } else { return false } })
            engine.state.add(pendingRecordZoneChanges: changes.saves.map { .saveRecord($0.recordID) } + changes.deletions.map { .deleteRecord($0.recordID) })
        }
        catch
        {
            print("Failed to find changes for iCloud.", error)
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch?
    {
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { (recordID) in
            guard let (record, state) = self.makeRecord(recordID) else {
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
            self.lock.withLock { self.sentStates[recordID] = state }
            return record
        }
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async
    {
        switch event
        {
        case .stateUpdate(let event):
            // A disconnected engine can still finish what it was doing.
            if UserDefaults.shared.syncsWithICloud { Self.savedState = event.stateSerialization }

        case .accountChange(let event):
            await self.handle(event, engine: syncEngine)

        case .fetchedDatabaseChanges(let event):
            guard let deletion = event.deletions.first(where: { $0.zoneID == Self.zoneID }) else { return }
            if deletion.reason == .encryptedDataReset
            {
                await self.startOver(engine: syncEngine)
            }
            else
            {
                await CloudSync.shared.stopForGood()
            }

        case .fetchedRecordZoneChanges(let event):
            Self.hasUsedZone = true
            await self.receive(event.modifications.map(\.record), deletions: event.deletions.map { .init(id: $0.recordID.recordName, isList: $0.recordType == SyncRecordType.list) })

        case .sentRecordZoneChanges(let event):
            await self.handle(event, engine: syncEngine)

        case .willFetchChanges, .willSendChanges:
            await CloudSync.shared.show(.syncing)

        case .didFetchChanges, .didSendChanges:
            await CloudSync.shared.updateStatus()

        case .sentDatabaseChanges(let event):
            if event.savedZones.contains(where: { $0.zoneID == Self.zoneID }) { Self.hasUsedZone = true }
            if let failure = event.failedZoneSaves.first { await CloudSync.shared.show(failure.error) }

        case .willFetchRecordZoneChanges, .didFetchRecordZoneChanges: break
        @unknown default: break
        }
    }

    private func handle(_ event: CKSyncEngine.Event.AccountChange, engine: CKSyncEngine) async
    {
        switch event.changeType
        {
        case .signIn(let user):
            let previousUser = UserDefaults.shared.string(forKey: Self.userKey)
            guard previousUser == nil || previousUser == user.recordName else { return await self.stopForAnotherAccount() }
            UserDefaults.shared.set(user.recordName, forKey: Self.userKey)

            // The engine forgets what was waiting.
            if !Self.hasUsedZone { engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))]) }
            await self.addPendingChanges(to: engine)

        case .signOut:
            await CloudSync.shared.show(.noAccount)

        case .switchAccounts:
            await self.stopForAnotherAccount()

        @unknown default: break
        }
    }

    /// The keys were reset, so iCloud can't read what it had. This device still can.
    private func startOver(engine: CKSyncEngine) async
    {
        try? self.database.forgetSync()
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        await self.addPendingChanges(to: engine)
    }

    /// One person's clippings mustn't go to another's iCloud without being asked for.
    private func stopForAnotherAccount() async
    {
        UserDefaults.shared.removeObject(forKey: Self.userKey)
        await CloudSync.shared.stopForGood()
    }

    private func handle(_ event: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) async
    {
        for record in event.savedRecords
        {
            guard let state = self.lock.withLock({ self.sentStates.removeValue(forKey: record.recordID) }) else { continue }
            try? self.database.markSent(record.syncRecord, state: state, recordData: record.systemFields)
        }

        var goneIDs = event.deletedRecordIDs
        for (recordID, error) in event.failedRecordDeletes
        {
            if error.code == .unknownItem || error.code == .zoneNotFound { goneIDs.append(recordID) } else { await CloudSync.shared.show(error) }
        }
        if !goneIDs.isEmpty { try? self.database.markDeleted(goneIDs.map { .init(id: $0.recordName, isList: false) }) }

        var retries = [CKSyncEngine.PendingRecordZoneChange]()
        for failure in event.failedRecordSaves
        {
            let recordID = failure.record.recordID
            let state = self.lock.withLock { self.sentStates.removeValue(forKey: recordID) }

            switch failure.error.code
            {
            case .serverRecordChanged:
                // Another device was first. Whichever change is newer stays, and is sent if it's this one.
                var serverRecord = failure.error.serverRecord
                if serverRecord?.isReadable != true
                {
                    // An error's record can come without its file.
                    serverRecord = try? await engine.database.record(for: recordID)
                }

                // Without it, sending again would only fail the same way.
                guard let serverRecord, serverRecord.isReadable else { break }
                await self.receive([serverRecord], deletions: [])
                retries.append(.saveRecord(recordID))

            case .zoneNotFound, .userDeletedZone:
                if failure.error.userInfo[CKErrorUserDidResetEncryptedDataKey] as? Bool == true { return await self.startOver(engine: engine) }

                // Someone deleted everything from iCloud, so this device mustn't put it back.
                guard !Self.hasUsedZone else { return await CloudSync.shared.stopForGood() }
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                retries.append(.saveRecord(recordID))

            case .unknownItem:
                try? self.database.forgetRecord(failure.record.syncRecord)
                retries.append(.saveRecord(recordID))

            case .limitExceeded, .invalidArguments, .assetFileNotFound:
                // Trying the same thing again wouldn't help. The next change to it does.
                if let state { try? self.database.markSent(failure.record.syncRecord, state: state, recordData: failure.record.systemFields) }
                await CloudSync.shared.show(failure.error)

            default:
                await CloudSync.shared.show(failure.error)
            }
        }
        if !retries.isEmpty { engine.state.add(pendingRecordZoneChanges: retries) }
        (event.savedRecords.map(\.recordID) + event.failedRecordSaves.map(\.record.recordID)).forEach(Self.deleteFile)
    }

    private func receive(_ records: [CKRecord], deletions: [SyncChanges.Record]) async
    {
        do
        {
            try self.database.receive(clippings: records.compactMap { (record) in record.clipping.map { .init(content: $0, recordData: record.systemFields) } },
                                      lists: records.compactMap { (record) in record.list.map { .init(content: $0, recordData: record.systemFields) } },
                                      deletions: deletions, device: self.device)
        }
        catch
        {
            print("Failed to save what iCloud sent.", error)
            await CloudSync.shared.show(error)
        }
    }

    // MARK: Records

    private static let filesURL = FileManager.default.temporaryDirectory.appendingPathComponent("Sync", isDirectory: true)

    /// Copies of large content for the engine to upload.
    private static func fileURL(for recordID: CKRecord.ID) -> URL { self.filesURL.appendingPathComponent(recordID.recordName) }

    private static func deleteFile(for recordID: CKRecord.ID)
    {
        try? FileManager.default.removeItem(at: self.fileURL(for: recordID))
    }

    private func makeRecord(_ recordID: CKRecord.ID) -> (CKRecord, String)?
    {
        let id = recordID.recordName

        if let list = try? self.database.outgoingList(id)
        {
            let record = CKRecord(systemFields: list.recordData) ?? CKRecord(recordType: SyncRecordType.list, recordID: recordID)
            guard record.setDetails(list.content.details) else { return nil }
            return (record, list.state)
        }

        guard let clipping = try? self.database.outgoingClipping(id), let content = try? PropertyListEncoder.binary.encode(clipping.content.representations) else { return nil }
        let record = CKRecord(systemFields: clipping.recordData) ?? CKRecord(recordType: SyncRecordType.clipping, recordID: recordID)
        guard record.setDetails(clipping.content.details) else { return nil }

        // A record holds up to 1 MB, and files go beside it.
        if content.count <= 200_000
        {
            record.encryptedValues[Field.content] = content
            record[Field.file] = nil
        }
        else
        {
            let url = Self.fileURL(for: recordID)
            do
            {
                try FileManager.default.createDirectory(at: Self.filesURL, withIntermediateDirectories: true)
                try content.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            catch { return nil }
            record[Field.file] = CKAsset(fileURL: url)
            record.encryptedValues[Field.content] = nil as Data?
        }
        return (record, clipping.state)
    }
}

private enum SyncRecordType
{
    static let clipping = "Clipping"
    static let list = "List"
}

/// iCloud encrypts all of these: `encryptedValues` and assets both use the person's own keys.
private enum Field
{
    static let details = "details"
    static let content = "content"
    static let file = "file"
}

private extension PropertyListEncoder
{
    static let binary: PropertyListEncoder = {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }()
}

private extension SyncChanges.Record
{
    var recordID: CKRecord.ID { CKRecord.ID(recordName: self.id, zoneID: SyncWorker.zoneID) }
}

private extension CKRecord
{
    var syncRecord: SyncChanges.Record { .init(id: self.recordID.recordName, isList: self.recordType == SyncRecordType.list) }

    /// What CloudKit needs to tell a change from a conflict, without the content.
    var systemFields: Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        self.encodeSystemFields(with: archiver)
        return archiver.encodedData
    }

    convenience init?(systemFields: Data?)
    {
        guard let systemFields, let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        unarchiver.requiresSecureCoding = true
        self.init(coder: unarchiver)
    }

    func setDetails(_ details: some Encodable) -> Bool
    {
        guard let data = try? PropertyListEncoder.binary.encode(details) else { return false }
        self.encryptedValues[Field.details] = data
        return true
    }

    func details<Details: Decodable>(_ type: Details.Type) -> Details?
    {
        (self.encryptedValues[Field.details] as Data?).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }

    var isReadable: Bool { self.clipping != nil || self.list != nil }

    var clipping: SyncedClipping? {
        guard self.recordType == SyncRecordType.clipping, let details = self.details(SyncedClipping.Details.self) else { return nil }
        let content = self.encryptedValues[Field.content] as Data? ?? (self[Field.file] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
        guard let content, let representations = try? PropertyListDecoder().decode([SyncedClipping.Representation].self, from: content) else { return nil }
        return SyncedClipping(id: self.recordID.recordName, details: details, representations: representations)
    }

    var list: SyncedList? {
        guard self.recordType == SyncRecordType.list, let details = self.details(SyncedList.Details.self) else { return nil }
        return SyncedList(id: self.recordID.recordName, details: details)
    }
}
