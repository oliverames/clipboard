//
//  PasteStack.swift
//  ClipboardKit
//
//  Clippings lined up to be pasted one after another. The app, the keyboard and Shortcuts share it.
//

import CoreData

public struct PasteStack: Codable, Equatable
{
    /// The object URIs of the clippings still to paste, next one first.
    public private(set) var clippingURIs = [URL]()

    /// How many there were, for "2 of 5".
    public private(set) var total = 0

    /// Whether each new copy joins the end.
    public private(set) var isCollecting = false

    public var isEmpty: Bool { self.clippingURIs.isEmpty }

    /// Which one is next, counting from 1.
    public var position: Int { self.total - self.clippingURIs.count + 1 }

    /// Whether there's anything to show.
    public var isActive: Bool { self.isCollecting || !self.isEmpty }
}

public extension PasteStack
{
    private static let key = "PasteStack"

    static var current: PasteStack {
        UserDefaults.shared.data(forKey: self.key).flatMap { try? JSONDecoder().decode(PasteStack.self, from: $0) } ?? PasteStack()
    }

    /// Starts over with these clippings, in this order.
    static func load(_ items: [PasteboardItem])
    {
        self.update { $0 = PasteStack(clippingURIs: items.map { $0.objectID.uriRepresentation() }, total: items.count) }
    }

    /// Adds a clipping at the end, or in the place it should have among several saved together.
    static func insert(_ item: PasteboardItem, at index: Int? = nil)
    {
        let uri = item.objectID.uriRepresentation()
        self.update { (stack) in
            if stack.isEmpty { stack.total = 0 }
            stack.clippingURIs.insert(uri, at: min(index ?? .max, stack.clippingURIs.count))
            stack.total += 1
        }
    }

    /// Puts one clipping in the place of another that had the same content.
    static func replace(_ item: PasteboardItem, with newItem: PasteboardItem)
    {
        let uri = item.objectID.uriRepresentation()
        guard self.current.clippingURIs.contains(uri) else { return }

        let newURI = newItem.objectID.uriRepresentation()
        self.update { (stack) in stack.clippingURIs = stack.clippingURIs.map { $0 == uri ? newURI : $0 } }
    }

    static func setCollecting(_ isCollecting: Bool)
    {
        self.update { $0.isCollecting = isCollecting }
    }

    static func reverse()
    {
        self.update { $0.clippingURIs.reverse() }
    }

    /// Changes the order or takes some out, unless the stack has moved on since it was read.
    @discardableResult
    static func replace(_ clippingURIs: [URL], with newURIs: [URL]) -> Bool
    {
        var isCurrent = false
        self.update { (stack) in
            isCurrent = (stack.clippingURIs == clippingURIs)
            guard isCurrent else { return }
            stack.total -= clippingURIs.count - newURIs.count
            stack.clippingURIs = newURIs
        }
        return isCurrent
    }

    /// Takes out clippings that can't be pasted any more, such as ones that have just been locked.
    static func removeMissing(in context: NSManagedObjectContext)
    {
        // Without its store, everything would seem to be missing.
        guard context.persistentStoreCoordinator?.persistentStores.isEmpty == false else { return }

        let uris = self.current.clippingURIs
        let remaining = uris.filter { self.item(at: $0, in: context) != nil }
        if remaining != uris { self.replace(uris, with: remaining) }
    }

    static func clear()
    {
        self.update { $0 = PasteStack() }
    }

    /// The clippings still to paste, without ones deleted, trashed or locked meanwhile.
    static func remaining(in context: NSManagedObjectContext) -> [PasteboardItem]
    {
        self.current.clippingURIs.compactMap { self.item(at: $0, in: context) }
    }

    /// The clipping to paste next. Ones deleted, trashed or locked meanwhile are left out.
    static func next(in context: NSManagedObjectContext) -> PasteboardItem?
    {
        for uri in self.current.clippingURIs
        {
            if let item = self.item(at: uri, in: context) { return item }
        }
        return nil
    }

    /// Takes the next clipping off the stack. Two processes that ask at once get different ones.
    static func takeNext(in context: NSManagedObjectContext) -> PasteboardItem?
    {
        var next: PasteboardItem?
        self.update { (stack) in
            while next == nil, !stack.clippingURIs.isEmpty
            {
                next = self.item(at: stack.clippingURIs.removeFirst(), in: context)
            }
        }
        return next
    }

    static func item(at uri: URL, in context: NSManagedObjectContext) -> PasteboardItem?
    {
        guard let objectID = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: uri),
              let item = try? context.existingObject(with: objectID) as? PasteboardItem,
              item.trashedDate == nil, !item.isMarkedForDeletion, !item.isLocked else { return nil }
        return item
    }

    private static func update(_ change: (inout PasteStack) -> Void)
    {
        self.withLock {
            var stack = self.current
            change(&stack)
            UserDefaults.shared.set(try? JSONEncoder().encode(stack), forKey: self.key)
        }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), .didChangePasteStack, nil, nil, true)
    }

    /// Defaults can't be read and changed in one step, so a file in the shared folder holds the others off.
    private static func withLock(_ body: () -> Void)
    {
        let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.oliverames.clipboard") ?? FileManager.default.temporaryDirectory
        let file = open(directory.appending(path: "PasteStack.lock").path, O_CREAT | O_RDWR, 0o600)
        if file >= 0 { flock(file, LOCK_EX) }
        defer { if file >= 0 { flock(file, LOCK_UN); close(file) } }
        body()
    }
}
