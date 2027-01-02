//
//  DatabaseManager.swift
//  Clipboard
//
//  Created by Riley Testut on 6/11/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import CoreData
import WidgetKit

import Roxas

private extension UserDefaults
{
    var previousHistoryToken: Data? {
        get { self.data(forKey: #function) }
        set { self.set(newValue, forKey: #function) }
    }
}

public enum PasteboardError: LocalizedError
{
    case unsupportedImageFormat
    case unsupportedItem
    case noItem
    case duplicateItem
    case privateItem
    case blankItem
    case timedOut

    /// Whether the copy was left out on purpose, so there's nothing to try again.
    public var isSkippedCopy: Bool { self == .duplicateItem || self == .privateItem || self == .blankItem }
    
    public var errorDescription: String? {
        switch self
        {
        case .unsupportedImageFormat: return NSLocalizedString("Unsupported image format.", comment: "")
        case .unsupportedItem: return NSLocalizedString("Unsupported clipboard item.", comment: "")
        case .noItem: return NSLocalizedString("No clipboard item.", comment: "")
        case .duplicateItem: return NSLocalizedString("Duplicate item.", comment: "")
        case .privateItem: return NSLocalizedString("Clipboard skipped a private item.", comment: "")
        case .blankItem: return NSLocalizedString("There was only empty text on the clipboard.", comment: "")
        case .timedOut: return NSLocalizedString("Reading the clipboard took too long.", comment: "")
        }
    }
}

/// Some of several things were saved, so saving them all again would repeat those.
public struct PartialSaveError: LocalizedError
{
    public var savedCount: Int
    public var totalCount: Int
    public var underlyingError: Error

    public var errorDescription: String? {
        String(format: NSLocalizedString("Saved %d of %d. %@", comment: "How many, then why the others weren't"), self.savedCount, self.totalCount, self.underlyingError.localizedDescription)
    }
}

private class PersistentContainer: RSTPersistentContainer
{
    override class func defaultDirectoryURL() -> URL
    {
        // Unsigned builds have no App Group entitlement, so there is no shared container to use.
        guard
            let appGroup = Bundle.main.appGroups.first,
            let sharedDirectoryURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return super.defaultDirectoryURL() }

        let databaseDirectoryURL = (TestStore.isActive ? TestStore.testDirectoryURL ?? sharedDirectoryURL : sharedDirectoryURL).appendingPathComponent("Database")
        try? FileManager.default.createDirectory(at: databaseDirectoryURL, withIntermediateDirectories: true, attributes: nil)
        
        print("Database URL:", databaseDirectoryURL)
        return databaseDirectoryURL
    }
}

/// What a save changed, so that Undo can put it back. Anything that has since left the store is skipped.
private struct ChangeReversal
{
    private let inserted: [NSManagedObject]
    private let updated: [(objectID: NSManagedObjectID, values: [String: Any])]
    private let deleted: [(entity: NSEntityDescription, values: [String: Any])]

    /// Takes the old values from a context that's about to save.
    init(of context: NSManagedObjectContext)
    {
        // Objects can be gone by the time these are used, so relationships are kept as object IDs.
        // Only unordered ones are: clippings have the other kinds, so adding or deleting a whole one can't be undone here.
        func oldValues(of object: NSManagedObject, keys: [String]) -> [String: Any]
        {
            object.committedValues(forKeys: keys).mapValues { ($0 as? Set<NSManagedObject>)?.map(\.objectID) ?? $0 }
        }

        self.inserted = Array(context.insertedObjects)
        self.updated = context.updatedObjects.map { ($0.objectID, oldValues(of: $0, keys: Array($0.changedValues().keys))) }
        self.deleted = context.deletedObjects.map { ($0.entity, oldValues(of: $0, keys: Array($0.entity.propertiesByName.keys))) }
    }

    func apply(to context: NSManagedObjectContext)
    {
        func set(_ values: [String: Any], on object: NSManagedObject)
        {
            for (key, value) in values
            {
                if let objectIDs = value as? [NSManagedObjectID]
                {
                    object.setValue(NSSet(array: objectIDs.compactMap { try? context.existingObject(with: $0) }), forKey: key)
                }
                else
                {
                    object.setValue(value is NSNull ? nil : value, forKey: key)
                }
            }
        }

        for (objectID, values) in self.updated
        {
            guard let object = try? context.existingObject(with: objectID) else { continue }

            // Its old lists would take a clipping out of a locked one it has gone into since.
            let isLocked = (object as? PasteboardItem)?.isLocked == true
            set(isLocked ? values.filter { $0.key != "lists" } : values, on: object)
        }

        // A deleted list gets its clippings back here, after their own changes are undone.
        for (entity, values) in self.deleted
        {
            let object = NSManagedObject(entity: entity, insertInto: context)
            set(values, on: object)

            // iCloud may have deleted it by now, so it has to be sent again.
            for key in ["syncSentState", "syncRecordData"] where entity.attributesByName[key] != nil { object.setValue(nil, forKey: key) }
        }
        self.inserted.compactMap { try? context.existingObject(with: $0.objectID) }.forEach(context.delete)
    }
}

public class DatabaseManager
{
    private let saveLock = NSLock()

    public static let shared = DatabaseManager()
    
    public let persistentContainer: RSTPersistentContainer
    
    public private(set) var isStarted = false
    
    /// Records the changes that `saveViewContext()` saves. Set it to the undo manager of the history on screen.
    public weak var undoManager: UndoManager?

    /// The last change the view context has seen. It starts at the state the store was loaded in, so that a launch never
    /// replays older history. Used on the main thread once the store has loaded, along with the two below.
    private var mergedHistoryToken: NSPersistentHistoryToken?
    private var isRefreshing = false
    private var needsRefresh = false

    private var prepareCompletionHandlers = [(Result<Void, Error>) -> Void]()
    private let dispatchQueue = DispatchQueue(label: "com.rileytestut.Clip.DatabaseManager")
    
    private var previousHistoryToken: NSPersistentHistoryToken? {
        set {
            guard let value = newValue else {
                UserDefaults.shared.previousHistoryToken = nil
                return
            }
            
            let data = try? NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: true)
            UserDefaults.shared.previousHistoryToken = data
        }
        get {
            guard let data = UserDefaults.shared.previousHistoryToken else { return nil }
            
            let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSPersistentHistoryToken.self, from: data)
            return token
        }
    }
    
    private init()
    {
        self.persistentContainer = PersistentContainer(name: "Model", bundle: Bundle(for: DatabaseManager.self))
    }

    /// A manager with its own store on disk, for tests. The model is shared, as Core Data can't tell which of two a class belongs to.
    init(storeURL: URL)
    {
        self.persistentContainer = PersistentContainer(name: "Model", managedObjectModel: DatabaseManager.shared.persistentContainer.managedObjectModel)
        self.persistentContainer.persistentStoreDescriptions = [NSPersistentStoreDescription(url: storeURL)]
    }

    /// Switches the store to an in-memory one before it is loaded, so the
    /// prepare/save path can be exercised deterministically in tests without touching
    /// disk or an App Group. Must be called before `prepare`.
    public func useInMemoryStoreForTesting()
    {
        self.persistentContainer.persistentStoreDescriptions.forEach { $0.type = NSInMemoryStoreType }
    }

    public func prepare(completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        func finish(_ result: Result<Void, Error>)
        {
            self.dispatchQueue.async {
                switch result
                {
                case .success: self.isStarted = true
                case .failure: break
                }
                
                self.prepareCompletionHandlers.forEach { $0(result) }
                self.prepareCompletionHandlers.removeAll()
            }
        }
        
        self.dispatchQueue.async {
            self.prepareCompletionHandlers.append(completionHandler)
            guard self.prepareCompletionHandlers.count == 1 else { return }
            
            guard !self.isStarted else { return finish(.success(())) }
            
            self.persistentContainer.persistentStoreDescriptions.first?.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            
            self.persistentContainer.loadPersistentStores { (description, error) in
                self.mergedHistoryToken = self.persistentContainer.persistentStoreCoordinator.currentPersistentHistoryToken(fromStores: nil)

                let result = Result(description, error).map { _ in () }
                finish(result)
                
                self.purge()
            }
        }
    }
    
    /// Whether a clipping was saved after the given date.
    ///
    /// The app and the notification service extension share this store, so the app can
    /// tell whether the extension managed to save a copy.
    public func hasItemSaved(after date: Date, completionHandler: @escaping (Bool) -> Void)
    {
        self.persistentContainer.performBackgroundTask { (context) in
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = NSPredicate(format: "date > %@", date as NSDate)
            fetchRequest.fetchLimit = 1

            do
            {
                let count = try context.count(for: fetchRequest)
                completionHandler(count > 0)
            }
            catch
            {
                completionHandler(false)
            }
        }
    }

    /// Posted when the app deleted history that this process hadn't merged yet, as a suspended keyboard can miss.
    public static let didLoseHistoryNotification = Notification.Name("DatabaseManagerDidLoseHistoryNotification")

    /// Posted on the main thread after anything in the history changed, here or in an extension.
    public static let didChangeNotification = Notification.Name("DatabaseManagerDidChangeNotification")

    /// Shows what the widget, the extensions and the app's own background saves changed in the store.
    public func refresh()
    {
        guard Thread.isMainThread else { return DispatchQueue.main.async { self.refresh() } }

        // The first fetch comes after the store loads, so it already sees everything saved before then.
        guard self.isStarted else { return }

        // Returning to the app and hearing about a save often ask at the same moment, and would merge the same history twice.
        guard !self.isRefreshing else {
            self.needsRefresh = true
            return
        }

        self.isRefreshing = true
        self.needsRefresh = false

        let token = self.mergedHistoryToken

        self.persistentContainer.performBackgroundTask { (context) in
            var transactions = [NSPersistentHistoryTransaction]()

            do
            {
                let result = try context.execute(NSPersistentHistoryChangeRequest.fetchHistory(after: token)) as? NSPersistentHistoryResult
                transactions = result?.result as? [NSPersistentHistoryTransaction] ?? []
            }
            catch let error as CocoaError where error.code.rawValue == NSPersistentHistoryTokenExpiredError && token != nil
            {
                DispatchQueue.main.async {
                    self.mergedHistoryToken = nil
                    self.needsRefresh = true

                    // Some changes can't be merged any more, so the fetches have to run again.
                    self.persistentContainer.viewContext.refreshAllObjects()
                    NotificationCenter.default.post(name: Self.didLoseHistoryNotification, object: self)
                }
            }
            catch
            {
                print("Failed to fetch change history.", error)
            }

            let changes = transactions.map { $0.objectIDNotification().userInfo ?? [:] }
            let lastToken = transactions.last?.token

            DispatchQueue.main.async {
                if let lastToken
                {
                    // Record progress first, so a merge that goes wrong is never tried again.
                    self.mergedHistoryToken = lastToken

                    // `purge()` deletes the history before this token, and the app still needs what only an extension has seen.
                    if !Self.isExtension { self.previousHistoryToken = lastToken }
                }

                // The widget and the extensions save from their own processes. This call also updates the row cache,
                // without which a clipping trashed in the widget stays in the list.
                changes.forEach { NSManagedObjectContext.mergeChanges(fromRemoteContextSave: $0, into: [self.persistentContainer.viewContext]) }
                if !changes.isEmpty
                {
                    self.scheduleDeletions()
                    NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
                }

                self.isRefreshing = false
                if self.needsRefresh { self.refresh() }
            }
        }
    }

    /// The next one that `scheduleDeletions()` set up.
    private var scheduledPurge: DispatchWorkItem?

    private static let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")

    /// The Control Center switch that pauses saving.
    public static let pauseControlKind = "ClipboardPauseSaving"

    /// Shows a change to the history in the widget, and a pause in Control Center. The widget calls this for itself, so its own process has nothing to do.
    public func reloadWidget()
    {
        guard CaptureSource.current != .widget else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: "ClipboardReader")
        ControlCenter.shared.reloadControls(ofKind: Self.pauseControlKind)
    }

