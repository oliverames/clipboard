//
//  DatabaseManager+Sync.swift
//  ClipboardKit
//
//  The store's side of iCloud sync: what has to be sent, and what to do with what arrives. `CloudSync` in the app does
//  the sending. Core Data's own sync would send the whole store, and sign-in codes and locked lists have to stay here.
//
//  The extensions save without knowing about any of this. Each object has the state it had when iCloud last had it, so
//  comparing that with its state now finds every change, whoever made it.
//

import CoreData
import CryptoKit

public struct SyncChanges: Equatable
{
    public struct Record: Hashable
    {
        public var id: String
        public var isList: Bool

        public init(id: String, isList: Bool)
        {
            self.id = id
            self.isList = isList
        }
    }

    public var saves = Set<Record>()
    public var deletions = Set<Record>()
}

/// Something to send, with what `markSent` needs once it's there.
public struct OutgoingRecord<Content>
{
    public var content: Content
    public var state: String
    public var recordData: Data?
}

/// Something that arrived.
public struct IncomingRecord<Content>
{
    public var content: Content
    public var recordData: Data

    public init(content: Content, recordData: Data)
    {
        self.content = content
        self.recordData = recordData
    }
}

private protocol SyncedObject: NSManagedObject
{
    var syncID: String? { get set }
    var syncWithdrawnID: String? { get set }
    var syncDate: Date? { get set }
    var syncLocalState: String? { get set }
    var syncSentState: String? { get set }
    var syncRecordData: Data? { get set }

    /// A hash of everything that's synced, for comparing on this device only.
    var syncState: String { get }
}

private extension SyncedObject
{
    var hasUnsentChanges: Bool { self.syncLocalState != self.syncSentState }

    func noteChange()
    {
        let state = self.syncState
        guard state != self.syncLocalState else { return }
        self.syncLocalState = state
        self.syncDate = Date()
    }

    func noteArrival(modified: Date, recordData: Data)
    {
        self.noteSent()
        self.syncDate = modified
        self.syncRecordData = recordData
    }

    /// Takes a change that came from iCloud as already sent.
    func noteSent()
    {
        self.syncLocalState = self.syncState
        self.syncSentState = self.syncLocalState
    }

    /// Gives it its old ID back if it was locked for a while.
    func startSyncing()
    {
        self.syncID = self.syncWithdrawnID ?? UUID().uuidString
        if self.syncWithdrawnID != nil { self.syncWithdrawnID = nil }
    }

    /// Has iCloud delete it because it may no longer leave the device.
    func withdraw(from context: NSManagedObjectContext)
    {
        guard let id = self.syncID else { return }
        SyncDeletion.add(id, isList: self is ClippingList, to: context)
        self.stopSyncing()
        self.syncWithdrawnID = id
    }

    func stopSyncing()
    {
        // Setting a property to what it was still counts as a change.
        guard self.syncID != nil else { return }
        self.syncID = nil
        self.syncDate = nil
        self.syncLocalState = nil
        self.syncSentState = nil
        self.syncRecordData = nil
    }
}

