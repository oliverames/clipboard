import CoreData
import XCTest

@testable import ClipboardKit

/// What the store keeps, and what it doesn't save again.
final class HistoryStorageTests: XCTestCase
{
    private let manager = DatabaseManager.shared
    private var context: NSManagedObjectContext { self.manager.persistentContainer.viewContext }

    override func setUp() async throws
    {
        self.manager.useInMemoryStoreForTesting()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.manager.prepare { continuation.resume(with: $0) }
        }

        try await MainActor.run {
            try self.items().forEach(self.context.delete)
            try self.context.save()
        }
        UserDefaults.shared.deletedCopyDigests = []
        UserDefaults.shared.historyLimit = ._10
    }

    override func tearDown()
    {
        UserDefaults.shared.removeObject(forKey: "historyLimit")
        UserDefaults.shared.deletedCopyDigests = []
    }

    @MainActor func testTheLimitNeverCountsOrDeletesPins() throws
    {
        for index in 0 ..< 24
        {
            let item = PasteboardItem.make(item: "Clipping \(index)" as NSString, date: Date(timeIntervalSince1970: Double(index)), context: self.context)
            item.isPinned = index < 12
        }
        try self.context.save()

        let expired = try self.manager.expiredObjectIDs(in: self.context).map { self.context.object(with: $0) as? PasteboardItem }
        XCTAssertEqual(Set(expired.compactMap { $0?.date.timeIntervalSince1970 }), [12, 13])

        let shown = try self.context.fetch(PasteboardItem.historyFetchRequest()).withinHistoryLimit
        XCTAssertEqual(shown.count, 22)
    }

    @MainActor func testAnOldCopyDoesNotBringBackATrashedClipping() async throws
    {
        try await self.save("Trashed", isFromShortcut: true)
        try XCTUnwrap(self.items().first).trashedDate = Date()
        try self.context.save()

        await self.assertSkipped("Trashed")

        // Copying the same thing again is a new copy.
        try await self.save("Trashed")
    }

    @MainActor func testAnOldCopyDoesNotBringBackADeletedClipping() async throws
    {
        try await self.save("Deleted", isFromShortcut: true)
        self.manager.markForDeletion(try self.items(), in: self.context)
        try self.items().forEach(self.context.delete)
        try self.context.save()

        await self.assertSkipped("Deleted")
        try await self.save("Deleted")
    }

    /// Shortcuts passes on a link as a URL, and the app reads both of its formats.
    @MainActor func testALinkFromAShortcutIsSavedOnceAsALink() async throws
    {
        let url = try XCTUnwrap(URL(string: "https://example.com/a%20b?c=d"))
        try await self.save(PasteboardItemRepresentation.snapshot(of: url), isFromShortcut: true)

        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(item.preferredRepresentation?.type, .url)
        XCTAssertEqual(item.linkURL, url)
        XCTAssertEqual(item.contentText, url.absoluteString)

        await self.assertSkipped(url.absoluteString)
        XCTAssertEqual(try self.items().count, 1)
    }

    /// An older shortcut saves the words alone, and can finish before the one that keeps the formatting.
    @MainActor func testFormattingIsAddedToTheWordsAShortcutSavedFirst() async throws
    {
        try await self.save("Hello", isFromShortcut: true)

        let rtf = Data(#"{\rtf1\ansi {\b Hello}}"#.utf8)
        try await self.save(["public.rtf": rtf, "public.utf8-plain-text": Data("Hello".utf8)], isFromShortcut: true)

        let items = try self.items()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.contentText, "Hello")
        XCTAssertEqual(items.first?.representations.map(\.type), [.text, .attributedText])
    }

    /// UIPasteboard's own format for a link also reads as UTF-16 text, which was saved as the address.
    @MainActor func testALinkStoredAsAPropertyListKeepsItsAddress() async throws
    {
        let address = "https://example.com/page"
        let data = try PropertyListSerialization.data(fromPropertyList: [address, ""], format: .binary, options: 0)
        try await self.save(["public.url": data])

        XCTAssertEqual(try self.items().first?.linkURL?.absoluteString, address)
    }

    /// iOS ended the app here: reading HTML let other work run, which updated the list in the middle of its own update.
    @MainActor func testNothingElseRunsWhileHTMLIsRead() async throws
    {
        let representation: PasteboardItemRepresentation = try await withCheckedThrowingContinuation { (continuation) in
            PasteboardItemRepresentation.representations(for: ["public.html": Data("<p>Hello <b>there</b></p>".utf8)], in: self.context) { (representations) in
                continuation.resume(with: Result { try XCTUnwrap(representations.first) })
            }
        }
        defer { self.context.delete(representation) }

        var didRunOtherWork = false
        DispatchQueue.main.async { didRunOtherWork = true }

        XCTAssertEqual(representation.stringValue, "Hello there")
        XCTAssertFalse(didRunOtherWork)
    }

    /// Core Data's undo manager crashed here: a clipping trashed, deleted for good, and only then heard about.
    @MainActor func testHistoryOfADeletedClippingMerges() async throws
    {
        let (manager, widget, list) = try await self.makeManagerOnDisk(clippings: 3)
        let context = manager.persistentContainer.viewContext
        let undoManager = UndoManager()
        manager.undoManager = undoManager
        defer { withExtendedLifetime(undoManager) {} }

        // The widget saves a clipping that the list hasn't heard about.
        try await self.change(in: widget) { (items) in
            self.addClipping("From the widget", date: Date(), to: items[0].managedObjectContext!)
        }

        // The person trashes the newest one they see, and the widget trashes its own.
        try XCTUnwrap(list.fetchedObjects?.first).trashedDate = Date()
        try manager.saveViewContext()
        try await self.change(in: widget) { $0[0].trashedDate = Date() }

        try await self.change(in: widget) { (items) in
            items.filter { $0.trashedDate != nil }.forEach { $0.isMarkedForDeletion = true }
        }
        manager.purge()
        try await self.wait { try context.count(for: PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>) == 2 }

        // Asking twice at once is what returning to the app does.
        manager.refresh()
        manager.refresh()
        try await self.wait { list.fetchedObjects?.count == 2 }

        // Later changes still arrive.
        try await self.change(in: widget) { $0[0].trashedDate = Date() }
        manager.refresh()
        try await self.wait { list.fetchedObjects?.count == 1 }
        XCTAssertNil(context.undoManager)
    }

    @MainActor func testUndoAndRedoSurviveAMerge() async throws
    {
        let (manager, widget, list) = try await self.makeManagerOnDisk(clippings: 3)
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        manager.undoManager = undoManager

        func edit(_ change: () -> Void) throws
        {
            undoManager.beginUndoGrouping()
            change()
            try manager.saveViewContext()
            undoManager.endUndoGrouping()
        }

        let item = try XCTUnwrap(list.fetchedObjects?.first)
        var clippingList: ClippingList!
        try edit {
            clippingList = ClippingList(name: "Recipes", context: manager.persistentContainer.viewContext)
            item.mutableSetValue(forKey: "lists").add(clippingList!)
        }
        try edit { manager.persistentContainer.viewContext.delete(clippingList) }
        try edit { item.trashedDate = Date() }

        try await self.change(in: widget) { $0.last?.trashedDate = Date() }
        manager.refresh()
        try await self.wait { list.fetchedObjects?.count == 1 }

        undoManager.undo()
        XCTAssertNil(item.trashedDate)
        undoManager.redo()
        XCTAssertNotNil(item.trashedDate)
        undoManager.undo()
        undoManager.undo()
        XCTAssertEqual(item.lists.map(\.name), ["Recipes"])
        XCTAssertFalse(manager.persistentContainer.viewContext.hasChanges)
    }

    /// A manager with a real store, a second container on the same store that stands in for the widget, and the list of clippings that aren't in the trash.
    @MainActor private func makeManagerOnDisk(clippings: Int) async throws -> (DatabaseManager, NSPersistentContainer, NSFetchedResultsController<PasteboardItem>)
    {
        // The token of another test's store means nothing to this one.
        UserDefaults.shared.removeObject(forKey: "previousHistoryToken")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let storeURL = directory.appendingPathComponent("Model.sqlite")
        let manager = DatabaseManager(storeURL: storeURL)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.prepare { continuation.resume(with: $0) }
        }

        let context = manager.persistentContainer.viewContext
        for index in 0 ..< clippings
        {
            self.addClipping("Clipping \(index)", date: Date(timeIntervalSince1970: Double(index)), to: context)
        }
        try context.save()

        let list = NSFetchedResultsController(fetchRequest: PasteboardItem.historyFetchRequest(), managedObjectContext: context, sectionNameKeyPath: nil, cacheName: nil)
        list.delegate = self
        try list.performFetch()
        XCTAssertEqual(list.fetchedObjects?.count, clippings)

        // Changes made through the manager's own container reach the list without the history.
        let widget = NSPersistentContainer(name: "Model", managedObjectModel: manager.persistentContainer.managedObjectModel)
        let description = NSPersistentStoreDescription(url: storeURL)
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        widget.persistentStoreDescriptions = [description]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            widget.loadPersistentStores { continuation.resume(with: $1.map { .failure($0) } ?? .success(())) }
        }
        return (manager, widget, list)
    }

    /// `PasteboardItem.make` always saves to the shared manager's store, so it can't be used with another one.
    private func addClipping(_ text: String, date: Date, to context: NSManagedObjectContext)
    {
        let representation = NSEntityDescription.insertNewObject(forEntityName: "PasteboardItemRepresentation", into: context)
        representation.setValue(text, forKey: "string")

        let item = NSEntityDescription.insertNewObject(forEntityName: "PasteboardItem", into: context)
        item.setValue(date, forKey: "date")
        item.setValue(NSOrderedSet(object: representation), forKey: "representations")
        item.setValue(representation, forKey: "preferredRepresentation")
    }

    /// Changes clippings, newest first, as the widget does.
    private func change(in widget: NSPersistentContainer, _ change: @escaping ([PasteboardItem]) -> Void) async throws
    {
        let context = widget.newBackgroundContext()
        try await context.perform {
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO")
            fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
            change(try context.fetch(fetchRequest))
            try context.save()
        }
    }

    @MainActor private func wait(line: UInt = #line, until isDone: () throws -> Bool) async throws
    {
        for _ in 0 ..< 500
        {
            if try isDone() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out.", line: line)
    }

    @MainActor private func items() throws -> [PasteboardItem]
    {
        self.context.refreshAllObjects()
        return try self.context.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>)
    }

    private func save(_ text: String, isNewCopy: Bool = true, isFromShortcut: Bool = false) async throws
    {
        try await self.save(["public.utf8-plain-text": Data(text.utf8)], isNewCopy: isNewCopy, isFromShortcut: isFromShortcut)
    }

    private func save(_ snapshot: [String: Data], isNewCopy: Bool = true, isFromShortcut: Bool = false) async throws
    {
        let context = self.manager.persistentContainer.newBackgroundContext()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.manager.savePasteboard(in: context, isNewCopy: isNewCopy, isFromShortcut: isFromShortcut, representationProvider: {
                PasteboardItemRepresentation.representations(for: snapshot, in: context, completionHandler: $0)
            }, completionHandler: { continuation.resume(with: $0) })
        }
    }

    private func assertSkipped(_ text: String) async
    {
        do
        {
            try await self.save(text, isNewCopy: false)
            XCTFail("The clipping came back.")
        }
        catch
        {
            XCTAssertEqual(error as? PasteboardError, .duplicateItem)
        }
    }
}

/// The list only follows the store while it has a delegate.
extension HistoryStorageTests: NSFetchedResultsControllerDelegate
{
    func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>) {}
}