    /// Saves the person's changes. Undo can reverse them, unless `canUndo` is false.
    ///
    /// The view context has no undo manager of its own. Core Data's crashes when it hears about a change to a clipping
    /// that's already gone from the store, even while undo registration is disabled.
    public func saveViewContext(canUndo: Bool = true) throws
    {
        let context = self.persistentContainer.viewContext
        guard context.hasChanges else { return }

        let undoManager = canUndo ? self.undoManager : nil
        let reversal = undoManager.map { _ in ChangeReversal(of: context) }

        // Lists and the Paste Stack find a new clipping by its ID, which has to be the lasting one.
        try context.obtainPermanentIDs(for: Array(context.insertedObjects))
        try context.save()
        self.reloadWidget()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)

        guard let undoManager, let reversal else { return }
        undoManager.registerUndo(withTarget: self) { (manager) in
            reversal.apply(to: context)

            // Saving while undoing registers the redo.
            do { try manager.saveViewContext() }
            catch
            {
                print("Failed to undo.", error)
                context.rollback()
            }
        }
    }

    /// Moves clippings past the history limit to Older Clippings, and deletes the ones kept there long enough.
    ///
    /// - Parameter returnsOlderClippings: Whether the history fills up again from Older Clippings, for when the limit changes.
    ///   Otherwise deleting a clipping would bring back one that had left.
    public func purge(returnsOlderClippings: Bool = false)
    {
        // In-memory contexts don't support history tracking.
        guard let description = self.persistentContainer.persistentStoreDescriptions.first, description.type != NSInMemoryStoreType else { return }
        
        self.persistentContainer.performBackgroundTask { (context) in
            if let token = self.previousHistoryToken
            {
                let deleteHistoryRequest = NSPersistentHistoryChangeRequest.deleteHistory(before: token)
                
                do { try context.execute(deleteHistoryRequest) }
                catch { print("Failed to delete persistent distory.", error) }
            }

            do
            {
                let expiredObjectIDs = try self.expiredObjectIDs(in: context, returnsOlderClippings: returnsOlderClippings)
                try self.recordSyncDeletions(of: expiredObjectIDs, in: context)

                if context.hasChanges
                {
                    // The widget and the app can do this at the same time, and come to the same answer.
                    context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
                    context.transactionAuthor = Bundle.main.bundleIdentifier
                    try context.save()
                    DispatchQueue.main.async { self.refresh() }
                }

                guard !expiredObjectIDs.isEmpty else { return }

                let batchDeleteRequest = NSBatchDeleteRequest(objectIDs: expiredObjectIDs)
                batchDeleteRequest.resultType = .resultTypeObjectIDs
                
                guard
                    let result = try context.execute(batchDeleteRequest) as? NSBatchDeleteResult,
                    let deletedObjectIDs = result.result as? [NSManagedObjectID]
                else { return }
                
                let changes = [NSDeletedObjectsKey: deletedObjectIDs]
                
                DispatchQueue.main.async {
                    NSManagedObjectContext.mergeChanges(fromRemoteContextSave: changes, into: [self.persistentContainer.viewContext])
                }
            }
            catch
            {
                print("Failed to delete pasteboard items.", error)
            }
        }
    }

    /// The clipping with an object URI, unless it's gone. Call this on the main thread.
    public func clipping(at uri: URL) -> PasteboardItem?
    {
        guard uri.scheme == "x-coredata", let objectID = self.persistentContainer.persistentStoreCoordinator.managedObjectID(forURIRepresentation: uri) else { return nil }
        return try? self.persistentContainer.viewContext.existingObject(with: objectID) as? PasteboardItem
    }

    /// How long a clipping past the history limit can still be put back.
    public static let recoveryPeriod: TimeInterval = 30 * 24 * 60 * 60

    /// How much space those clippings' images and documents can take together. The ones that expired first go first.
    static let recoverySize = 200 * .bytesPerMegabyte

    static let recoveryCount = 1_000

    /// The clippings to delete: those marked for it, and those that went past the history limit a while ago.
    /// Records in the context when each one went past the limit.
    func expiredObjectIDs(in context: NSManagedObjectContext, returnsOlderClippings: Bool = false, now: Date = Date(), recoverySize: Int = DatabaseManager.recoverySize) throws -> [NSManagedObjectID]
    {
        func objectIDs(for fetchRequest: NSFetchRequest<PasteboardItem>) throws -> [NSManagedObjectID]
        {
            let fetchRequest = fetchRequest as! NSFetchRequest<NSManagedObjectID>
            fetchRequest.resultType = .managedObjectIDResultType
            return try context.fetch(fetchRequest)
        }

        // A code that's due counts as marked.
        let dueFetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        dueFetchRequest.predicate = NSPredicate(format: "\(PasteboardItem.scheduledDeletionFormat) AND deletionDate <= %@", now as NSDate)
        let dueItems = try context.fetch(dueFetchRequest)
        if !dueItems.isEmpty { self.markForDeletion(dueItems, in: context) }

        // List what exists before deciding what to keep. The widget saves right after it loads the
        // store, and a clipping saved while this runs must not count as one to delete.
        let existingObjectIDs = try objectIDs(for: PasteboardItem.fetchRequest())
        var keptObjectIDs = try Set(objectIDs(for: PasteboardItem.recentFetchRequest()))
        if !returnsOlderClippings
        {
            let olderFetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            olderFetchRequest.predicate = NSPredicate(format: "expiredDate != nil")
            keptObjectIDs.subtract(try objectIDs(for: olderFetchRequest))
        }
        keptObjectIDs.formUnion(try objectIDs(for: PasteboardItem.protectedFetchRequest()))

        func items(_ format: String, _ arguments: Any...) throws -> [PasteboardItem]
        {
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = NSPredicate(format: format, argumentArray: arguments)
            return try context.fetch(fetchRequest)
        }

        // A higher limit, a pin or a star brings a clipping back into the history.
        for item in try items("expiredDate != nil AND SELF IN %@", keptObjectIDs) { item.expiredDate = nil }

        // The store knows about marks the widget has just made, while a clipping already in memory may not.
        let markedFetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        markedFetchRequest.predicate = NSPredicate(format: "%K == YES", #keyPath(PasteboardItem.isMarkedForDeletion))
        var deletedObjectIDs = try objectIDs(for: markedFetchRequest)
        keptObjectIDs.formUnion(deletedObjectIDs)

        var recoverableItems = [PasteboardItem]()

        for item in try items("SELF IN %@", existingObjectIDs.filter { !keptObjectIDs.contains($0) })
        {
            if item.expiredDate == nil
            {
                item.expiredDate = now
                item.expiredSize = autoreleasepool { Int64(item.representations.reduce(0) { $0 + ($1.dataValue?.count ?? 0) }) }
            }

            if now.timeIntervalSince(item.expiredDate ?? now) > Self.recoveryPeriod
            {
                deletedObjectIDs.append(item.objectID)
            }
            else
            {
                recoverableItems.append(item)
            }
        }

        var size = 0
        recoverableItems.sort { ($0.expiredDate ?? now, $0.date) > ($1.expiredDate ?? now, $1.date) }
        for (index, item) in recoverableItems.enumerated()
        {
            size += Int(item.expiredSize)

            // Text takes no space worth counting, so deleting it wouldn't make any.
            if (item.expiredSize > 0 && size > recoverySize) || index >= Self.recoveryCount { deletedObjectIDs.append(item.objectID) }
        }

        return deletedObjectIDs
    }

    /// Saves the category of clippings that still have none. The ones sorted by hand meanwhile keep theirs.
    public func setCategories(_ categories: [NSManagedObjectID: SmartCategory?], in context: NSManagedObjectContext) throws
    {
        for (objectID, category) in categories
        {
            guard let item = try? context.existingObject(with: objectID) as? PasteboardItem, item.needsCategory else { continue }
            item.category = category
        }
        guard context.hasChanges else { return }

        // A clipping the person changed at the same moment keeps that change.
        context.mergePolicy = NSMergePolicy.mergeByPropertyStoreTrump
        context.transactionAuthor = Bundle.main.bundleIdentifier
        try context.save()
        self.refresh()
    }

    /// Saves the words found in clippings' images.
    public func setRecognizedText(_ texts: [NSManagedObjectID: String], in context: NSManagedObjectContext) throws
    {
        for (objectID, text) in texts
        {
            (try? context.existingObject(with: objectID) as? PasteboardItem)?.recognizedText = text
        }
        guard context.hasChanges else { return }

        // As in `setCategories`.
        context.mergePolicy = NSMergePolicy.mergeByPropertyStoreTrump
        context.transactionAuthor = Bundle.main.bundleIdentifier
        try context.save()
        self.refresh()
    }

    /// Marks what was copied since a date for `purge()` to delete, wherever it is now. Pins, favorites, clippings in a
    /// list and those put back from Older Clippings stay. Returns how many there were.
    @discardableResult
    public func markForDeletion(copiedSince date: Date, in context: NSManagedObjectContext) throws -> Int
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO AND date >= %@ AND isPinned == NO AND isFavorite == NO AND lists.@count == 0 AND restoredDate == nil", date as NSDate)

        let items = try context.fetch(fetchRequest)
        self.markForDeletion(items, in: context)
        return items.count
    }

    /// Deletes a sign-in code once it has been copied from the history.
    func deleteAfterCopying(_ item: PasteboardItem)
    {
        guard item.scheduledDeletionDate != nil, item.managedObjectContext === self.persistentContainer.viewContext else { return }
        item.deletionDate = Date()
        try? self.saveViewContext(canUndo: false)

        // The keyboard hides it, and leaves the rest to the app.
        if !Self.isExtension { self.purge() }
    }

    /// Runs `purge()` when the next sign-in code is due. While the app is suspended that waits until it runs again.
    public func scheduleDeletions()
    {
        guard !Self.isExtension else { return }

        self.persistentContainer.performBackgroundTask { (context) in
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = NSPredicate(format: PasteboardItem.scheduledDeletionFormat)
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: "deletionDate", ascending: true)]
            fetchRequest.fetchLimit = 1
            guard let date = (try? context.fetch(fetchRequest))?.first?.deletionDate else { return }

            DispatchQueue.main.async {
                self.scheduledPurge?.cancel()
                let purge = DispatchWorkItem { [weak self] in
                    self?.purge()
                    self?.scheduleDeletions()
                }
                self.scheduledPurge = purge
                DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(date.timeIntervalSinceNow + 1, 10), execute: purge)
            }
        }
    }

    /// Marks clippings for `purge()` to delete, and makes sure the copy still on the pasteboard doesn't bring one back.
    public func markForDeletion(_ items: [PasteboardItem], in context: NSManagedObjectContext)
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        fetchRequest.fetchLimit = 1

        // Only the newest clipping can still be on the pasteboard.
        if let newestItem = try? context.fetch(fetchRequest).first, items.contains(newestItem)
        {
            UserDefaults.shared.deletedCopyDigests = Array(newestItem.contentDigests)
        }

        items.forEach { $0.isMarkedForDeletion = true }
    }

    /// Works out the kind of clippings saved before kinds were stored, or by an older version of the code detector.
    /// It takes a while, so it runs in the background and the clippings appear in their filters when it's done.
    public func classifyClippings()
    {
        self.persistentContainer.performBackgroundTask { (context) in
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = NSPredicate(format: "kindName == nil OR NOT (kindName BEGINSWITH %@)", ClippingKind.storedPrefix)
            fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]

            do
            {
                let items = try context.fetch(fetchRequest)
                guard !items.isEmpty else { return }

                for item in items
                {
                    // Reading formatted text makes temporary objects as large as the text.
                    autoreleasepool { item.kindName = ClippingKind(item).storedName }
                }

                // A clipping the person changed meanwhile keeps that change.
                context.mergePolicy = NSMergePolicy.mergeByPropertyStoreTrump
                context.transactionAuthor = Bundle.main.bundleIdentifier
                try context.save()
                self.refresh()
            }
            catch
            {
                print("Failed to classify clippings.", error)
            }
        }
    }
}

