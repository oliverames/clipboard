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

public extension PasteboardItemRepresentation.RepresentationType
{
    var priority: Int {
        switch self
        {
        case .attributedText: return 0
        case .text: return 1
        case .url: return 2
        case .image: return 3
        case .document: return 4
        case .other: return -1
        }
    }
}

@objc(PasteboardItem)
public class PasteboardItem: NSManagedObject, Identifiable
{
    /* Properties */
    @NSManaged public internal(set) var date: Date
    @NSManaged public var isMarkedForDeletion: Bool
    @NSManaged public var isFavorite: Bool
    @NSManaged public var isPinned: Bool
    @NSManaged public var trashedDate: Date?

    /// The words found in the clipping's image. Nil until it has been read, and empty if it has none.
    @NSManaged public var recognizedText: String?

    /// The name the person gave the clipping. Lists show it instead of the content.
    @NSManaged public var customTitle: String?

    /// The text of every item, a line each, when several were copied together. Nil for a single one.
    @NSManaged public private(set) var combinedText: String?

    /// What the person wrote about the clipping.
    @NSManaged public var note: String?

    /// When the clipping deletes itself, as a sign-in code does. Nil for the ones that stay. See `scheduledDeletionDate`.
    @NSManaged var deletionDate: Date?

    /// When the clipping came back from Older Clippings, which also changes its `date`.
    @NSManaged var restoredDate: Date?

    /// The `SmartCategory` chosen for this clipping. Nil until it has been sorted; see `category`.
    @NSManaged public var categoryName: String?

    /// The clipping's `ClippingKind`, worked out when it's saved because finding code takes a while. See `ClippingKind.storedName`.
    @NSManaged public var kindName: String?

    /// When the clipping went past the history limit. Nil while it's in the history. See `DatabaseManager.purge()`.
    @NSManaged public internal(set) var expiredDate: Date?

    /// How much space the clipping's images and documents take, measured when it went past the limit.
    @NSManaged var expiredSize: Int64

    /* iCloud. See `DatabaseManager+Sync`. */
    /// The device the copy was made on, or nil for this one. It decides how long iCloud keeps the clipping.
    @NSManaged var syncDevice: String?
    /// Lists it belongs to that haven't arrived from iCloud yet.
    @NSManaged var syncMissingLists: String?
    @NSManaged public internal(set) var syncID: String?
    /// Its ID in iCloud before its list was locked. It takes the ID back when it's unlocked.
    @NSManaged var syncWithdrawnID: String?
    @NSManaged var syncDate: Date?
    @NSManaged var syncLocalState: String?
    @NSManaged var syncSentState: String?
    @NSManaged public internal(set) var syncRecordData: Data?
    
    /* Relationships */
    @nonobjc public var representations: [PasteboardItemRepresentation] {
        // iCloud can't store an ordered relationship, so each one knows its place. The ones saved before Model 5 don't,
        // and go by type.
        return (self._representations as? Set<PasteboardItemRepresentation> ?? []).sorted {
            ($0.itemIndex, $0.orderIndex, $0.type.rawValue, $0.uti) < ($1.itemIndex, $1.orderIndex, $1.type.rawValue, $1.uti)
        }
    }
    @NSManaged @objc(representations) private var _representations: NSSet?
    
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
        
        self.setRepresentations(representations)
        
        let prioritizedRepresentationTypes = PasteboardItemRepresentation.RepresentationType.allCases.sorted { $0.priority > $1.priority }
        for type in prioritizedRepresentationTypes
        {
            guard let representation = representations.first(where: { $0.type == type && $0.itemIndex == 0 }) else { continue }
            
            self.preferredRepresentation = representation
            break
        }

