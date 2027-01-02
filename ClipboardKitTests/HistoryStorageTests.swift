import CoreData
import Roxas
import XCTest

@testable import ClipboardKit

/// What the store keeps, and what it doesn't save again.
final class HistoryStorageTests: XCTestCase
{
    private let manager = DatabaseManager.shared
    private var context: NSManagedObjectContext { self.manager.persistentContainer.viewContext }

    override func setUp() async throws
    {
        // The size limit for images and documents is one of the defaults.
        UserDefaults.shared.registerAppDefaults()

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

    @MainActor func testAShortcutFindsClippingsByEveryWord() throws
    {
        let item = PasteboardItem.make(item: "Café order for Tuesday" as NSString, date: Date(), context: self.context)
        item.note = "Paid"

        XCTAssertTrue(item.contains(words: ""))
        XCTAssertTrue(item.contains(words: "tuesday cafe paid"))
        XCTAssertFalse(item.contains(words: "tuesday lunch"))
        XCTAssertFalse(item.contains(words: "ordr"), "The app's search would match this")
    }

    @MainActor func testALockedListHidesItsClippingsAndKeepsThem() throws
    {
        let list = ClippingList(name: "Locked", context: self.context)
        let otherList = ClippingList(name: "Open", context: self.context)
        list.isLocked = true

        let locked = PasteboardItem.make(item: "Locked" as NSString, date: Date(timeIntervalSince1970: 0), context: self.context)
        locked.mutableSetValue(forKey: "lists").addObjects(from: [list, otherList])
        for index in 1 ... 10 { _ = PasteboardItem.make(item: "Clipping \(index)" as NSString, date: Date(timeIntervalSince1970: Double(index)), context: self.context) }
        try self.context.save()

        // Neither the store nor a clipping in memory lets it through, and it doesn't take another's place.
        let history = try self.context.fetch(PasteboardItem.historyFetchRequest())
        XCTAssertEqual(history.count, 10)
        XCTAssertFalse(history.contains(locked))
        XCTAssertEqual(PasteboardItem.historyFetchRequest().predicate?.evaluate(with: locked), false)
        XCTAssertEqual(try PasteboardItem.historyCount(in: self.context), 10)
        XCTAssertNil(PasteStack.item(at: locked.objectID.uriRepresentation(), in: self.context))
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context), [])
        XCTAssertEqual(try self.expiredItems(), [])

        locked.trashedDate = Date()
        try self.context.save()
        XCTAssertEqual(try self.context.count(for: PasteboardItem.trashFetchRequest()), 0)
        XCTAssertEqual(try self.context.count(for: PasteboardItem.trashFetchRequest(includesLocked: true)), 1)