public extension DatabaseManager
{
    /// Saves what's on the pasteboard. Set `isNewCopy` to false when it may have been there for a while, so that a
    /// clipping the person has since removed isn't saved again.
    func savePasteboard(isNewCopy: Bool = true, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        do
        {
            guard !UIPasteboard.general.hasColors else {
                throw PasteboardError.unsupportedItem // Accessing UIPasteboard.items causes crash as of iOS 12.3 if it contains a UIColor.
            }
            
            print("Did update pasteboard!")
            
            let itemProviders = UIPasteboard.general.itemProviders
            guard !itemProviders.isEmpty else { throw PasteboardError.noItem }
            guard !itemProviders.contains(where: { $0.registeredTypeIdentifiers.contains(UTI.clipping) }) else { throw PasteboardError.duplicateItem } // Ignore copies that we made from the app.
            
            guard !PrivateCopy.isMarkedPrivate(types: itemProviders.flatMap(\.registeredTypeIdentifiers)) else { throw PasteboardError.privateItem }

            let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
            self.savePasteboard(in: context, isNewCopy: isNewCopy, representationProvider: { (completionHandler) in
                PasteboardItemRepresentation.representations(for: itemProviders, in: context, completionHandler: completionHandler)
            }, completionHandler: completionHandler)
        }
        catch
        {
            completionHandler(.failure(error))
        }
    }
    