        self.combineText()
    }

    private func combineText()
    {
        self.combinedText = nil
        guard self.preferredRepresentation?.type.isFile == false else { return }

        let texts = self.representationsByItem.compactMap { (representations) in
            [.text, .url, .attributedText].lazy.compactMap { (type) in representations.first { $0.type == type }?.stringValue }.first
        }
        if texts.count > 1 { self.combinedText = texts.joined(separator: "\n") }
    }
    
    /// Makes a clipping of text that wasn't copied, such as one the person wrote.
    public convenience init(text: String, context: NSManagedObjectContext)
    {
        self.init(representations: [.text(text, context: context)], context: context)!
        self.kindName = ClippingKind(self).storedName
    }

    /// Changes a text clipping. Its formatting and link came from the old text, so they go.
    public func replaceText(with text: String)
    {
        guard self.isTextEditable, let context = self.managedObjectContext else { return }

        let replaced = self.representations.filter { ($0.itemIndex == 0 || self.combinedText != nil) && !$0.type.isFile }
        let representation = PasteboardItemRepresentation.text(text, context: context)
        self.setRepresentations([representation] + self.representations.filter { !replaced.contains($0) })
        self.preferredRepresentation = representation
        self.combinedText = nil
        replaced.forEach(context.delete)

        self.kindName = nil
        self.kindName = ClippingKind(self).storedName
        self.categoryName = nil // Sorted again, as the new text may be about something else.
    }

    /// Takes over a clipping's content as another device has it now.
    func replaceContent(with representations: [PasteboardItemRepresentation])
    {
        let replaced = self.representations
        self.setRepresentations(representations)
        self.preferredRepresentation = PasteboardItemRepresentation.RepresentationType.allCases.sorted { $0.priority > $1.priority }.lazy
            .compactMap { (type) in representations.first { $0.type == type && $0.itemIndex == 0 } }.first
        replaced.forEach { self.managedObjectContext?.delete($0) }

        self.combineText()
        self.kindName = nil
        self.kindName = ClippingKind(self).storedName
    }

    private func setRepresentations(_ representations: [PasteboardItemRepresentation])
    {
        for (index, representation) in representations.enumerated() { representation.orderIndex = Int16(clamping: index) }
        self._representations = NSSet(array: representations)
    }

    /// Takes the app formats of a newer copy with the same content. They can differ when nothing else does, such as the formula behind a number.
    func replaceAppFormats(from item: PasteboardItem)
    {
        let formats = item.representations.filter { $0.type == .other }
        guard !formats.isEmpty else { return }

        let earlierFormats = self.representations.filter { $0.type == .other }
        item.setRepresentations(item.representations.filter { !formats.contains($0) })
        self.setRepresentations(self.representations.filter { !earlierFormats.contains($0) } + formats)
        earlierFormats.forEach { self.managedObjectContext?.delete($0) }
    }

    /// Takes the trackers out of copied links. Formatted text and app formats would still have them, so those go.
    func cleanLinks()
    {
        guard self.linkURL != nil || self.combinedText != nil else { return }

        let cleaned = self.representations.filter { $0.cleanLink() }
        guard !cleaned.isEmpty else { return }

        let cleanedItems = Set(cleaned.map(\.itemIndex))
        let formatted = self.representations.filter { ($0.type == .attributedText || $0.type == .other) && cleanedItems.contains($0.itemIndex) }
        self.setRepresentations(self.representations.filter { !formatted.contains($0) })
        formatted.forEach { self.managedObjectContext?.delete($0) }
        self.combineText()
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
            case .image, .document: return representation.dataValue
            case .text, .url: return representation.stringValue.map { Data($0.trimmingCharacters(in: .whitespacesAndNewlines).utf8) }
            case .other: return nil // Some hold an ID that changes with each copy.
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

    /// Takes over what another clipping of the same copy has and this one doesn't: formatting, a document whose name was
    /// saved alone, formats of the app it came from, and items after the first.
    func addContent(from item: PasteboardItem) -> Bool
    {
        let hasFormatting = self.representations.contains { $0.type == .attributedText }
        let hasDocument = self.representations.contains { $0.type == .document }
        let hasOthers = self.representations.contains { $0.type == .other }
        let itemCount = self.itemCount

        let additions = item.representations.filter {
            $0.itemIndex >= itemCount || ($0.type == .attributedText && !hasFormatting) || ($0.type == .document && !hasDocument) || ($0.type == .other && !hasOthers)
        }
        guard !additions.isEmpty else { return false }

        item.setRepresentations(item.representations.filter { !additions.contains($0) })
        self.setRepresentations(self.representations + additions)

        if let document = additions.first(where: { $0.type == .document && $0.itemIndex == 0 })
        {
            self.preferredRepresentation = document
            self.kindName = nil
            self.kindName = ClippingKind(self).storedName
        }
        self.combineText()
        return true
    }

    /// Whether another clipping has the same formats with the same content.
    func isIdentical(to item: PasteboardItem) -> Bool
    {
        func contents(_ item: PasteboardItem) -> [String: NSObject]
        {
            item.representations.filter { $0.type != .other }.reduce(into: [:]) { (contents, representation) in
                let value = representation.type.isFile ? representation.dataValue : representation.value
                contents["\(representation.itemIndex)-\(representation.type.rawValue)"] = value as? NSObject
            }
        }

        return contents(self) == contents(item)
    }

    /// The clipping in the history that this new copy repeats. Only text and links are compared, because reading every image takes too much memory.
    func earlierCopy(isFromShortcut: Bool, in context: NSManagedObjectContext) throws -> PasteboardItem?
    {
        guard self.itemCount == 1, self.files.isEmpty else { return nil }

        let content: NSPredicate
        if let text = self.representations.first(where: { $0.type == .text })?.stringValue { content = NSPredicate(format: "ANY representations.string == %@", text) }
        else if let url = self.representations.first(where: { $0.type == .url })?.urlValue { content = NSPredicate(format: "ANY representations.url == %@", url as NSURL) }
        else { return nil }

        // A sign-in code that's about to go stays that way.
        let fetchRequest = Self.historyFetchRequest()
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [fetchRequest.predicate!, content, NSPredicate(format: "deletionDate == nil")])
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        fetchRequest.includesPendingChanges = false

        return try context.fetch(fetchRequest).first { (item) in
            if self.isIdentical(to: item) { return true }

            // A shortcut can get the words alone, so the earlier copy can have formatting this one lacks. Formatting it did get is kept.
            return isFromShortcut && !self.hasFormatting && item.itemCount == 1 && item.files.isEmpty && self.contentText != nil && item.contentText == self.contentText && item.linkURL == self.linkURL
        }
    }

    /// Whether the clipping is only spaces and empty lines.
    var isBlank: Bool {
        let blanks = CharacterSet.whitespacesAndNewlines.union(.controlCharacters).union(CharacterSet(charactersIn: "\u{200B}\u{2060}\u{FEFF}"))
        return self.representations.filter { $0.type != .other }.allSatisfy { (representation) in
            guard representation.type == .text || representation.type == .attributedText, let text = representation.stringValue else { return false }
            return text.unicodeScalars.allSatisfy(blanks.contains)
        }
    }

    /// Puts back a clipping from the Trash, or one that went past the history limit.
    public func restore()
    {
        if self.expiredDate != nil { self.returnToHistory() }
        self.trashedDate = nil
    }

    /// Whether nothing keeps the clipping and enough newer ones have filled the history.
    var isPastHistoryLimit: Bool {
        guard !self.isPinned, !self.isFavorite, self.lists.isEmpty, let context = self.managedObjectContext else { return false }

        let fetchRequest = PasteboardItem.historyFetchRequest()
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [fetchRequest.predicate!, NSPredicate(format: "isPinned == NO AND date > %@", self.date as NSDate)])
        return ((try? context.count(for: fetchRequest)) ?? 0) >= UserDefaults.shared.historyLimit.rawValue
    }

    /// Puts a clipping that went past the history limit back at the top, where the limit doesn't take it again at once.
    func returnToHistory()
    {
        self.date = Date()
        self.restoredDate = self.date
        self.expiredDate = nil
    }

    /// A clipping someone keeps no longer deletes itself, even if they stop keeping it later.
    override public func willSave()
    {
        super.willSave()

        guard !self.isDeleted, self.deletionDate != nil, self.scheduledDeletionDate == nil else { return }
        self.setPrimitiveValue(nil, forKey: #keyPath(PasteboardItem.deletionDate))
    }

    override public func awakeFromInsert()
    {
        super.awakeFromInsert()
        
        self.date = Date()
    }
}

