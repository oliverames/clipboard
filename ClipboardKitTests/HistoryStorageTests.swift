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

    @MainActor private func items() throws -> [PasteboardItem]
    {
        self.context.refreshAllObjects()
        return try self.context.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>)
    }

    private func save(_ text: String, isNewCopy: Bool = true, isFromShortcut: Bool = false) async throws
    {
        let context = self.manager.persistentContainer.newBackgroundContext()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.manager.savePasteboard(in: context, isNewCopy: isNewCopy, isFromShortcut: isFromShortcut, representationProvider: {
                PasteboardItemRepresentation.representations(for: ["public.utf8-plain-text": Data(text.utf8)], in: context, completionHandler: $0)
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