    /// Saves a snapshot read directly from the pasteboard daemon.
    ///
    /// `snapshot` contains one dictionary per pasteboard item, mapping UTI to data.
    /// Set `isFromShortcut` for a copy a shortcut passed on, which can hold fewer formats than the copy did.
    func savePasteboard(snapshot: [[String: Data]], isFromShortcut: Bool = false, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        // Ignore copies that we made from the app.
        guard !snapshot.contains(where: { $0.keys.contains(UTI.clipping) }) else {
            completionHandler(.failure(PasteboardError.duplicateItem))
            return
        }
        
        guard !PrivateCopy.isMarkedPrivate(types: snapshot.flatMap(\.keys)) else {
            completionHandler(.failure(PasteboardError.privateItem))
            return
        }

        guard !snapshot.isEmpty else {
            completionHandler(.failure(PasteboardError.noItem))
            return
        }
        
        print("Did read pasteboard from daemon!")
        
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        self.savePasteboard(in: context, isFromShortcut: isFromShortcut, representationProvider: { (completionHandler) in
            PasteboardItemRepresentation.representations(for: snapshot, in: context, completionHandler: completionHandler)
        }, completionHandler: completionHandler)
    }

    /// Saves a copy a shortcut passed on, and notes how it went.
    ///
    /// Shortcuts shows a notification for every error its action throws, and the automation runs several times for a copy
    /// that isn't saved. So this only throws what isn't about the copy itself, such as a store that can't be written.
    ///
    /// - Returns: Whether the copy is dealt with. If not, it's still waiting, and counts as missed unless another try saves it.
    func saveShortcutCopy(_ snapshot: [[String: Data]], ledger: CaptureLedger = .shared) async throws -> Bool
    {
        let result: Result<Void, Error> = await withCheckedContinuation { (continuation) in
            self.savePasteboard(snapshot: snapshot, isFromShortcut: true) { continuation.resume(returning: $0) }
        }
        ledger.recordSave(result, changeCount: 0, snapshot: snapshot)

        do { try result.get() }
        catch let error as PasteboardError { return error.isSkippedCopy } // For a duplicate, two notifications close together both read the newer copy.
        return true
    }
}