private func makeState(_ value: some Encodable, _ parts: [String] = []) -> String
{
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    var hasher = SHA256()
    hasher.update(data: (try? encoder.encode(value)) ?? Data())
    parts.forEach { hasher.update(data: Data($0.utf8)) }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

extension PasteboardItem: SyncedObject
{
    /// Whether iCloud may have it. A code or a clipping in a locked list never leaves the device.
    fileprivate var canSync: Bool { !self.isLocked && self.deletionDate == nil }

    fileprivate var missingLists: Set<String> {
        get { Set(self.syncMissingLists?.split(separator: " ").map(String.init) ?? []) }
        set {
            let value = newValue.isEmpty ? nil : newValue.sorted().joined(separator: " ")
            if value != self.syncMissingLists { self.syncMissingLists = value }
        }
    }

    fileprivate func syncedDetails(modified: Date) -> SyncedClipping.Details
    {
        .init(modified: modified, device: self.syncDevice ?? "", date: self.date, isPinned: self.isPinned, isFavorite: self.isFavorite, trashedDate: self.trashedDate,
              title: self.customTitle, note: self.note, category: self.categoryName, lists: self.missingLists.union(self.lists.compactMap(\.syncID)).sorted())
    }

    fileprivate var syncState: String {
        // An edit replaces the representations, so their IDs show it without loading images.
        makeState(self.syncedDetails(modified: .distantPast), self.representations.map { $0.objectID.uriRepresentation().absoluteString }.sorted())
    }

    fileprivate func apply(_ details: SyncedClipping.Details, lists: [String: ClippingList])
    {
        if details.date > self.date { self.expiredDate = nil } // It was put back from Older Clippings.
        self.date = details.date
        self.isPinned = details.isPinned
        self.isFavorite = details.isFavorite
        self.trashedDate = details.trashedDate
        self.customTitle = details.title
        self.note = details.note
        self.categoryName = details.category
        self.missingLists = Set(details.lists.filter { lists[$0] == nil })
        self.setValue(Set(details.lists.compactMap { lists[$0] }), forKey: "lists")
    }

    /// Whether two clippings are one copy, saved on two devices. Universal Clipboard and iCloud can both bring it.
    fileprivate func isSameCopy(as item: PasteboardItem) -> Bool
    {
        let distance = abs(self.date.timeIntervalSince(item.date))
        guard distance < 1 || (self.syncDevice != item.syncDevice && distance <= DatabaseManager.sameCopyInterval) else { return false }
        guard self.itemCount == item.itemCount else { return false }

        // Two files can share a name, and two sets of photos can share a photo. Only one of these stays, so all of it has to match,
        // unless one device saved a file's name without the file.
        if !self.files.isEmpty, !item.files.isEmpty { return self.files.map(\.dataValue) == item.files.map(\.dataValue) }
        if self.itemCount > 1 { return self.files.isEmpty && item.files.isEmpty && self.combinedText == item.combinedText }
        return self.hasSameContent(as: item)
    }
}

extension ClippingList: SyncedObject
{
    fileprivate func syncedDetails(modified: Date) -> SyncedList.Details
    {
        .init(modified: modified, name: self.name, date: self.date ?? .distantPast, color: self.colorName, icon: self.iconName, rule: self.ruleData, isShelf: self.isShelf)
    }

    fileprivate var syncState: String { makeState(self.syncedDetails(modified: .distantPast)) }

    fileprivate func apply(_ details: SyncedList.Details)
    {
        self.name = details.name
        self.date = details.date
        self.colorName = details.color
        self.iconName = details.icon
        self.ruleData = details.rule
        self.isShelf = details.isShelf
    }
}

public extension DatabaseManager
{
    /// How far apart two devices can save one copy. Universal Clipboard keeps one for a couple of minutes.
    static let sameCopyInterval: TimeInterval = 5 * 60

    static let syncAuthor = "iCloud"

    /// Finds what iCloud doesn't have yet, and what it shouldn't have any more.
    func syncChanges(device: String) throws -> SyncChanges
    {
        try self.sync { (context, replacements) in
            try self.noteChanges(device: device, in: context, replacements: &replacements)

            var changes = SyncChanges()
            for item in try context.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>) where !item.isMarkedForDeletion && item.expiredDate == nil && item.hasUnsentChanges
            {
                if let id = item.syncID { changes.saves.insert(.init(id: id, isList: false)) }
            }
            for list in try context.fetch(ClippingList.fetchRequest()) where list.hasUnsentChanges
            {
                if let id = list.syncID { changes.saves.insert(.init(id: id, isList: true)) }
            }
            for deletion in try context.fetch(SyncDeletion.fetchRequest())
            {
                changes.deletions.insert(.init(id: deletion.recordName, isList: deletion.isList))
            }
            return changes
        }
    }

    func outgoingClipping(_ id: String) throws -> OutgoingRecord<SyncedClipping>?
    {
        try self.sync { (context, _) in
            // It can have been locked or deleted since it was found.
            guard let item: PasteboardItem = try self.object(id, in: context), item.canSync, !item.isMarkedForDeletion else { return nil }
            let content = SyncedClipping(id: id, details: item.syncedDetails(modified: item.syncDate ?? Date()), representations: item.representations.map(\.syncedContent))
            return .init(content: content, state: item.syncState, recordData: item.syncRecordData)
        }
    }

    func outgoingList(_ id: String) throws -> OutgoingRecord<SyncedList>?
    {
        try self.sync { (context, _) in
            guard let list: ClippingList = try self.object(id, in: context), !list.isLocked else { return nil }
            return .init(content: .init(id: id, details: list.syncedDetails(modified: list.syncDate ?? Date())), state: list.syncState, recordData: list.syncRecordData)
        }
    }

    /// Records that iCloud has a clipping or list as it was in `state`. A change made since is still to be sent.
    func markSent(_ record: SyncChanges.Record, state: String, recordData: Data) throws
    {
        try self.sync { (context, _) in
            guard let object = try self.object(record, in: context) else { return }
            object.syncSentState = state
            object.syncRecordData = recordData
        }
    }

    func markDeleted(_ records: [SyncChanges.Record]) throws
    {
        try self.sync { (context, _) in
            let fetchRequest = SyncDeletion.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "recordName IN %@", records.map(\.id))
            try context.fetch(fetchRequest).forEach(context.delete)
        }
    }

    /// Sends a clipping or list as a new one, because iCloud no longer has it.
    func forgetRecord(_ record: SyncChanges.Record) throws
    {
        try self.sync { (context, _) in
            guard let object = try self.object(record, in: context) else { return }
            object.syncRecordData = nil
            object.syncSentState = nil
        }
    }

    /// Forgets everything about iCloud. The clippings stay.
    func forgetSync() throws
    {
        try self.sync { (context, _) in
            for item in try context.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>)
            {
                item.stopSyncing()
                if item.syncDevice != nil { item.syncDevice = nil }
                item.missingLists = []
                if item.syncWithdrawnID != nil { item.syncWithdrawnID = nil }
            }
            for list in try context.fetch(ClippingList.fetchRequest())
            {
                list.stopSyncing()
                if list.syncWithdrawnID != nil { list.syncWithdrawnID = nil }
            }
            try context.fetch(SyncDeletion.fetchRequest()).forEach(context.delete)
        }
    }

    /// Takes in what other devices changed. The newer change wins, and one made here that wasn't sent yet wins over a deletion.
    func receive(clippings: [IncomingRecord<SyncedClipping>] = [], lists: [IncomingRecord<SyncedList>] = [], deletions: [SyncChanges.Record] = [], device: String) throws
    {
        try self.sync { (context, replacements) in
            // Finds the changes made here first, so that nothing that arrives overwrites one.
            try self.noteChanges(device: device, in: context, replacements: &replacements)

            // Another device can send back a clipping that has been locked here, if it had a change to send.
            for id in lists.map(\.content.id) where try self.isWithdrawn(id, ClippingList.self, in: context) { SyncDeletion.add(id, isList: true, to: context) }
            for id in clippings.map(\.content.id) where try self.isWithdrawn(id, PasteboardItem.self, in: context) { SyncDeletion.add(id, isList: false, to: context) }

            let deletedHere = Set(try context.fetch(SyncDeletion.fetchRequest()).map(\.recordName))

            for incoming in lists where !deletedHere.contains(incoming.content.id)
            {
                let details = incoming.content.details
                let known: ClippingList? = try self.object(incoming.content.id, in: context)
                if let known, known.hasUnsentChanges, known.syncDate ?? .distantPast > details.modified
                {
                    known.syncRecordData = incoming.recordData
                    continue
                }

                let list = known ?? ClippingList(name: details.name, context: context)
                list.syncID = incoming.content.id
                list.apply(details)
                list.noteArrival(modified: details.modified, recordData: incoming.recordData)
            }

            let listsByID = Dictionary(try context.fetch(ClippingList.fetchRequest()).compactMap { (list) in list.syncID.map { ($0, list) } }, uniquingKeysWith: { (first, _) in first })
            try self.addToArrivedLists(listsByID, in: context)

            var arrivals = [(item: PasteboardItem, isNew: Bool, incoming: IncomingRecord<SyncedClipping>)]()
            for incoming in clippings where !deletedHere.contains(incoming.content.id)
            {
                let content = incoming.content
                let known: PasteboardItem? = try self.object(content.id, in: context)
                if let known, known.hasUnsentChanges, known.syncDate ?? .distantPast > content.details.modified
                {
                    known.syncRecordData = incoming.recordData
                    continue
                }

                if let known
                {
                    if known.representations.map(\.syncedContent) != content.representations
                    {
                        let representations = content.representations.compactMap { PasteboardItemRepresentation($0, context: context) }
                        if !representations.isEmpty { known.replaceContent(with: representations) }
                    }
                    known.apply(content.details, lists: listsByID)
                    arrivals.append((known, false, incoming))
                }
                else
                {
                    let representations = content.representations.compactMap { PasteboardItemRepresentation($0, context: context) }
                    guard let item = PasteboardItem(representations: representations, context: context) else { continue }
                    item.syncID = content.id
                    item.syncDevice = content.details.device
                    item.apply(content.details, lists: listsByID)
                    item.kindName = ClippingKind(item).storedName
                    arrivals.append((item, true, incoming))
                }
            }

            // The state is made of lasting IDs.
            try context.obtainPermanentIDs(for: Array(context.insertedObjects))
            for (item, _, incoming) in arrivals { item.noteArrival(modified: incoming.content.details.modified, recordData: incoming.recordData) }

            for record in deletions.sorted(by: { !$0.isList && $1.isList })
            {
                guard let object = try self.object(record, in: context) else { continue }
                if object.hasUnsentChanges
                {
                    object.syncRecordData = nil
                    object.syncSentState = nil
                    continue
                }

                object.stopSyncing()
                if let item = object as? PasteboardItem
                {
                    self.markForDeletion([item], in: context)
                }
                else if let list = object as? ClippingList
                {
                    // Losing the list isn't a change made here. Sent as one, it would keep clippings whose own deletion is still coming.
                    let items = list.items.filter { $0.syncID != nil && !$0.hasUnsentChanges }
                    context.delete(list)
                    context.processPendingChanges()
                    items.forEach { $0.noteSent() }
                }
            }

            for item in arrivals.filter(\.isNew).map(\.item) { try self.mergeSameCopies(as: item, in: context, replacements: &replacements) }
            try self.noteChanges(device: device, in: context, replacements: &replacements)
        }
        self.purge() // What was deleted elsewhere is only marked so far.
        self.reloadWidget()
    }
}

