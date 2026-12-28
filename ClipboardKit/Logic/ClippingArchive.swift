//
//  ClippingArchive.swift
//  ClipboardKit
//
//  A file with a list, or with the whole history, its lists and My Filters. It's read and written one entry at a time,
//  because a history can hold more pictures than fit in memory.
//
//  It starts with `signature`. Each entry is a length of eight bytes, highest first, and that much property list. A
//  length of zero ends the file, so one that was cut off doesn't pass for whole.
//

import CoreData
import UniformTypeIdentifiers

public extension UTType
{
    static let clippingArchive = UTType(exportedAs: "com.oliverames.clipboard.clippings")
}

public struct ClippingArchive
{
    public enum Failure: LocalizedError
    {
        case unreadable, newerVersion

        public var errorDescription: String? {
            switch self
            {
            case .unreadable: return NSLocalizedString("This file is damaged, or Clipboard didn't make it.", comment: "")
            case .newerVersion: return NSLocalizedString("A newer version of Clipboard made this file. Update the app to import it.", comment: "")
            }
        }
    }

    public struct Summary: Codable, Equatable
    {
        static let currentVersion = 1

        var version = Self.currentVersion
        /// The list's name, or nil for the whole history.
        public var listName: String?
        public var clippingCount: Int
    }

    public struct ImportResult: Equatable
    {
        public var added = 0
        /// Clippings that were already here.
        public var known = 0
    }

    enum Entry: Codable
    {
        case summary(Summary)
        case list(SyncedList)
        case filter(CustomFilter)
        case clipping(SyncedClipping)
    }

    static let signature = Data("CLIPBOARD\n".utf8)

    /// What the file says it holds. Throws if part of it is missing.
    public static func summary(of url: URL) throws -> Summary
    {
        let reader = try Reader(url)
        guard case .summary(let summary)? = try reader.next() else { throw Failure.unreadable }
        try reader.checkLengths()
        return summary
    }
}

extension ClippingArchive
{
    final class Writer
    {
        private let handle: FileHandle
        private let encoder = PropertyListEncoder()

        init(_ url: URL) throws
        {
            try ClippingArchive.signature.write(to: url)
            self.handle = try FileHandle(forWritingTo: url)
            try self.handle.seekToEnd()
            self.encoder.outputFormat = .binary
        }

        func write(_ entry: Entry) throws
        {
            let data = try self.encoder.encode(entry)
            try self.write(length: data.count)
            try self.handle.write(contentsOf: data)
        }

        func finish() throws
        {
            try self.write(length: 0)
            try self.handle.close()
        }

        private func write(length: Int) throws
        {
            try self.handle.write(contentsOf: withUnsafeBytes(of: UInt64(length).bigEndian) { Data($0) })
        }
    }

    final class Reader
    {
        private let handle: FileHandle
        private let size: UInt64

        init(_ url: URL) throws
        {
            self.handle = try FileHandle(forReadingFrom: url)
            self.size = try self.handle.seekToEnd()
            try self.handle.seek(toOffset: 0)
            guard try self.handle.read(upToCount: ClippingArchive.signature.count) == ClippingArchive.signature else { throw Failure.unreadable }
        }

        deinit { try? self.handle.close() }

        /// Nil at the end.
        func next() throws -> Entry?
        {
            let length = try self.readLength()
            guard length > 0 else { return nil }
            guard let data = try self.handle.read(upToCount: Int(length)), data.count == length else { throw Failure.unreadable }

            let decoder = PropertyListDecoder()
            guard let entry = try? decoder.decode(Entry.self, from: data) else { throw Failure.unreadable }
            if case .summary(let summary) = entry, summary.version > Summary.currentVersion { throw Failure.newerVersion }
            return entry
        }

        /// Goes through the rest without reading what's in it.
        func checkLengths() throws
        {
            while true
            {
                let length = try self.readLength()
                if length == 0 { return }
                try self.handle.seek(toOffset: self.handle.offset() + length)
            }
        }