public extension DatabaseManager
{
    /// Saves what was dropped, shared or pasted, following the same rules as a copy. Each thing becomes a clipping, with the
    /// first one on top, unless they were copied together.
    ///
    /// - Parameter isDrop: Whether they were dragged. Those can only be read right away, so they're all read at once.
    func saveDroppedItems(_ itemProviders: [NSItemProvider], to listID: NSManagedObjectID? = nil, asOneClipping: Bool = false, isDrop: Bool = false, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        typealias Loader = (NSManagedObjectContext, @escaping ([PasteboardItemRepresentation]) -> Void) -> Void

        let batches = asOneClipping ? [itemProviders] : itemProviders.map { [$0] }
        let isPrivate = batches.map { PrivateCopy.isMarkedPrivate(types: $0.flatMap(\.registeredTypeIdentifiers)) }
        let stackIndex = PasteStack.current.clippingURIs.count

        func save(_ loaders: [Loader])
        {
            var results = [Result<Void, Error>]()

            func finish()
            {
                let errors = results.compactMap { (result) in if case .failure(let error) = result { return error } else { return nil } }
                let failures = errors.filter { $0 as? PasteboardError != .duplicateItem }
                let savedCount = results.count - errors.count

                guard let error = failures.first ?? (savedCount == 0 ? errors.first : nil) else { return completionHandler(.success(())) }
                completionHandler(.failure(savedCount == 0 ? error : PartialSaveError(savedCount: savedCount, totalCount: results.count, underlyingError: error)))
            }

            // One that can't be saved doesn't hold up the rest.
            func saveNext(_ remaining: Range<Int>)
            {
                guard let index = remaining.last else { return finish() }

                func next(_ result: Result<Void, Error>)
                {
                    results.append(result)
                    saveNext(remaining.dropLast())
                }

                guard !isPrivate[index] else { return next(.failure(PasteboardError.privateItem)) }

                let context = self.persistentContainer.newBackgroundContext()
                self.savePasteboard(in: context, listID: listID, stackIndex: stackIndex, representationProvider: { loaders[index](context, $0) }, completionHandler: next)
            }

            saveNext(loaders.indices)
        }

        guard isDrop else
        {
            return save(batches.map { (batch) in { PasteboardItemRepresentation.representations(for: batch, in: $0, completionHandler: $1) } })
        }

        PasteboardItemRepresentation.loadSnapshots(of: itemProviders) { (snapshots) in
            let batches = asOneClipping ? [snapshots] : snapshots.map { [$0] }
            DispatchQueue.main.async {
                save(batches.map { (batch) in { PasteboardItemRepresentation.representations(for: batch, in: $0, completionHandler: $1) } })
            }
        }
    }
}