extension DatabaseManager
{
    /// Has iCloud delete clippings that `purge()` is about to. One that only went past this device's limit stays there
    /// if it came from another, which may keep more.
    func recordSyncDeletions(of objectIDs: [NSManagedObjectID], in context: NSManagedObjectContext) throws
    {
        guard !objectIDs.isEmpty else { return }

        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "SELF IN %@ AND syncID != nil", objectIDs)
        for item in try context.fetch(fetchRequest) where item.isMarkedForDeletion || item.syncDevice == UserDefaults.shared.syncDeviceID
        {
            if let id = item.syncID { SyncDeletion.add(id, isList: false, to: context) }
        }
    }
}

private extension DatabaseManager
{
    typealias Replacements = [(old: PasteboardItem, new: PasteboardItem)]

    static let syncLock = NSLock()

    /// Runs one step at a time, each with its own context, because the extensions' saves only reach a new one.
    func sync<T>(_ body: (NSManagedObjectContext, inout Replacements) throws -> T) throws -> T
    {
        Self.syncLock.lock()
        defer { Self.syncLock.unlock() }

        let context = self.persistentContainer.newBackgroundContext()
        return try context.performAndWait {
            var replacements = Replacements()
            let result = try body(context, &replacements)
            guard context.hasChanges else { return result }

            // A clipping the person changed at the same moment keeps that change.
            context.mergePolicy = NSMergePolicy.mergeByPropertyStoreTrump
            context.transactionAuthor = Self.syncAuthor
            try context.save()

            replacements.forEach { PasteStack.replace($0.old, with: $0.new) }
            self.refresh()
            return result
        }
    }

