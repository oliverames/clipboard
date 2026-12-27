//
//  DatabaseManager.swift
//  Clipboard
//
//  Created by Riley Testut on 6/11/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import CoreData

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
    case timedOut
    
    public var errorDescription: String? {
        switch self
        {
        case .unsupportedImageFormat: return NSLocalizedString("Unsupported image format.", comment: "")
        case .unsupportedItem: return NSLocalizedString("Unsupported clipboard item.", comment: "")
        case .noItem: return NSLocalizedString("No clipboard item.", comment: "")
        case .duplicateItem: return NSLocalizedString("Duplicate item.", comment: "")
        case .privateItem: return NSLocalizedString("Clipboard skipped a private item.", comment: "")
        case .timedOut: return NSLocalizedString("Reading the clipboard took too long.", comment: "")
        }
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

        let databaseDirectoryURL = sharedDirectoryURL.appendingPathComponent("Database")
        try? FileManager.default.createDirectory(at: databaseDirectoryURL, withIntermediateDirectories: true, attributes: nil)
        
        print("Database URL:", databaseDirectoryURL)
        return databaseDirectoryURL
    }
}

public class DatabaseManager
{
    private let saveLock = NSLock()

    public static let shared = DatabaseManager()
    
    public let persistentContainer: RSTPersistentContainer = PersistentContainer(name: "Model", bundle: Bundle(for: DatabaseManager.self))
    
    public private(set) var isStarted = false
    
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