extension DatabaseManager
{
    func savePasteboard(in context: NSManagedObjectContext, isNewCopy: Bool = true, isFromShortcut: Bool = false, listID: NSManagedObjectID? = nil, stackIndex: Int? = nil, representationProvider: @escaping (@escaping ([PasteboardItemRepresentation]) -> Void) -> Void, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        representationProvider { (representations) in
            // Two saves of one copy at the same moment would each miss the other's when checking for duplicates.
            self.saveLock.lock()
            defer { self.saveLock.unlock() }

            do
            {
                guard let pasteboardItem = PasteboardItem(representations: representations, context: context) else { throw PasteboardError.noItem }
                guard !pasteboardItem.isBlank else { throw PasteboardError.blankItem }
                if UserDefaults.shared.cleansLinks { pasteboardItem.cleanLinks() }
                
                let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
                if isNewCopy
                {
                    fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil AND (\(PasteboardItem.unlockedFormat) OR ANY lists == %@)", #keyPath(PasteboardItem.isMarkedForDeletion),
                                                         listID.flatMap { try? context.existingObject(with: $0) } ?? NSNull()) // A locked clipping isn't there to be found, unless this goes to its list.
                }
                else if !pasteboardItem.contentDigests.isDisjoint(with: UserDefaults.shared.deletedCopyDigests)
                {
                    throw PasteboardError.duplicateItem
                }
                fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
                fetchRequest.relationshipKeyPathsForPrefetching = ["representations"]
                fetchRequest.includesPendingChanges = false
                fetchRequest.fetchLimit = 1
                
                var isAddedToPreviousItem = false
                if let previousItem = try context.fetch(fetchRequest).first
                {
                    if pasteboardItem.isIdentical(to: previousItem)
                    {
                        // A shortcut saves the words without the formats of the app they came from.
                        let hasNewFormats = previousItem.date == UserDefaults.shared.lastShortcutClippingDate && !previousItem.isMarkedForDeletion
                            && previousItem.trashedDate == nil && previousItem.addContent(from: pasteboardItem)

                        // It's here already, but maybe not in the list it was saved to.
                        let list = listID.flatMap { try? context.existingObject(with: $0) as? ClippingList }.flatMap { previousItem.lists.contains($0) ? nil : $0 }
                        guard hasNewFormats || list != nil else { throw PasteboardError.duplicateItem }

                        if let list { previousItem.mutableSetValue(forKey: "lists").add(list) }
                        context.delete(pasteboardItem)
                        isAddedToPreviousItem = true
                    }
                    // The app and a shortcut can both read one copy, and only the app gets all of its formats.
                    else if !isNewCopy || isFromShortcut || previousItem.date == UserDefaults.shared.lastShortcutClippingDate
                    {
                        if pasteboardItem.hasSameContent(as: previousItem)
                        {
                            // A shortcut may have saved the words alone, or one photo of several, so keep the rest when it comes.
                            guard previousItem.date == UserDefaults.shared.lastShortcutClippingDate,
                                  !previousItem.isMarkedForDeletion, previousItem.trashedDate == nil,
                                  previousItem.addContent(from: pasteboardItem) else { throw PasteboardError.duplicateItem }

                            context.delete(pasteboardItem)
                            isAddedToPreviousItem = true
                        }
                    }
                }
                
                // Copies collected for the Paste Stack each need a clipping of their own, even when two are the same.
                var repeatedItem: PasteboardItem?
                if !isAddedToPreviousItem, UserDefaults.shared.movesRepeatedCopies, !PasteStack.current.isCollecting,
                   let item = try pasteboardItem.earlierCopy(isFromShortcut: isFromShortcut, in: context)
                {
                    item.replaceAppFormats(from: pasteboardItem)
                    item.date = pasteboardItem.date
                    item.restoredDate = nil // It was copied now, so Clear Last 15 Minutes takes it too.
                    if let listID, let list = try? context.existingObject(with: listID) { item.mutableSetValue(forKey: "lists").add(list) }
                    context.delete(pasteboardItem)
                    repeatedItem = item
                    isAddedToPreviousItem = true
                }

                guard isAddedToPreviousItem || pasteboardItem.preferredRepresentation != nil else { throw PasteboardError.unsupportedItem }

                if !isAddedToPreviousItem, UserDefaults.shared.skipsLikelySecrets || UserDefaults.shared.deletesSignInCodes, let text = pasteboardItem.contentText
                {
                    if UserDefaults.shared.deletesSignInCodes, PrivateCopy.looksLikeSignInCode(text)
                    {
                        pasteboardItem.deletionDate = Date().addingTimeInterval(PasteboardItem.signInCodeLifetime)
                    }
                    else if UserDefaults.shared.skipsLikelySecrets, PrivateCopy.looksLikeSecret(text)
                    {
                        throw PasteboardError.privateItem
                    }
                }
                
                if !isAddedToPreviousItem { pasteboardItem.kindName = ClippingKind(pasteboardItem).storedName }

                if !isAddedToPreviousItem, let listID, let list = try? context.existingObject(with: listID) { pasteboardItem.mutableSetValue(forKey: "lists").add(list) }

                context.transactionAuthor = Bundle.main.bundleIdentifier
                try context.save()
                if !isAddedToPreviousItem, PasteStack.current.isCollecting { PasteStack.insert(pasteboardItem, at: stackIndex) }
                UserDefaults.shared.deletedCopyDigests = []
                if isFromShortcut, let item = isAddedToPreviousItem ? repeatedItem : pasteboardItem { UserDefaults.shared.lastShortcutClippingDate = item.date }
                
                let center = CFNotificationCenterGetDarwinNotifyCenter()
                CFNotificationCenterPostNotification(center, .didChangePasteboard, nil, nil, true)
                self.reloadWidget()
                self.scheduleDeletions()

                DispatchQueue.main.async {
                    completionHandler(.success(()))
                }
            }
            catch
            {
                DispatchQueue.main.async {
                    print("Failed to handle pasteboard item.", error)
                    completionHandler(.failure(error))
                }
            }
        }
    }
}