    func object<Object: NSManagedObject>(_ id: String, in context: NSManagedObjectContext) throws -> Object?
    {
        let fetchRequest = NSFetchRequest<Object>(entityName: Object.entity().name!)
        fetchRequest.predicate = NSPredicate(format: "syncID == %@", id)
        fetchRequest.fetchLimit = 1
        return try context.fetch(fetchRequest).first
    }

    func isWithdrawn<Object: NSManagedObject>(_ id: String, _ type: Object.Type, in context: NSManagedObjectContext) throws -> Bool
    {
        let fetchRequest = NSFetchRequest<Object>(entityName: Object.entity().name!)
        fetchRequest.predicate = NSPredicate(format: "syncWithdrawnID == %@", id)
        return try context.count(for: fetchRequest) > 0
    }

    func object(_ record: SyncChanges.Record, in context: NSManagedObjectContext) throws -> (any SyncedObject)?
    {
        if record.isList { return try self.object(record.id, in: context) as ClippingList? }
        return try self.object(record.id, in: context) as PasteboardItem?
    }

    func noteChanges(device: String, in context: NSManagedObjectContext, replacements: inout Replacements) throws
    {
        for list in try context.fetch(ClippingList.fetchRequest())
        {
            if list.isLocked { list.withdraw(from: context) } else if list.syncID == nil { list.startSyncing() }
        }
        try self.mergeSameLists(in: context)
        try context.fetch(ClippingList.fetchRequest()).filter { $0.syncID != nil }.forEach { $0.noteChange() }

        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO")
        fetchRequest.relationshipKeyPathsForPrefetching = ["representations", "lists"]
        let items = try context.fetch(fetchRequest)

        var newItems = [PasteboardItem]()
        for item in items
        {
            if !item.canSync
            {
                item.withdraw(from: context)
            }
            else if item.syncID == nil, item.expiredDate == nil
            {
                item.startSyncing()
                if item.syncDevice == nil { item.syncDevice = device }
                newItems.append(item)
            }
        }

        // iCloud can bring a copy before Universal Clipboard does.
        for item in newItems { try self.mergeSameCopies(as: item, in: context, replacements: &replacements) }

        // One past this device's limit may still be in the history of another.
        for item in items where !item.isDeleted && item.syncID != nil && item.expiredDate == nil { item.noteChange() }

        // Undo can bring back a list whose deletion wasn't sent yet.
        for deletion in try context.fetch(SyncDeletion.fetchRequest())
        {
            let record = SyncChanges.Record(id: deletion.recordName, isList: deletion.isList)
            guard let object = try self.object(record, in: context), (object as? PasteboardItem)?.isMarkedForDeletion != true else { continue }
            context.delete(deletion)
        }
    }

