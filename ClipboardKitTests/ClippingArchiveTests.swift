//
//  ClippingArchiveTests.swift
//  ClipboardKitTests
//

import CoreData
import XCTest

@testable import ClipboardKit

final class ClippingArchiveTests: XCTestCase
{
    private var directory: URL!

    override func setUpWithError() throws
    {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        UserDefaults.shared.removeObject(forKey: "previousHistoryToken")
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: self.directory) }

    private func makeManager() async throws -> DatabaseManager
    {
        let directory = self.directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manager = DatabaseManager(storeURL: directory.appendingPathComponent("Model.sqlite"))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            manager.prepare { continuation.resume(with: $0) }
        }
        return manager
    }

    private func change<T>(_ manager: DatabaseManager, _ body: (NSManagedObjectContext) throws -> T) throws -> T
    {
        let context = manager.persistentContainer.newBackgroundContext()
        return try context.performAndWait {
            let result = try body(context)
            if context.hasChanges { try context.save() }
            return result
        }
    }

    private func read(_ manager: DatabaseManager) throws -> [String]
    {
        try self.change(manager) { (context) in
            let items = try context.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>).sorted { $0.date < $1.date }
            return items.map { "\($0.contentText ?? "") \($0.customTitle ?? "-") \($0.isPinned) \($0.lists.map(\.name).sorted())" }
        }
    }

    /// Two clippings, one in a list, and things that have to stay: a locked list's clipping, a code and one in the Trash.
    private func makeHistory() async throws -> (DatabaseManager, URL)
    {
        let manager = try await self.makeManager()
        try self.change(manager) { (context) in
            func add(_ text: String, _ age: TimeInterval) -> PasteboardItem
            {
                let item = PasteboardItem(text: text, context: context)
                item.date = Date(timeIntervalSinceNow: -age)
                return item
            }

            let work = ClippingList(name: "Work", context: context), secrets = ClippingList(name: "Secrets", context: context)
            secrets.isLocked = true

            let first = add("First", 500)
            first.customTitle = "Title"
            first.isPinned = true
            first.mutableSetValue(forKey: "lists").add(work)
            _ = add("Second", 400)
            add("Locked", 300).mutableSetValue(forKey: "lists").add(secrets)
            add("123456", 5).deletionDate = Date(timeIntervalSinceNow: 200)
            add("Trashed", 100).trashedDate = Date()
        }

        let url = self.directory.appendingPathComponent("History.clippings")
        try manager.exportHistory(to: url)
        return (manager, url)
    }

    func testTheHistoryArrivesOnceWithoutWhatHasToStay() async throws
    {
        let (_, url) = try await self.makeHistory()
        XCTAssertEqual(try ClippingArchive.summary(of: url), .init(listName: nil, clippingCount: 2))

        let other = try await self.makeManager()
        XCTAssertEqual(try other.importArchive(from: url), .init(added: 2, known: 0))
        let history = ["First Title true [\"Work\"]", "Second - false []"]
        XCTAssertEqual(try self.read(other), history)

        XCTAssertEqual(try other.importArchive(from: url), .init(added: 0, known: 2))
        XCTAssertEqual(try self.read(other), history)
        XCTAssertEqual(try self.change(other) { try $0.fetch(ClippingList.fetchRequest()).map(\.name) }, ["Work"])
    }

    func testAFileThatWasCutOffAddsNothing() async throws
    {
        let (_, url) = try await self.makeHistory()
        let data = try Data(contentsOf: url)
        let other = try await self.makeManager()

        // Without its end, in the middle of an entry, and with a length that's far too big.
        for damaged in [data.dropLast(8), data.dropLast(40), ClippingArchive.signature + Data(repeating: 0xFF, count: 16)]
        {
            try Data(damaged).write(to: url)
            XCTAssertThrowsError(try other.importArchive(from: url))
        }
        XCTAssertEqual(try self.read(other), [])
    }

    func testALockedListIsNeverAddedTo() async throws
    {
        let (_, url) = try await self.makeHistory()
        let other = try await self.makeManager()
        try self.change(other) { ClippingList(name: "Work", context: $0).isLocked = true }

        _ = try other.importArchive(from: url)
        let lockedCounts = try self.change(other) { try $0.fetch(ClippingList.fetchRequest()).filter(\.isLocked).map(\.items.count) }
        XCTAssertEqual(lockedCounts, [0])
    }
}
