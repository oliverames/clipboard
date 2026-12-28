//
//  SyncTests.swift
//  ClipboardKitTests
//
//  Two stores stand in for two devices, and the test carries what iCloud would.
//

import CoreData
import XCTest

@testable import ClipboardKit

final class SyncTests: XCTestCase
{
    /// A device and what it has sent.
    private final class Device
    {
        let name: String
        let manager: DatabaseManager

        init(_ name: String) async throws
        {
            self.name = name
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            self.manager = DatabaseManager(storeURL: directory.appendingPathComponent("Model.sqlite"))
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.manager.prepare { continuation.resume(with: $0) }
            }
        }

        /// Runs in a new context, as an extension would save.
        func change<T>(_ body: (NSManagedObjectContext) throws -> T) throws -> T
        {
            let context = self.manager.persistentContainer.newBackgroundContext()
            return try context.performAndWait {
                let result = try body(context)
                if context.hasChanges { try context.save() }
                return result
            }
        }

        func copy(_ text: String, at date: Date) throws
        {
            try self.change { PasteboardItem(text: text, context: $0).date = date }
        }

        func edit(_ text: String, _ body: @escaping (PasteboardItem, NSManagedObjectContext) -> Void) throws
        {
            try self.change { (context) in
                let items = try context.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>)
                body(try XCTUnwrap(items.first { $0.contentText == text }), context)
            }
        }

        /// The clippings that haven't been deleted, oldest first.
        func read<T>(_ body: (PasteboardItem) -> T) throws -> [T]
        {
            try self.change { (context) in
                let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
                fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO")
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
                return try context.fetch(fetchRequest).map(body)
            }
        }

        var texts: [String?] { get throws { try self.read(\.contentText) } }

        /// Sends everything to another device. Returns what was sent.
        @discardableResult
        func send(to other: Device) throws -> SyncChanges
        {
            let changes = try self.manager.syncChanges(device: self.name)

            var clippings = [IncomingRecord<SyncedClipping>](), lists = [IncomingRecord<SyncedList>]()
            for record in changes.saves
            {
                if record.isList, let list = try self.manager.outgoingList(record.id)
                {
                    lists.append(.init(content: list.content, recordData: Data()))
                    try self.manager.markSent(record, state: list.state, recordData: Data())
                }
                else if let clipping = try self.manager.outgoingClipping(record.id)
                {
                    clippings.append(.init(content: clipping.content, recordData: Data()))
                    try self.manager.markSent(record, state: clipping.state, recordData: Data())
                }
            }
            try self.manager.markDeleted(Array(changes.deletions))
            try other.manager.receive(clippings: clippings, lists: lists, deletions: Array(changes.deletions), device: other.name)
            return changes
        }
    }

    private let date = Date(timeIntervalSinceNow: -3600)

    private func makeDevices() async throws -> (Device, Device)
    {
        UserDefaults.shared.removeObject(forKey: "previousHistoryToken")
        return (try await Device("Phone"), try await Device("iPad"))
    }

    func testAClippingAndItsListArriveOnceAndDontComeBack() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Hello", at: self.date)
        try phone.edit("Hello") { (item, context) in
            item.isPinned = true
            item.mutableSetValue(forKey: "lists").add(ClippingList(name: "Work", context: context))
        }

        try phone.send(to: pad)
        XCTAssertEqual(try pad.read { "\($0.contentText ?? "") \($0.isPinned) \($0.lists.map(\.name))" }, ["Hello true [\"Work\"]"])

        // Neither has anything new to say.
        XCTAssertEqual(try pad.send(to: phone), SyncChanges())
        XCTAssertEqual(try phone.send(to: pad), SyncChanges())
    }

    func testACopyThatUniversalClipboardAlsoBroughtIsKeptOnce() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Shared", at: self.date)
        try pad.copy("Shared", at: self.date.addingTimeInterval(30))
        try pad.edit("Shared") { (item, _) in item.isFavorite = true }

        try phone.send(to: pad)
        XCTAssertEqual(try pad.read(\.isFavorite), [true])
        try pad.send(to: phone)
        XCTAssertEqual(try phone.read(\.isFavorite), [true])
        XCTAssertEqual(try phone.read(\.syncID), try pad.read(\.syncID))
    }

    func testDevicesThatMergeAtTheSameTimeKeepTheSameCopy() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Shared", at: self.date.addingTimeInterval(30))
        try pad.copy("Shared", at: self.date)

        // Both send before either has heard from the other.
        let fromPhone = try XCTUnwrap(phone.manager.outgoingClipping(try XCTUnwrap(phone.manager.syncChanges(device: "Phone").saves.first).id))
        try pad.send(to: phone)
        try pad.manager.receive(clippings: [.init(content: fromPhone.content, recordData: Data())], device: "iPad")

        XCTAssertEqual(try phone.texts, ["Shared"])
        XCTAssertEqual(try phone.read(\.syncID), try pad.read(\.syncID))
    }

    func testTheSameTextCopiedLaterIsAnotherClipping() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Again", at: self.date)
        try pad.copy("Again", at: self.date.addingTimeInterval(20 * 60))
        try phone.send(to: pad)
        XCTAssertEqual(try pad.texts, ["Again", "Again"])
    }

    func testCodesAndLockedListsStayHere() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Code", at: self.date)
        try phone.edit("Code") { (item, _) in item.deletionDate = Date(timeIntervalSinceNow: 300) }
        try phone.copy("Secret", at: self.date.addingTimeInterval(1))
        try phone.edit("Secret") { (item, context) in
            let list = ClippingList(name: "Private", context: context)
            list.isLocked = true
            item.mutableSetValue(forKey: "lists").add(list)
        }

        XCTAssertEqual(try phone.send(to: pad), SyncChanges())
        XCTAssertEqual(try pad.texts, [])
    }

    func testLockingAListTakesItsClippingsOffOtherDevices() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Secret", at: self.date)
        try phone.edit("Secret") { (item, context) in item.mutableSetValue(forKey: "lists").add(ClippingList(name: "Private", context: context)) }
        try phone.send(to: pad)
        XCTAssertEqual(try pad.texts, ["Secret"])

        try phone.edit("Secret") { (item, _) in item.lists.first?.isLocked = true }
        try phone.send(to: pad)
        XCTAssertEqual(try pad.texts, [])
        XCTAssertEqual(try phone.texts, ["Secret"])
    }

    /// iCloud can bring a list's deletion before those of its clippings, and in any number of parts.
    func testLockedClippingsDontComeBackWhenTheirDeletionsArriveInParts() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Secret", at: self.date)
        try phone.edit("Secret") { (item, context) in item.mutableSetValue(forKey: "lists").add(ClippingList(name: "Private", context: context)) }
        try phone.send(to: pad)

        try phone.edit("Secret") { (item, _) in item.lists.first?.isLocked = true }
        let deletions = try phone.manager.syncChanges(device: "Phone").deletions
        try pad.manager.receive(deletions: deletions.filter(\.isList), device: "iPad")
        XCTAssertEqual(try pad.manager.syncChanges(device: "iPad"), SyncChanges())
        try pad.manager.receive(deletions: deletions.filter { !$0.isList }, device: "iPad")
        XCTAssertEqual(try pad.texts, [])
    }

    func testALockWinsOverAChangeThatWasNotSentYet() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Secret", at: self.date)
        try phone.edit("Secret") { (item, context) in item.mutableSetValue(forKey: "lists").add(ClippingList(name: "Private", context: context)) }
        try phone.send(to: pad)

        try pad.edit("Secret") { (item, _) in item.isPinned = true }
        try phone.edit("Secret") { (item, _) in item.lists.first?.isLocked = true }
        try phone.send(to: pad)

        // The iPad sends it back, and the phone has it deleted again.
        try pad.send(to: phone)
        XCTAssertEqual(try phone.read(\.isLocked), [true])
        try phone.send(to: pad)
        XCTAssertEqual(try pad.texts, [])

        // Unlocked, it goes back under the ID it had.
        try phone.edit("Secret") { (item, _) in item.lists.first?.isLocked = false }
        try phone.send(to: pad)
        XCTAssertEqual(try pad.texts, ["Secret"])
        XCTAssertEqual(try phone.read(\.syncID), try pad.read(\.syncID))
    }

    func testCopiesThatOnlyShareAFileNameBothStay() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        for (device, contents) in [(phone, "One"), (pad, "Two")]
        {
            try device.change { (context) in
                let file = SyncedClipping.Representation(uti: "com.adobe.pdf", type: PasteboardItemRepresentation.RepresentationType.document.rawValue, itemIndex: 0, orderIndex: 0, name: "Report.pdf", data: Data(contents.utf8))
                let representations = [PasteboardItemRepresentation(file, context: context)!, .text("Report.pdf", context: context)]
                PasteboardItem(representations: representations, context: context)!.date = self.date
            }
        }
        try phone.send(to: pad)
        XCTAssertEqual(try pad.read { _ in true }.count, 2)
    }

    @MainActor func testUndoSendsADeletedListAgain() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        let context = phone.manager.persistentContainer.viewContext
        let list = ClippingList(name: "Work", context: context)
        try phone.manager.saveViewContext(canUndo: false)
        try phone.send(to: pad)
        context.refreshAllObjects()

        let undoManager = UndoManager()
        phone.manager.undoManager = undoManager
        context.delete(list)
        try phone.manager.saveViewContext()
        try phone.send(to: pad)
        XCTAssertEqual(try pad.change { try $0.count(for: ClippingList.fetchRequest()) }, 0)

        undoManager.undo()
        try phone.send(to: pad)
        XCTAssertEqual(try pad.change { try $0.count(for: ClippingList.fetchRequest()) }, 1)
    }

    func testTheNewerChangeWinsAndAnUnsentOneBeatsADeletion() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        try phone.copy("Note", at: self.date)
        try phone.send(to: pad)

        try pad.edit("Note") { (item, _) in item.customTitle = "Older" }
        let older = try XCTUnwrap(pad.manager.outgoingClipping(try XCTUnwrap(pad.manager.syncChanges(device: "iPad").saves.first).id))
        try phone.edit("Note") { (item, _) in item.customTitle = "Newer" }
        try phone.manager.receive(clippings: [.init(content: older.content, recordData: Data())], device: "Phone")
        XCTAssertEqual(try phone.read(\.customTitle), ["Newer"])

        let id = try XCTUnwrap(phone.read(\.syncID).first ?? nil)
        try phone.manager.receive(deletions: [.init(id: id, isList: false)], device: "Phone")
        XCTAssertEqual(try phone.texts, ["Note"])
        XCTAssertEqual(try phone.manager.syncChanges(device: "Phone").saves.map(\.id), [id])
    }

    func testListsOfTheSameNameBecomeOne() async throws
    {
        let (phone, pad) = try await self.makeDevices()
        for (device, text) in [(phone, "A"), (pad, "B")]
        {
            try device.copy(text, at: self.date)
            try device.edit(text) { (item, context) in item.mutableSetValue(forKey: "lists").add(ClippingList(name: "Work", context: context)) }
        }

        try phone.send(to: pad)
        try pad.send(to: phone)
        try phone.send(to: pad)
        for device in [phone, pad]
        {
            XCTAssertEqual(try device.change { try $0.count(for: ClippingList.fetchRequest()) }, 1)
            XCTAssertEqual(try device.read { $0.lists.count }, [1, 1])
        }
    }
}