        private func readLength() throws -> UInt64
        {
            guard let data = try self.handle.read(upToCount: 8), data.count == 8 else { throw Failure.unreadable }
            let length = data.reduce(0) { $0 << 8 | UInt64($1) }

            // A damaged length could ask for more memory than there is.
            guard length <= self.size - (try self.handle.offset()) else { throw Failure.unreadable }
            return length
        }
    }
}

public extension DatabaseManager
{
    /// Writes a list and its clippings. A smart list's clippings aren't its own, so they're passed along.
    func export(listID: NSManagedObjectID, clippings: [NSManagedObjectID], to url: URL) throws
    {
        try self.write(to: url) { (context) in
            guard let list = try context.existingObject(with: listID) as? ClippingList, !list.isLocked else { throw CocoaError(.fileNoSuchFile) }
            return (list.name, [list], clippings, [])
        }
    }

    /// Writes the history, the lists and My Filters.
    func exportHistory(to url: URL) throws
    {
        try self.write(to: url) { (context) in
            let fetchRequest = NSFetchRequest<NSManagedObjectID>(entityName: "PasteboardItem")
            fetchRequest.resultType = .managedObjectIDResultType
            fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND expiredDate == nil")
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            return (nil, try context.fetch(ClippingList.fetchRequest()).filter { !$0.isLocked }, try context.fetch(fetchRequest), CustomFilter.saved)
        }
    }

    /// Adds what's in the file. Nothing here is replaced, and importing a file twice adds nothing the second time.
    func importArchive(from url: URL) throws -> ClippingArchive.ImportResult
    {
        // Finds a file that was cut off before anything is saved.
        _ = try ClippingArchive.summary(of: url)

        let reader = try ClippingArchive.Reader(url)
        let context = self.persistentContainer.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump

        var result = ClippingArchive.ImportResult()
        var lists = [String: NSManagedObjectID]()
        var isAtEnd = false

        // The clippings saved so far stay if a later one fails. The file can be imported again.
        defer
        {
            self.purge()
            self.refresh()
            self.reloadWidget()
        }

        while !isAtEnd
        {
            try autoreleasepool {
                try context.performAndWait {
                    var added = 0, known = 0

                    for _ in 0 ..< 20
                    {
                        guard let entry = try reader.next() else { isAtEnd = true; break }
                        switch entry
                        {
                        case .summary: break
                        case .filter(let filter): self.add(filter)
                        case .list(let list): lists[list.id] = try self.add(list, in: context)
                        case .clipping(let clipping):
                            switch try self.add(clipping, lists: lists, in: context)
                            {
                            case true?: added += 1
                            case false?: known += 1
                            case nil: break
                            }
                        }
                    }

                    if context.hasChanges { try context.save() }
                    context.reset()
                    result.added += added
                    result.known += known
                }
            }
        }
        return result
    }
}

private extension DatabaseManager
{
    typealias Contents = (listName: String?, lists: [ClippingList], clippings: [NSManagedObjectID], filters: [CustomFilter])