        locked.trashedDate = nil
        list.isLocked = false
        try self.context.save()
        XCTAssertTrue(try self.context.fetch(PasteboardItem.historyFetchRequest()).contains(locked))
    }

    @MainActor func testTheLimitNeverCountsOrDeletesPins() throws
    {
        for index in 0 ..< 24
        {
            let item = PasteboardItem.make(item: "Clipping \(index)" as NSString, date: Date(timeIntervalSince1970: Double(index)), context: self.context)
            item.isPinned = index < 12
        }
        try self.context.save()

        XCTAssertEqual(try self.context.fetch(PasteboardItem.historyFetchRequest()).withinHistoryLimit.count, 22)

        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context), [])
        try self.context.save()
        XCTAssertEqual(try self.expiredItems().map(\.date.timeIntervalSince1970), [13, 12])
        XCTAssertEqual(try self.context.fetch(PasteboardItem.historyFetchRequest()).count, 22)
    }

    /// Leaving a locked list would show the clipping in the history.
    @MainActor func testUseTakesAClippingOffShelvesOnly() throws
    {
        let lists = ["Shelf", "Locked", "Plain"].map { ClippingList(name: $0, context: self.context) }
        lists[0].isShelf = true
        lists[1].isShelf = true
        lists[1].isLocked = true

        let item = PasteboardItem(text: "Held", context: self.context)
        item.mutableSetValue(forKey: "lists").addObjects(from: lists)

        XCTAssertTrue(item.takeOffShelves())
        XCTAssertEqual(item.lists, [lists[1], lists[2]])
        XCTAssertFalse(item.takeOffShelves())
    }

    /// The shelf's footer promises that a used clipping stays in the history.
    @MainActor func testAnOldClippingStaysInTheHistoryAfterItsShelf() throws
    {
        let shelf = ClippingList(name: "Shelf", context: self.context)
        shelf.isShelf = true

        let item = PasteboardItem(text: "Old", context: self.context)
        item.setValue(Date(timeIntervalSinceNow: -60 * 60), forKey: "date")
        item.mutableSetValue(forKey: "lists").add(shelf)
        for index in 0 ..< UserDefaults.shared.historyLimit.rawValue { _ = PasteboardItem(text: "New \(index)", context: self.context) }

        XCTAssertTrue(item.takeOffShelves())
        XCTAssertGreaterThan(item.date.timeIntervalSinceNow, -60)
    }

    /// A clipping trashed after it was lined up is skipped.
    @MainActor func testThePasteStackKeepsItsOrder() throws
    {
        defer { PasteStack.clear() }

        let items = ["One", "Two", "Three"].map { PasteboardItem(text: $0, context: self.context) }
        try self.context.save()

        PasteStack.load(items)
        items[1].trashedDate = Date()
        try self.context.save()

        XCTAssertEqual(PasteStack.takeNext(in: self.context)?.contentText, "One")
        XCTAssertEqual(PasteStack.takeNext(in: self.context)?.contentText, "Three")
        XCTAssertNil(PasteStack.takeNext(in: self.context))
        XCTAssertFalse(PasteStack.current.isActive)
    }

    @MainActor func testCopyingSomethingAgainMovesItToTheTop() async throws
    {
        let first = PasteboardItem.make(item: "First" as NSString, date: Date().addingTimeInterval(-60), context: self.context)
        first.customTitle = "Mine"
        first.isFavorite = true
        _ = PasteboardItem.make(item: "Second" as NSString, date: Date().addingTimeInterval(-30), context: self.context)
        try self.context.save()

        func texts() throws -> [String?]
        {
            self.context.refreshAllObjects()
            return try self.context.fetch(PasteboardItem.historyFetchRequest()).map(\.contentText)
        }

        try await self.save("First")
        XCTAssertEqual(try texts(), ["First", "Second"])
        XCTAssertEqual(first.customTitle, "Mine")
        XCTAssertTrue(first.isFavorite)

        UserDefaults.shared.movesRepeatedCopies = false
        defer { UserDefaults.shared.removeObject(forKey: "movesRepeatedCopies") }
        try await self.save("Second")
        XCTAssertEqual(try texts(), ["Second", "First", "Second"])
    }

    @MainActor func testARepeatedCopyKeepsWhatIsNew() async throws
    {
        func cell(_ formula: String) -> [String: Data] { ["public.utf8-plain-text": Data("5".utf8), "com.example.cells": Data(formula.utf8)] }
        try await self.save(cell("=A1"))
        try await self.save("Between")
        try await self.save(cell("=B2"))

        let cells = try self.items().filter { $0.contentText == "5" }
        XCTAssertEqual(cells.count, 1)
        XCTAssertEqual(cells.first?.representations.filter { $0.type == .other }.map(\.dataValue), [Data("=B2".utf8)])

        // A shortcut that got the formatting mustn't lose it to an earlier copy of the words.
        try await self.save("Hello")
        try await self.save("Between again")
        let rtf = Data(#"{\rtf1\ansi {\b Hello}}"#.utf8)
        try await self.save(["public.rtf": rtf, "public.utf8-plain-text": Data("Hello".utf8)], isFromShortcut: true)
        XCTAssertTrue(try self.items().contains { $0.contentText == "Hello" && $0.hasFormatting })
    }

    /// Copying the same words again mustn't tell that they're in there, or lose them.
    @MainActor func testACopyOfALockedClippingIsSavedAgain() async throws
    {
        defer { PasteStack.clear() }

        let list = ClippingList(name: "Locked", context: self.context)
        let locked = PasteboardItem(text: "Same words", context: self.context)
        locked.mutableSetValue(forKey: "lists").add(list)
        try self.context.save()
        PasteStack.load([locked])

        list.isLocked = true
        try self.context.save()
        PasteStack.removeMissing(in: self.context)
        XCTAssertTrue(PasteStack.current.isEmpty)

        try await self.save("Same words")
        XCTAssertEqual(try self.context.fetch(PasteboardItem.historyFetchRequest()).map(\.contentText), ["Same words"])
        XCTAssertEqual(try self.items().count, 2)
    }

    @MainActor func testSmartListsMatchEveryRule() throws
    {
        let link = PasteboardItem.make(item: NSURL(string: "https://example.com/swift")!, context: self.context)
        let text = PasteboardItem(text: "Swift", context: self.context)

        let list = ClippingList(name: "Swift links", context: self.context)
        list.rule = { var rule = ListRule(); rule.kind = .link; rule.text = "SWIFT"; return rule }()
        try self.context.save()

        let rule = try XCTUnwrap(list.rule)
        XCTAssertTrue(rule.matches(link))
        XCTAssertFalse(rule.matches(text))
    }

    @MainActor func testEditingReplacesEveryTextFormat() throws
    {
        let link = PasteboardItem.make(item: NSURL(string: "https://example.com/old")!, context: self.context)
        try self.context.save()

        link.replaceText(with: "New text")
        try self.context.save()

        XCTAssertEqual(link.contentText, "New text")
        XCTAssertNil(link.linkURL)
        XCTAssertEqual(ClippingKind(link), .text)
        XCTAssertEqual(try self.context.count(for: PasteboardItemRepresentation.fetchRequest()), 1)
    }

    /// They're never moved to Older Clippings, so nothing else would show them.
    @MainActor func testFavoritesAndListedClippingsStayPastTheLimit() throws
    {
        let list = ClippingList(name: "List", context: self.context)
        for index in 0 ..< 14
        {
            let item = PasteboardItem.make(item: "Clipping \(index)" as NSString, date: Date(timeIntervalSince1970: Double(index)), context: self.context)
            if index == 0 { item.isFavorite = true }
            if index == 1 { item.mutableSetValue(forKey: "lists").add(list) }
            item.isPinned = (index == 13)
        }
        try self.context.save()
        defer { self.context.delete(list) }

        let expected = (3 ... 13).reversed().map { "Clipping \($0)" } + ["Clipping 1", "Clipping 0"]
        XCTAssertEqual(try self.context.fetch(PasteboardItem.historyFetchRequest()).withinHistoryLimit.map(\.contentText), expected)
        XCTAssertEqual(try PasteboardItem.historyCount(in: self.context), expected.count)

        _ = try self.manager.expiredObjectIDs(in: self.context)
        try self.context.save()
        XCTAssertEqual(try self.expiredItems().map(\.contentText), ["Clipping 2"])
        XCTAssertEqual(try PasteboardItem.historyCount(in: self.context), expected.count)
    }

    @MainActor func testClippingsPastTheLimitCanComeBackForAWhile() throws
    {
        for index in 0 ..< 13
        {
            _ = PasteboardItem.make(item: "Clipping \(index)" as NSString, date: Date(timeIntervalSince1970: Double(index)), context: self.context)
        }

        let now = Date()
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, now: now), [])
        try self.context.save()
        XCTAssertEqual(try self.expiredItems().map(\.contentText), ["Clipping 2", "Clipping 1", "Clipping 0"])

        // Put one back, star one and leave one.
        let items = try self.expiredItems()
        items[0].returnToHistory()
        items[1].isFavorite = true
        try self.context.save()
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, now: now), [])
        try self.context.save()
        XCTAssertEqual(try self.expiredItems().map(\.contentText), ["Clipping 3", "Clipping 0"])

        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, now: now + DatabaseManager.recoveryPeriod + 1).count, 2)

        // Only a higher limit brings them all back, not room left by a clipping that was deleted.
        UserDefaults.shared.historyLimit = ._25
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, now: now), [])
        XCTAssertEqual(try self.expiredItems().count, 2)
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, returnsOlderClippings: true, now: now), [])
        try self.context.save()
        XCTAssertEqual(try self.expiredItems(), [])
    }

    @MainActor func testExpiredImagesStayWithinTheirSpace() async throws
    {
        try await self.save("Older text")
        for index in 0 ..< 3
        {
            try await self.save(["public.png": Data(repeating: UInt8(index), count: 100)])
        }
        for index in 0 ..< 10 { try await self.save("Newer \(index)") }

        let deleted = try self.manager.expiredObjectIDs(in: self.context, recoverySize: 250).map { self.context.object(with: $0) as? PasteboardItem }
        XCTAssertEqual(deleted.map { $0?.files.first?.dataValue?.first }, [0])
    }

    @MainActor func testEmptyTextIsNotSaved() async throws
    {
        for text in ["", "  \n\t", "\u{200B}\u{FEFF}\u{A0}"] { await self.assertFails(["public.utf8-plain-text": Data(text.utf8)], with: .blankItem) }
        await self.assertFails(["public.html": Data("<p> <br></p>".utf8), "public.utf8-plain-text": Data("\n".utf8)], with: .blankItem)
        XCTAssertEqual(try self.items().count, 0)
    }

    /// Shortcuts shows a notification for each error, and it tries a copy up to six times.
    @MainActor func testAShortcutCopyWithNothingToSaveFailsQuietly() async throws
    {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = CaptureLedger(directory: directory)
        ledger.record(.changeHeard, changeCount: 0)

        let emptyImage = ["public.png": Data(), UTI.suggestedName: Data("Private name.png".utf8)]
        for _ in 0 ..< 2
        {
            let isSettled = try await self.manager.saveShortcutCopy([emptyImage], ledger: ledger)
            XCTAssertFalse(isSettled)
        }
        ledger.flushForTesting()

        var entries = ledger.loadEntries()
        XCTAssertEqual(entries.dropFirst().map(\.note), Array(repeating: "noItem · public.png (0 bytes)", count: 2))
        XCTAssertEqual(CaptureLedger.stats(from: entries, now: Date() + 400).copiesMissed, 1)

        // A later try that gets the copy still saves it, and a repeat is settled too.
        let image = ["public.png": Data(repeating: 1, count: 10)]
        for _ in 0 ..< 2
        {
            let isSettled = try await self.manager.saveShortcutCopy([image], ledger: ledger)
            XCTAssertTrue(isSettled)
        }
        ledger.flushForTesting()

        entries = ledger.loadEntries()
        XCTAssertEqual(CaptureLedger.stats(from: entries, now: Date() + 400).copiesMissed, 0)
        XCTAssertEqual(try self.items().count, 1)
    }

    @MainActor func testSeveralImagesAreOneClippingInOrder() async throws
    {
        let images = (1 ... 3).map { Data(repeating: UInt8($0), count: 10) }
        try await self.save(items: images.map { ["public.png": $0] })

        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(try self.items().count, 1)
        XCTAssertEqual(item.files.map(\.dataValue), images)
        XCTAssertEqual(ClippingKind(item), .image)

        // The same images again are the same clipping, and fewer of them aren't.
        await self.assertFails(images.map { ["public.png": $0] }, with: .duplicateItem)
        try await self.save(items: images.prefix(2).map { ["public.png": $0] })
        XCTAssertEqual(try self.items().count, 2)
    }

    /// A shortcut passes on one image. The app then reads the whole copy.
    @MainActor func testTheAppCompletesWhatAShortcutSaved() async throws
    {
        let images = (1 ... 2).map { Data(repeating: UInt8($0), count: 10) }
        try await self.save(["public.png": images[0]], isFromShortcut: true)
        try await self.save(items: images.map { ["public.png": $0] }, isNewCopy: false)

        XCTAssertEqual(try self.items().map { $0.files.map(\.dataValue) }, [images])
    }

    @MainActor func testADocumentIsSavedWithItsName() async throws
    {
        let data = Data("%PDF-1.7".utf8)
        try await self.save(["com.adobe.pdf": data, "public.file-url": Data("file:///private/Report.pdf".utf8), UTI.suggestedName: Data("Report".utf8)])

        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(item.representations.map(\.type), [.document])
        XCTAssertEqual(item.files.first?.documentName, "Report.pdf")
        XCTAssertEqual(item.files.first?.dataValue, data)
        XCTAssertEqual(ClippingKind(item), .document)
    }

    /// Apps add a PDF of what's copied to many copies, and Safari adds a web archive.
    @MainActor func testTextWithOtherFormatsIsStillText() async throws
    {
        try await self.save(["public.utf8-plain-text": Data("Hello".utf8), "com.adobe.pdf": Data("%PDF".utf8), "com.apple.webarchive": Data([1])])
        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(ClippingKind(item), .text)
        XCTAssertEqual(item.representations.map(\.uti), ["public.utf8-plain-text", "com.apple.webarchive"])
    }

    /// Contacts, events and formats no one has heard of are files, not text or nothing at all.
    @MainActor func testAnythingElseIsSavedAsAFile() async throws
    {
        let copies: [(type: String, contents: String, name: String?)] = [
            ("public.vcard", "BEGIN:VCARD\r\nFN:Johnny Appleseed\r\nEND:VCARD", "Johnny Appleseed.vcf"),
            ("public.svg-image", "<svg/>", nil),
            ("com.example.unheard-of", "?", nil)
        ]

        for copy in copies
        {
            let data = Data(copy.contents.utf8)
            try await self.save([copy.type: data])

            let item = try XCTUnwrap(self.items().max { $0.date < $1.date })
            XCTAssertEqual(item.files.map(\.uti), [copy.type])
            XCTAssertEqual(item.files.first?.dataValue, data)
            if let name = copy.name { XCTAssertEqual(item.listTitle, name) }
        }
    }

    /// Only the app a file came from can open its location, so that can't stand in for the file.
    @MainActor func testAFileOfAnUnknownTypeIsKeptInsteadOfItsLocation() async throws
    {
        let data = Data("?".utf8)
        try await self.save(["com.example.unheard-of": data, "public.file-url": Data("file:///tmp/a.unheard".utf8)])

        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(item.representations.map(\.uti), ["com.example.unheard-of"])
        XCTAssertEqual(item.files.first?.dataValue, data)
    }

    /// The background reader and the drop both go by data alone, and item providers are what the app reads.
    @MainActor func testItemProvidersKeepAnAppsOwnFormat() async throws
    {
        let itemProvider = NSItemProvider(object: "1\t2" as NSString)
        itemProvider.registerDataRepresentation(forTypeIdentifier: "com.example.cells", visibility: .all) { $0(Data("=A1".utf8), nil); return nil }

        let context = self.manager.persistentContainer.newBackgroundContext()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.manager.savePasteboard(in: context, representationProvider: {
                PasteboardItemRepresentation.representations(for: [itemProvider], in: context, completionHandler: $0)
            }, completionHandler: { continuation.resume(with: $0) })
        }

        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.copy(try XCTUnwrap(self.items().first))
        XCTAssertEqual(pasteboard.string, "1\t2")
        XCTAssertEqual(pasteboard.data(forPasteboardType: "com.example.cells"), Data("=A1".utf8))
    }

    @MainActor func testCopyingPlainTextLeavesOnlyTheFormattingBehind() async throws
    {
        try await self.save(["public.utf8-plain-text": Data("Bold".utf8), "public.html": Data("<b>Bold</b>".utf8), "com.example.cells": Data("=A1".utf8)])

        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        let item = try XCTUnwrap(self.items().first)

        pasteboard.copy(item, asPlainText: true)
        XCTAssertEqual(pasteboard.string, "Bold")
        XCTAssertEqual(Set(pasteboard.types), ["public.utf8-plain-text", UTI.clipping])

        pasteboard.copy(item, asPlainText: false)
        XCTAssertNotNil(pasteboard.data(forPasteboardType: "public.html"))

        // A document's name is text too, but the document is what was copied.
        try await self.save(["public.utf8-plain-text": Data("Report.pdf".utf8), "com.adobe.pdf": Data("%PDF".utf8)])
        pasteboard.copy(try XCTUnwrap(self.items().first { !$0.files.isEmpty }), asPlainText: true)
        XCTAssertEqual(pasteboard.data(forPasteboardType: "com.adobe.pdf"), Data("%PDF".utf8))

        // A document beside it doesn't bring the formatting back.
        pasteboard.copy(try self.items(), asPlainText: true)
        XCTAssertEqual(pasteboard.numberOfItems, 2)
        for index in 0 ..< 2 { XCTAssertFalse(pasteboard.contains(pasteboardTypes: ["public.html"], inItemSet: [index])) }
    }

    @MainActor func testEveryItemOfACopyIsKept() async throws
    {
        try await self.save(items: ["One", "Two"].map { ["public.utf8-plain-text": Data($0.utf8)] })

        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(item.itemCount, 2)
        XCTAssertEqual(item.contentText, "One\nTwo")

        item.replaceText(with: "Three")
        XCTAssertEqual(item.contentText, "Three")
        XCTAssertEqual(item.representations.count, 1)
    }

    /// Some apps put a file's name or a thumbnail beside the file.
    @MainActor func testADocumentBesideItsNameOrPictureIsSaved() async throws
    {
        let pdf = Data("%PDF".utf8)
        try await self.save(["public.utf8-plain-text": Data("Report.pdf".utf8), "com.adobe.pdf": pdf])
        XCTAssertEqual(try self.items().first?.preferredRepresentation?.type, .document)

        try await self.save(["public.png": Data([1]), "com.adobe.pdf": pdf + [1], UTI.suggestedName: Data("Invoice".utf8)])
        let item = try XCTUnwrap(self.items().max { $0.date < $1.date })
        XCTAssertEqual(item.representations.map(\.type), [.document])
        XCTAssertEqual(item.files.first?.documentName, "Invoice.pdf")
    }

    func testOnlyANameMakesADocumentTheCopy()
    {
        func isFile(_ type: String = "com.adobe.pdf", text: String? = nil, name: String? = nil) -> Bool
        {
            PasteboardItemRepresentation.isCopiedFile(type, text: text, name: name, fileURL: nil)
        }

        XCTAssertFalse(isFile(text: "See Report.pdf for\nthe details"))
        XCTAssertFalse(isFile(text: "https://example.com/Report.pdf"))
        XCTAssertFalse(isFile(text: "Hello", name: "Selection"))
        XCTAssertFalse(isFile("com.apple.quicktime-movie", name: "IMG_0001"))
        XCTAssertTrue(isFile(text: "Report", name: "Report"))
    }

    /// Text and links have no data of their own, and used to be left out.
    @MainActor func testCopyingADocumentKeepsItsText() async throws
    {
        try await self.save(["public.utf8-plain-text": Data("Report.pdf".utf8), "com.adobe.pdf": Data("%PDF".utf8)])

        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        pasteboard.copy(try XCTUnwrap(self.items().first))
        XCTAssertEqual(pasteboard.string, "Report.pdf")
        XCTAssertEqual(pasteboard.data(forPasteboardType: "com.adobe.pdf"), Data("%PDF".utf8))
    }

    @MainActor func testSortingLeavesCategoriesChosenByHand() async throws
    {
        try await self.save("First")
        try await self.save("Second")
        let items = try self.items()
        items[0].category = .food
        try self.context.save()

        let context = self.manager.persistentContainer.newBackgroundContext()
        let categories = Dictionary(uniqueKeysWithValues: items.map { ($0.objectID, SmartCategory?.some(.note)) })
        try await context.perform { try self.manager.setCategories(categories, in: context) }

        XCTAssertEqual(Set(try self.items().map(\.category)), [.food, .note])
    }

    /// A code goes for good, without the Trash or Older Clippings, unless the person keeps it.
    @MainActor func testSignInCodesDeleteThemselves() async throws
    {
        UserDefaults.shared.deletesSignInCodes = true
        UserDefaults.shared.skipsLikelySecrets = true
        defer { ["deletesSignInCodes", "skipsLikelySecrets"].forEach(UserDefaults.shared.removeObject) }

        try await self.save("493017")
        try await self.save("482913")
        await self.assertFails(["public.utf8-plain-text": Data("Tr0ub4dor&3".utf8)], with: .privateItem)

        try XCTUnwrap(self.items().first { $0.contentText == "493017" }).isPinned = true
        try self.context.save()

        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context), [])
        let later = Date().addingTimeInterval(PasteboardItem.signInCodeLifetime + 1)
        let code = try XCTUnwrap(self.items().first { $0.contentText == "482913" })
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, now: later), [code.objectID])

        // One that was kept stays, even after it's no longer pinned.
        try XCTUnwrap(self.items().first { $0.contentText == "493017" }).isPinned = false
        try self.context.save()
        XCTAssertEqual(try self.manager.expiredObjectIDs(in: self.context, now: later), [code.objectID])

        // The code is still on the pasteboard, and opening the app mustn't save it again.
        await self.assertSkipped("482913")
    }

    @MainActor func testCopiedLinksAreCleanedWhenAsked() async throws
    {
        let copy = ["public.utf8-plain-text": Data("https://example.com/a?utm_source=x&id=1".utf8), "public.html": Data("<a href='https://example.com/a?utm_source=x&id=1'>A</a>".utf8)]
        UserDefaults.shared.cleansLinks = true
        defer { UserDefaults.shared.removeObject(forKey: "cleansLinks") }

        try await self.save(copy)
        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(item.linkURL?.absoluteString, "https://example.com/a?id=1")
        XCTAssertEqual(item.representations.map(\.type), [.text])

        await self.assertFails(copy, with: .duplicateItem)
    }

    @MainActor func testClearingRecentClippingsKeepsWhatIsKept() throws
    {
        let old = PasteboardItem.make(item: "Old" as NSString, date: Date().addingTimeInterval(-3_600), context: self.context)
        let pinned = PasteboardItem.make(item: "Pinned" as NSString, context: self.context)
        pinned.isPinned = true
        let trashed = PasteboardItem.make(item: "Trashed" as NSString, context: self.context)
        trashed.trashedDate = Date()
        let restored = PasteboardItem.make(item: "Restored" as NSString, date: Date().addingTimeInterval(-3_600), context: self.context)
        restored.expiredDate = Date()
        restored.restore()
        let recent = PasteboardItem.make(item: "Recent" as NSString, context: self.context)
        try self.context.save()

        try self.manager.markForDeletion(copiedSince: Date().addingTimeInterval(-15 * 60), in: self.context)
        XCTAssertEqual([old, pinned, trashed, restored, recent].map(\.isMarkedForDeletion), [false, false, true, false, true])
    }

    /// Build 26 shipped with Model 4, whose store has no indexes.
    func testAnOlderStoreOpensAndGetsIndexes() throws
    {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Model.sqlite")

        let modelURL = try XCTUnwrap(Bundle(for: DatabaseManager.self).url(forResource: "Model 4", withExtension: "mom", subdirectory: "Model.momd"))
        let oldModel = try XCTUnwrap(NSManagedObjectModel(contentsOf: modelURL))
        // Two models can't both claim the app's classes.
        oldModel.entities.forEach { $0.managedObjectClassName = "NSManagedObject" }

        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: oldModel)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: [NSPersistentHistoryTrackingKey: true])
        let oldContext = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = coordinator
        try oldContext.performAndWait {
            let item = NSManagedObject(entity: oldModel.entitiesByName["PasteboardItem"]!, insertInto: oldContext)
            item.setValue(Date(timeIntervalSince1970: 1), forKey: "date")
            item.setValue(true, forKey: "isFavorite")

            // Text is saved before formatting, as `RepresentationType` orders them.
            let representations = [(0, "public.utf8-plain-text", "Hello"), (1, "public.html", "<p>Hello</p>")].map { (type, uti, string) in
                let representation = NSManagedObject(entity: oldModel.entitiesByName["PasteboardItemRepresentation"]!, insertInto: oldContext)
                representation.setValuesForKeys(["type": type, "uti": uti, "string": string])
                return representation
            }
            item.setValue(NSOrderedSet(array: representations), forKey: "representations")
            try oldContext.save()
        }
        try coordinator.remove(store)

        let container = RSTPersistentContainer(name: "Model", managedObjectModel: self.manager.persistentContainer.managedObjectModel)
        let description = NSPersistentStoreDescription(url: url)
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        container.shouldAddStoresAsynchronously = false
        var loadError: Error?
        container.loadPersistentStores { loadError = $1 }
        XCTAssertNil(loadError)

        let items = try container.viewContext.fetch(PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>)
        XCTAssertEqual(items.map(\.isFavorite), [true])
        XCTAssertEqual(items.first?.representations.map(\.uti), ["public.utf8-plain-text", "public.html"])
        try container.persistentStoreCoordinator.persistentStores.forEach(container.persistentStoreCoordinator.remove)

        // SQLite keeps each index's definition as text in the file.
        let contents = [url, directory.appending(path: "Model.sqlite-wal")].map { (try? Data(contentsOf: $0)) ?? Data() }.reduce(Data(), +)
        XCTAssertNotNil(contents.range(of: Data("byDateIndex".utf8)))
    }

    @MainActor func testKindsAreStored() async throws
    {
        try await self.save(#"{"name": "Clipboard", "tags": ["ios"]}"#)
        let item = try XCTUnwrap(self.items().first)
        XCTAssertEqual(ClippingKind(stored: item.kindName), .code(.json))
        XCTAssertNil(ClippingKind(stored: nil))
        XCTAssertNil(ClippingKind(stored: "0:text"))
    }

    @MainActor private func expiredItems() throws -> [PasteboardItem]
    {
        try self.context.fetch(PasteboardItem.expiredFetchRequest())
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
            PasteboardItemRepresentation.representations(for: [["public.html": Data("<p>Hello <b>there</b></p>".utf8)]], in: self.context) { (representations) in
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

    /// Undo put back all of a clipping's old lists, which took it out of a locked one it had gone into since.
    @MainActor func testUndoLeavesAClippingInItsLockedList() async throws
    {
        let (manager, _, list) = try await self.makeManagerOnDisk(clippings: 1)
        let context = manager.persistentContainer.viewContext
        let undoManager = UndoManager()
        manager.undoManager = undoManager

        let item = try XCTUnwrap(list.fetchedObjects?.first)
        let lists = ["Plain", "Locked"].map { ClippingList(name: $0, context: context) }
        lists[1].isLocked = true
        try manager.saveViewContext(canUndo: false)

        item.mutableSetValue(forKey: "lists").add(lists[0])
        try manager.saveViewContext()
        item.mutableSetValue(forKey: "lists").add(lists[1])
        try manager.saveViewContext(canUndo: false)

        undoManager.undo()
        XCTAssertTrue(item.isLocked)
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
        item.setValue(NSSet(object: representation), forKey: "representations")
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
        XCTFail("Timed out at line \(line).", line: line)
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
        try await self.save(items: [snapshot], isNewCopy: isNewCopy, isFromShortcut: isFromShortcut)
    }

    private func save(items: [[String: Data]], isNewCopy: Bool = true, isFromShortcut: Bool = false) async throws
    {
        let context = self.manager.persistentContainer.newBackgroundContext()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.manager.savePasteboard(in: context, isNewCopy: isNewCopy, isFromShortcut: isFromShortcut, representationProvider: {
                PasteboardItemRepresentation.representations(for: items, in: context, completionHandler: $0)
            }, completionHandler: { continuation.resume(with: $0) })
        }
    }

    private func assertFails(_ snapshot: [String: Data], with expected: PasteboardError) async
    {
        await self.assertFails([snapshot], with: expected)
    }

    private func assertFails(_ items: [[String: Data]], with expected: PasteboardError) async
    {
        do
        {
            try await self.save(items: items)
            XCTFail("The copy was saved.")
        }
        catch
        {
            XCTAssertEqual(error as? PasteboardError, expected)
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