    /// Two devices that each had a list of the same name share one from then on.
    func mergeSameLists(in context: NSManagedObjectContext) throws
    {
        let lists = try context.fetch(ClippingList.fetchRequest()).filter { $0.syncID != nil }
        for lists in Dictionary(grouping: lists, by: { "\($0.isSmart) \($0.name.lowercased())" }).values where lists.count > 1
        {
            // Every device has to pick the same one.
            let sorted = lists.sorted { ($0.date ?? .distantPast, $0.syncID!) < ($1.date ?? .distantPast, $1.syncID!) }
            for list in sorted.dropFirst()
            {
                list.items.forEach { $0.mutableSetValue(forKey: "lists").add(sorted[0]) }
                context.delete(list)
            }
        }
    }

    func mergeSameCopies(as item: PasteboardItem, in context: NSManagedObjectContext, replacements: inout Replacements) throws
    {
        guard !item.isDeleted, item.trashedDate == nil, item.expiredDate == nil else { return }

        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "SELF != %@ AND syncID != nil AND isMarkedForDeletion == NO AND trashedDate == nil AND expiredDate == nil AND date >= %@ AND date <= %@",
                                             item, item.date.addingTimeInterval(-Self.sameCopyInterval) as NSDate, item.date.addingTimeInterval(Self.sameCopyInterval) as NSDate)
        let copies = try context.fetch(fetchRequest).filter { !$0.isDeleted && $0.canSync && $0.isSameCopy(as: item) }
        guard !copies.isEmpty else { return }

        // Every device has to keep the same one.
        let sorted = (copies + [item]).sorted { ($0.date, $0.syncID!) < ($1.date, $1.syncID!) }
        let kept = sorted[0]
        for copy in sorted.dropFirst()
        {
            kept.isPinned = kept.isPinned || copy.isPinned
            kept.isFavorite = kept.isFavorite || copy.isFavorite
            kept.customTitle = kept.customTitle ?? copy.customTitle
            kept.note = kept.note ?? copy.note
            kept.missingLists.formUnion(copy.missingLists)
            copy.lists.forEach { kept.mutableSetValue(forKey: "lists").add($0) }
            _ = kept.addContent(from: copy)

            if copy.date == UserDefaults.shared.lastShortcutClippingDate { UserDefaults.shared.lastShortcutClippingDate = kept.date }
            SyncDeletion.add(copy.syncID!, isList: false, to: context)
            replacements.append((copy, kept))
            context.delete(copy)
        }
    }

    func addToArrivedLists(_ lists: [String: ClippingList], in context: NSManagedObjectContext) throws
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "syncMissingLists != nil")
        for item in try context.fetch(fetchRequest)
        {
            let arrived = item.missingLists.filter { lists[$0] != nil }
            arrived.forEach { item.mutableSetValue(forKey: "lists").add(lists[$0]!) }
            item.missingLists.subtract(arrived)
        }
    }
}