public extension PasteboardItem
{
    /// How long a sign-in code stays.
    static let signInCodeLifetime: TimeInterval = 5 * 60

    /// When the clipping deletes itself. Pinning it, making it a favorite or adding it to a list keeps it.
    var scheduledDeletionDate: Date? {
        (self.isPinned || self.isFavorite || !self.lists.isEmpty) ? nil : self.deletionDate
    }

    /// Clippings that delete themselves, and that nothing keeps.
    internal static let scheduledDeletionFormat = "deletionDate != nil AND isPinned == NO AND isFavorite == NO AND lists.@count == 0"

    /// Whether the clipping is text, and not an image or a document.
    var isTextEditable: Bool { self.preferredRepresentation?.type.isFile == false && self.contentText != nil }

    /// Whether the clipping is a sign-in code that won't be kept.
    var deletesItself: Bool { self.deletionDate != nil }

    var hasFormatting: Bool { self.representations.contains { $0.type == .attributedText } }

    /// Whether the clipping is in a locked list. One locked list is enough, whatever other lists it's in.
    var isLocked: Bool { self.lists.contains(where: \.isLocked) }

    /// Leaves out clippings in a locked list.
    static let unlockedFormat = "SUBQUERY(lists, $list, $list.isLocked == YES).@count == 0"

    /// Whether the clipping was deleted, so its properties can't be read any more.
    var isGone: Bool { self.managedObjectContext == nil || self.isDeleted }