    func write(to url: URL, _ find: (NSManagedObjectContext) throws -> Contents) throws
    {
        let context = self.persistentContainer.newBackgroundContext()
        try context.performAndWait {
            let contents = try find(context)

            // Like with iCloud, a sign-in code or a clipping in a locked list never leaves the device.
            func canExport(_ item: PasteboardItem) -> Bool { !item.isMarkedForDeletion && !item.isLocked && !item.deletesItself && !item.representations.isEmpty }

            let count = contents.clippings.reduce(0) { (count, objectID) in
                count + ((try? context.existingObject(with: objectID) as? PasteboardItem).map(canExport) == true ? 1 : 0)
            }

            let writer = try ClippingArchive.Writer(url)
            try writer.write(.summary(.init(listName: contents.listName, clippingCount: count)))
            try contents.filters.forEach { try writer.write(.filter($0)) }

            var listIDs = [NSManagedObjectID: String]()
            for list in contents.lists
            {
                let id = UUID().uuidString
                listIDs[list.objectID] = id
                try writer.write(.list(.init(id: id, details: .init(modified: Date(), name: list.name, date: list.date ?? Date(), color: list.colorName,
                                                                   icon: list.iconName, rule: list.ruleData, isShelf: list.isShelf))))
            }

            for objectID in contents.clippings
            {
                try autoreleasepool {
                    guard let item = try? context.existingObject(with: objectID) as? PasteboardItem, canExport(item) else { return }
                    let details = SyncedClipping.Details(modified: item.date, device: "", date: item.date, isPinned: item.isPinned, isFavorite: item.isFavorite, trashedDate: nil,
                                                         title: item.customTitle, note: item.note, category: item.categoryName, lists: item.lists.compactMap { listIDs[$0.objectID] })
                    try writer.write(.clipping(.init(id: UUID().uuidString, details: details, representations: item.representations.map(\.syncedContent))))

                    // Lets go of its pictures.
                    item.representations.forEach { context.refresh($0, mergeChanges: false) }
                    context.refresh(item, mergeChanges: false)
                }
            }
            try writer.finish()
        }
    }

    func add(_ filter: CustomFilter)
    {
        guard !CustomFilter.saved.contains(where: { $0.name == filter.name && $0.steps == filter.steps }) else { return }
        var filter = filter
        filter.id = UUID()
        CustomFilter.saved.append(filter)
    }

    /// Finds the list with the same name, or makes one. A locked list stays as it is.
    func add(_ content: SyncedList, in context: NSManagedObjectContext) throws -> NSManagedObjectID
    {
        let details = content.details
        let rule = details.rule.flatMap { try? JSONDecoder().decode(ListRule.self, from: $0) }
        let known = try context.fetch(ClippingList.fetchRequest()).first { !$0.isLocked && $0.name.lowercased() == details.name.lowercased() && $0.rule == rule }
        if let known { return known.objectID }

        let list = ClippingList(name: details.name, context: context)
        list.date = min(details.date, Date())
        list.colorName = details.color
        list.iconName = details.icon.flatMap { ClippingList.icons.contains($0) ? $0 : nil }
        list.rule = rule
        list.isShelf = details.isShelf
        try context.obtainPermanentIDs(for: [list])
        return list.objectID
    }

    /// Returns whether the clipping is new, or nil if there was nothing to save.
    func add(_ content: SyncedClipping, lists: [String: NSManagedObjectID], in context: NSManagedObjectContext) throws -> Bool?
    {
        // Anyone can have written the file, so nothing in it can point outside of it.
        let representations = content.representations.filter { (0 ..< content.representations.count).contains(Int($0.itemIndex)) }.map { (representation) in
            var representation = representation
            representation.name = representation.name.map { ($0 as NSString).lastPathComponent }
            return representation
        }
        guard let item = PasteboardItem(representations: representations.compactMap { PasteboardItemRepresentation($0, context: context) }, context: context) else { return nil }

        let details = content.details
        item.date = min(details.date, Date())

        let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
        fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO AND date > %@ AND date < %@", item.date.addingTimeInterval(-1) as NSDate, item.date.addingTimeInterval(1) as NSDate)
        let known = try context.fetch(fetchRequest).first { $0 != item && $0.isIdentical(to: item) }
        if known != nil { context.delete(item) }

        let kept = known ?? item
        if known == nil
        {
            item.isPinned = details.isPinned
            item.isFavorite = details.isFavorite
            item.customTitle = details.title
            item.note = details.note
            item.categoryName = details.category
            item.kindName = ClippingKind(item).storedName
        }
        else if !kept.isLocked
        {
            kept.trashedDate = nil
        }

        if !kept.isLocked
        {
            for id in details.lists
            {
                guard let list = try lists[id].map(context.existingObject(with:)) as? ClippingList, !list.isSmart else { continue }
                kept.mutableSetValue(forKey: "lists").add(list)
            }
        }
        return known == nil
    }
}