    public func refresh()
    {
        DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
            let fetchRequest = NSPersistentHistoryChangeRequest.fetchHistory(after: self.previousHistoryToken)
            
            do
            {
                guard
                    let result = try context.execute(fetchRequest) as? NSPersistentHistoryResult,
                    let transactions = result.result as? [NSPersistentHistoryTransaction]
                else { return }
                
                DispatchQueue.main.async {
                    
                    self.persistentContainer.viewContext.undoManager?.disableUndoRegistration()
                    defer { self.persistentContainer.viewContext.undoManager?.enableUndoRegistration() }
                    
                    for transaction in transactions
                    {
                        // The widget and the extensions save from their own processes. This call also updates the row cache,
                        // without which a clipping trashed in the widget stays in the list.
                        NSManagedObjectContext.mergeChanges(fromRemoteContextSave: transaction.objectIDNotification().userInfo ?? [:], into: [self.persistentContainer.viewContext])
                    }
                    
                    if let token = transactions.last?.token
                    {
                        self.previousHistoryToken = token
                    }
                }
            }
            catch let error as CocoaError where error.code.rawValue == NSPersistentHistoryTokenExpiredError
            {
                self.previousHistoryToken = nil
                self.refresh()
            }
            catch
            {
                print("Failed to fetch change history.", error)
            }
        }
    }
    
    public func purge()
    {
        // In-memory contexts don't support history tracking.
        guard let description = DatabaseManager.shared.persistentContainer.persistentStoreDescriptions.first, description.type != NSInMemoryStoreType else { return }
        
        DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
            if let token = self.previousHistoryToken
            {
                let deleteHistoryRequest = NSPersistentHistoryChangeRequest.deleteHistory(before: token)
                
                do { try context.execute(deleteHistoryRequest) }
                catch { print("Failed to delete persistent distory.", error) }
            }
            
            self.eraseLocations(in: context)

            do
            {
                let expiredObjectIDs = try self.expiredObjectIDs(in: context)
                guard !expiredObjectIDs.isEmpty else { return }

                let batchDeleteRequest = NSBatchDeleteRequest(objectIDs: expiredObjectIDs)
                batchDeleteRequest.resultType = .resultTypeObjectIDs
                
                guard
                    let result = try context.execute(batchDeleteRequest) as? NSBatchDeleteResult,
                    let deletedObjectIDs = result.result as? [NSManagedObjectID]
                else { return }
                
                let changes = [NSDeletedObjectsKey: deletedObjectIDs]
                
                DispatchQueue.main.async {
                    NSManagedObjectContext.mergeChanges(fromRemoteContextSave: changes, into: [DatabaseManager.shared.persistentContainer.viewContext])
                }
            }
            catch
            {
                print("Failed to delete pasteboard items.", error)
            }
        }
    }

    /// The clippings to delete: those marked for it, and those past the history limit.
    func expiredObjectIDs(in context: NSManagedObjectContext) throws -> [NSManagedObjectID]
    {
        func objectIDs(for fetchRequest: NSFetchRequest<PasteboardItem>) throws -> [NSManagedObjectID]
        {
            let fetchRequest = fetchRequest as! NSFetchRequest<NSManagedObjectID>
            fetchRequest.resultType = .managedObjectIDResultType
            return try context.fetch(fetchRequest)
        }

        // List what exists before deciding what to keep. The widget saves right after it loads the
        // store, and a clipping saved while this runs must not count as one to delete.
        let existingObjectIDs = try objectIDs(for: PasteboardItem.fetchRequest())
        let keptObjectIDs = try Set(objectIDs(for: PasteboardItem.recentFetchRequest()) + objectIDs(for: PasteboardItem.protectedFetchRequest()))
        return existingObjectIDs.filter { !keptObjectIDs.contains($0) }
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

    /// Builds before December 2026 saved where each clipping was copied. Nothing reads that now, so it's cleared.
    private func eraseLocations(in context: NSManagedObjectContext)
    {
        let request = NSBatchUpdateRequest(entity: PasteboardItem.entity())
        request.predicate = NSPredicate(format: "latitude != nil OR longitude != nil OR placeName != nil")
        request.propertiesToUpdate = ["latitude", "longitude", "placeName"].reduce(into: [:]) { $0[$1] = NSExpression(forConstantValue: nil) }

        do { try context.execute(request) }
        catch { print("Failed to erase saved locations.", error) }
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
            
            guard let itemProvider = UIPasteboard.general.itemProviders.first else { throw PasteboardError.noItem }
            guard !itemProvider.registeredTypeIdentifiers.contains(UTI.clipping) else { throw PasteboardError.duplicateItem } // Ignore copies that we made from the app.
            
            guard !PrivateCopy.isMarkedPrivate(types: UIPasteboard.general.itemProviders.flatMap(\.registeredTypeIdentifiers)) else { throw PasteboardError.privateItem }

            let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
            self.savePasteboard(in: context, isNewCopy: isNewCopy, representationProvider: { (completionHandler) in
                PasteboardItemRepresentation.representations(for: itemProvider, in: context, completionHandler: completionHandler)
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

        guard let itemSnapshot = snapshot.first else {
            completionHandler(.failure(PasteboardError.noItem))
            return
        }
        
        print("Did read pasteboard from daemon!")
        
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        self.savePasteboard(in: context, isFromShortcut: isFromShortcut, representationProvider: { (completionHandler) in
            PasteboardItemRepresentation.representations(for: itemSnapshot, in: context, completionHandler: completionHandler)
        }, completionHandler: completionHandler)
    }
}

extension DatabaseManager
{
    func savePasteboard(in context: NSManagedObjectContext, isNewCopy: Bool = true, isFromShortcut: Bool = false, representationProvider: @escaping (@escaping ([PasteboardItemRepresentation]) -> Void) -> Void, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        representationProvider { (representations) in
            // Two saves of one copy at the same moment would each miss the other's when checking for duplicates.
            self.saveLock.lock()
            defer { self.saveLock.unlock() }

            do
            {
                guard let pasteboardItem = PasteboardItem(representations: representations, context: context) else { throw PasteboardError.noItem }
                
                let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
                if isNewCopy
                {
                    fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil", #keyPath(PasteboardItem.isMarkedForDeletion))
                }
                else if !pasteboardItem.contentDigests.isDisjoint(with: UserDefaults.shared.deletedCopyDigests)
                {
                    throw PasteboardError.duplicateItem
                }
                fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
                fetchRequest.relationshipKeyPathsForPrefetching = ["representations"]
                fetchRequest.includesPendingChanges = false
                fetchRequest.fetchLimit = 1
                
                if let previousItem = try context.fetch(fetchRequest).first
                {
                    let representations = pasteboardItem.representations.reduce(into: [:], { ($0[$1.type] = $1.value as? NSObject) })
                    let previousRepresentations = previousItem.representations.reduce(into: [:], { ($0[$1.type] = $1.value as? NSObject) })

                    guard representations != previousRepresentations else {
                        throw PasteboardError.duplicateItem
                    }

                    // The app and a shortcut can both read one copy, and only the app gets all of its formats.
                    if !isNewCopy || isFromShortcut || previousItem.date == UserDefaults.shared.lastShortcutClippingDate
                    {
                        guard !pasteboardItem.hasSameContent(as: previousItem) else { throw PasteboardError.duplicateItem }
                    }
                }
                
                guard let _ = pasteboardItem.preferredRepresentation else { throw PasteboardError.unsupportedItem }

                if UserDefaults.shared.skipsLikelySecrets, let text = pasteboardItem.contentText, PrivateCopy.looksLikeSecret(text)
                {
                    throw PasteboardError.privateItem
                }
                
                context.transactionAuthor = Bundle.main.bundleIdentifier
                try context.save()
                UserDefaults.shared.deletedCopyDigests = []
                if isFromShortcut { UserDefaults.shared.lastShortcutClippingDate = pasteboardItem.date }
                
                let center = CFNotificationCenterGetDarwinNotifyCenter()
                CFNotificationCenterPostNotification(center, .didChangePasteboard, nil, nil, true)
                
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