    /// Clippings in the Trash and Older Clippings have to be restored first.
    var canBeDragged: Bool { !self.isGone && self.trashedDate == nil && self.expiredDate == nil }

    /// Whether the clipping's image has been read and has words to copy.
    var hasRecognizedText: Bool { self.recognizedText?.isEmpty == false }

    /// How many items were copied together, such as several photos.
    var itemCount: Int { (self.representations.map { Int($0.itemIndex) }.max() ?? 0) + 1 }

    /// The clipping's images and documents, in the order they were copied.
    var files: [PasteboardItemRepresentation] {
        self.representations.filter(\.type.isFile).sorted { $0.itemIndex < $1.itemIndex }
    }

    /// What a search looks through: the text or file names, the words in images, the title and the note.
    var allSearchText: String {
        [self.linkURL?.absoluteString ?? self.contentText ?? self.filesTitle, self.recognizedText, self.customTitle, self.note].compactMap { $0 }.joined(separator: "\n")
    }

    /// Whether every word is somewhere in the clipping, as typed. A shortcut runs unseen, so it doesn't get the app's looser matches.
    func contains(words: String) -> Bool
    {
        let text = self.allSearchText
        return words.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains($0) }
    }

    @nonobjc class func fetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        return NSFetchRequest<PasteboardItem>(entityName: "PasteboardItem")
    }
    
    /// Clippings in the history, with pinned clippings first. New ones can still be over the limit, so use `withinHistoryLimit` on the result.
    class func historyFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        // A code that's due is out of sight even if nothing has run to delete it.
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil AND expiredDate == nil AND \(self.unlockedFormat) AND NOT (\(self.scheduledDeletionFormat) AND deletionDate <= %@)", #keyPath(PasteboardItem.isMarkedForDeletion), Date() as NSDate)
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.isPinned, ascending: false), NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        return fetchRequest
    }

    /// The newest clippings the history limit keeps, including any that a higher limit brings back. Pinned clippings don't count toward it.
    class func recentFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = self.historyFetchRequest()
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil AND isPinned == NO AND \(self.unlockedFormat)", #keyPath(PasteboardItem.isMarkedForDeletion))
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

    /// Clippings that went past the history limit and can still be put back, newest first.
    class func expiredFetchRequest() -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate == nil AND expiredDate != nil AND \(self.unlockedFormat)", #keyPath(PasteboardItem.isMarkedForDeletion))
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        return fetchRequest
    }

    /// Trashed clippings of a locked list are only there while it's unlocked.
    class func trashFetchRequest(includesLocked: Bool = false) -> NSFetchRequest<PasteboardItem>
    {
        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "%K == NO AND trashedDate != nil" + (includesLocked ? "" : " AND \(self.unlockedFormat)"), #keyPath(PasteboardItem.isMarkedForDeletion))
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.trashedDate, ascending: false)]
        return fetchRequest
    }
}

public extension Collection where Element == PasteboardItem
{
    /// The clippings that `purge()` keeps in the history: as many as the limit allows, and past it the pinned ones,
    /// favorites and those in a list. Expects the others newest first. Pinned clippings don't count toward the limit.
    var withinHistoryLimit: [PasteboardItem] {
        let limit = UserDefaults.shared.historyLimit.rawValue
        var count = 0

        return self.filter { (item) in
            // The fetch may have run before a code was due.
            if let deletionDate = item.scheduledDeletionDate, deletionDate <= Date() { return false }
            guard !item.isPinned else { return true }
            count += 1
            return count <= limit || item.isFavorite || !item.lists.isEmpty
        }
    }
}

public extension PasteboardItem
{
    /// Finds the same clippings as `withinHistoryLimit`, for counting them without loading them.
    class func historyPredicate(in context: NSManagedObjectContext) throws -> NSPredicate
    {
        let fetchRequest = self.historyFetchRequest()
        let predicate = fetchRequest.predicate!

        // The oldest one within the limit.
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, NSPredicate(format: "isPinned == NO")])
        fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
        fetchRequest.fetchOffset = UserDefaults.shared.historyLimit.rawValue - 1
        fetchRequest.fetchLimit = 1

        guard let date = try context.fetch(fetchRequest).first?.date else { return predicate }
        let isKept = NSPredicate(format: "date >= %@ OR isPinned == YES OR isFavorite == YES OR lists.@count > 0", date as NSDate)
        return NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, isKept])
    }

    class func historyCount(in context: NSManagedObjectContext) throws -> Int
    {
        let fetchRequest = self.historyFetchRequest()
        fetchRequest.predicate = try self.historyPredicate(in: context)
        return try context.count(for: fetchRequest)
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
