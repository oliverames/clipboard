//
//  PasteboardItem.swift
//  Clipboard
//
//  Created by Riley Testut on 6/11/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import CoreData
import CryptoKit
import MobileCoreServices

private extension PasteboardItemRepresentation.RepresentationType
{
    var priority: Int {
        switch self
        {
        case .attributedText: return 0
        case .text: return 1
        case .url: return 2
        case .image: return 3
        }
    }
}

@objc(PasteboardItem)
public class PasteboardItem: NSManagedObject, Identifiable
{
    /* Properties */
    @NSManaged public private(set) var date: Date
    @NSManaged public var isMarkedForDeletion: Bool
    @NSManaged public var isFavorite: Bool
    @NSManaged public var isPinned: Bool
    @NSManaged public var trashedDate: Date?

    /// The `SmartCategory` chosen for this clipping. Nil until it has been sorted; see `category`.
    @NSManaged public var categoryName: String?
    
    /* Relationships */
    @nonobjc public var representations: [PasteboardItemRepresentation] {
        return self._representations.array as! [PasteboardItemRepresentation]
    }
    @NSManaged @objc(representations) private var _representations: NSOrderedSet
    
    @NSManaged public var preferredRepresentation: PasteboardItemRepresentation?

    @nonobjc public var lists: Set<ClippingList> {
        return self._lists as? Set<ClippingList> ?? []
    }
    @NSManaged @objc(lists) private var _lists: NSSet?

    private override init(entity: NSEntityDescription, insertInto context: NSManagedObjectContext?)
    {
        super.init(entity: entity, insertInto: context)
    }
    
    public init?(representations: [PasteboardItemRepresentation], context: NSManagedObjectContext)
    {
        // iOS makes a URL out of any text with a colon after its first word, so "Note: call Sam" also arrives as "Note:%20call%20Sam".
        let text = representations.first { $0.type == .text }?.stringValue
        let mistakenURLs = representations.filter { $0.type == .url && Self.isMistakenURL($0.urlValue, madeFrom: text) }
        mistakenURLs.forEach(context.delete)

        let representations = representations.filter { !mistakenURLs.contains($0) }
        guard !representations.isEmpty else { return nil }
        
        super.init(entity: PasteboardItem.entity(), insertInto: context)
        
        self._representations = NSOrderedSet(array: representations)
        
        let prioritizedRepresentationTypes = PasteboardItemRepresentation.RepresentationType.allCases.sorted { $0.priority > $1.priority }
        for type in prioritizedRepresentationTypes
        {
            guard let representation = representations.first(where: { $0.type == type }) else { continue }
            
            self.preferredRepresentation = representation
            break
        }
    }
    
    /// Whether a URL is only copied text with its spaces encoded. A real address has no spaces to encode.
    static func isMistakenURL(_ url: URL?, madeFrom text: String?) -> Bool
    {
        guard let url, let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.contains(where: \.isWhitespace) else { return false }

        return url.absoluteString.removingPercentEncoding == text
    }

    /// Hashes of the clipping's text, address and images, which don't depend on what formats it has.
    var contentDigests: Set<String>
    {
        let contents = self.representations.compactMap { (representation) -> Data? in
            switch representation.type
            {
            case .image: return representation.dataValue
            case .text, .url: return representation.stringValue.map { Data($0.trimmingCharacters(in: .whitespacesAndNewlines).utf8) }
            case .attributedText: return nil // Its text depends on how the formatting is read.
            }
        }

        return Set(contents.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() })
    }

    /// Whether two clippings share their text, address or image data, whatever other formats each one has.
    func hasSameContent(as item: PasteboardItem) -> Bool
    {
        return !self.contentDigests.isDisjoint(with: item.contentDigests)
    }

    /// Takes over the formatting of another clipping of the same copy, if this one has none.
    func addFormatting(from item: PasteboardItem) -> Bool
    {
        guard !self.representations.contains(where: { $0.type == .attributedText }),
              let formatting = item.representations.first(where: { $0.type == .attributedText }) else { return false }

        item._representations = NSOrderedSet(array: item.representations.filter { $0 != formatting })
        self._representations = NSOrderedSet(array: self.representations + [formatting])
        return true
    }

    override public func awakeFromInsert()
    {
        super.awakeFromInsert()
        
        self.date = Date()
    }
}

public extension PasteboardItem
{
    @nonobjc class func fetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        return NSFetchRequest<PasteboardItem>(entityName: "PasteboardItem")
    }
    
    /// Clippings outside the Trash, with pinned clippings first. Use `withinHistoryLimit` on the result.
    class func historyFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil", #keyPath(PasteboardItem.isMarkedForDeletion))
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.isPinned, ascending: false), NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        return fetchRequest
    }

    /// The newest clippings the history limit keeps. Pinned clippings don't count toward it.
    class func recentFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = self.historyFetchRequest()
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil AND isPinned == NO", #keyPath(PasteboardItem.isMarkedForDeletion))
        fetchRequest.fetchLimit = UserDefaults.shared.historyLimit.rawValue
        return fetchRequest
    }

    /// Clippings the history limit never purges: pins, favorites, trashed items, and items in a list.
    class func protectedFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND (isPinned == YES OR isFavorite == YES OR trashedDate != nil OR lists.@count > 0)", #keyPath(PasteboardItem.isMarkedForDeletion))
        return fetchRequest
    }

    class func trashFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate != nil", #keyPath(PasteboardItem.isMarkedForDeletion))
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.trashedDate, ascending: false)]
        return fetchRequest
    }
}

public extension Collection where Element == PasteboardItem
{
    /// Every pinned clipping and as many others as the history limit allows. Expects the pinned ones first.
    var withinHistoryLimit: [PasteboardItem] {
        let pinnedCount = self.prefix(while: \.isPinned).count
        return Array(self.prefix(pinnedCount + UserDefaults.shared.historyLimit.rawValue))
    }
}

// SwiftUI
extension PasteboardItem
{
    class func make(item: NSItemProviderWriting, date: Date = Date(), context: NSManagedObjectContext) -> PasteboardItem
    {
        let itemProvider = NSItemProvider(object: item)
        let semaphore = DispatchSemaphore(value: 0)
        
        let childContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        var objectID: NSManagedObjectID!
        
        PasteboardItemRepresentation.representations(for: itemProvider, in: childContext) { (representations) in
            let item = PasteboardItem(representations: representations, context: childContext)!
            item.date = date
            
            try! childContext.obtainPermanentIDs(for: [item])
            objectID = item.objectID
            
            try! childContext.save()
            semaphore.signal()
        }
        semaphore.wait()
                
        let pasteboardItem = context.object(with: objectID) as! PasteboardItem
        return pasteboardItem
    }
}
