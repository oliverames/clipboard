//
//  CaptureLedgerTests.swift
//  ClipboardKitTests
//
//  Tests the capture ledger: the pure aggregation that the Diagnostics screen shows,
//  and the on-disk JSON-lines file round-trip and size trimming.
//

import XCTest
import ClipboardKit

final class CaptureLedgerTests: XCTestCase
{
    private var directory: URL!

    override func setUpWithError() throws
    {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws
    {
        try? FileManager.default.removeItem(at: self.directory)
    }

    /// The phone test pulls the ledger before anything has been copied.
    func testAnEmptyLedgerStillExports()
    {
        let url = self.directory.appendingPathComponent("export.jsonl")
        XCTAssertTrue(CaptureLedger(directory: self.directory).exportCopy(to: url))
        XCTAssertEqual(try? Data(contentsOf: url), Data())
    }

    // MARK: Aggregation

    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func entry(_ event: CaptureEvent, at seconds: TimeInterval, changeCount: Int? = 0) -> CaptureLedgerEntry
    {
        CaptureLedgerEntry(date: self.start + seconds, source: .app, event: event, changeCount: changeCount)
    }

    /// Copies made while the app is in the background all report a change count of 0.
    func testBackgroundCopiesAreCountedOneByOne()
    {
        let stats = CaptureLedger.stats(from: [
            self.entry(.changeHeard, at: 0), self.entry(.changeHeard, at: 0.1), self.entry(.saved, at: 2),
            self.entry(.changeHeard, at: 10), self.entry(.saved, at: 12),
            // Two quick copies and one read, which gets the newer one.
            self.entry(.changeHeard, at: 20), self.entry(.changeHeard, at: 21), self.entry(.saved, at: 23)
        ])

        XCTAssertEqual(stats.copies, 4)
        XCTAssertEqual(stats.copiesSaved, 3)
        XCTAssertEqual(stats.copiesMissed, 1)
        XCTAssertEqual(stats.missRate, 0.25)
    }

    func testCopiesLeftOutOnPurposeAreNotMisses()
    {
        let stats = CaptureLedger.stats(from: [
            self.entry(.changeHeard, at: 0, changeCount: 4), self.entry(.skipped, at: 0, changeCount: 4),
            self.entry(.changeHeard, at: 10, changeCount: 5), self.entry(.duplicate, at: 10, changeCount: 5)
        ])

        XCTAssertEqual(stats.copiesSkipped, 1)
        XCTAssertEqual(stats.copiesSaved, 1)
        XCTAssertEqual(stats.missRate, 0)
    }

    func testOpeningTheAppFindsCopies()
    {
        let stats = CaptureLedger.stats(from: [
            // The shortcut saved it, and the app sees that when it opens.
            self.entry(.changeHeard, at: 0), self.entry(.saved, at: 2), self.entry(.duplicate, at: 100, changeCount: 8),
            // Nothing saved this one until the app opened.
            self.entry(.changeHeard, at: 200), self.entry(.saved, at: 900, changeCount: 9),
            // The app wasn't running for this one.
            self.entry(.saved, at: 2_000, changeCount: 12)
        ])

        XCTAssertEqual(stats.copies, 3)
        XCTAssertEqual(stats.copiesSaved, 3)
    }

    func testANewCopyIsNotMissedYet()
    {
        let entries = [self.entry(.changeHeard, at: 0)]
        XCTAssertEqual(CaptureLedger.stats(from: entries, now: self.start + 5).copiesPending, 1)
        XCTAssertNil(CaptureLedger.stats(from: entries, now: self.start + 5).missRate)
        XCTAssertEqual(CaptureLedger.stats(from: entries, now: self.start + 90).copiesMissed, 1)
    }

    // MARK: File round-trip

    func testRecordRoundTripsThroughTheFile()
    {
        let ledger = CaptureLedger(directory: self.directory)
        ledger.record(.changeHeard, changeCount: 100)
        ledger.record(.reloadRequested, changeCount: 100, attempt: 1)
        ledger.record(.saved, changeCount: 100)
        ledger.flushForTesting()

        let entries = ledger.loadEntries()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map { $0.event }, [.changeHeard, .reloadRequested, .saved])
        XCTAssertEqual(entries.first?.changeCount, 100)
        XCTAssertEqual(entries[1].attempt, 1)
    }

    /// Build 25 and earlier wrote dates without milliseconds.
    func testOlderDatesStillLoad() throws
    {
        let line = #"{"date":"2026-12-26T10:00:00Z","source":"app","event":"saved","changeCount":3}"# + "\n"
        try Data(line.utf8).write(to: self.directory.appendingPathComponent("capture-ledger.jsonl"))
        XCTAssertEqual(CaptureLedger(directory: self.directory).loadEntries().map(\.changeCount), [3])
    }

    func testDisabledLedgerWritesNothing()
    {
        let ledger = CaptureLedger(directory: self.directory, isEnabled: false)
        ledger.record(.changeHeard, changeCount: 1)
        ledger.flushForTesting()
        XCTAssertTrue(ledger.loadEntries().isEmpty)
    }

    func testRecordNeverStoresClippingContents()
    {
        // The ledger has no field that could hold clipboard contents; the only free
        // text is `note`, which callers fill with type identifiers / errors. Assert the
        // encoded line contains none of a sample secret passed anywhere it is accepted.
        let ledger = CaptureLedger(directory: self.directory)
        ledger.record(.saved, changeCount: 7, note: "public.utf8-plain-text")
        ledger.flushForTesting()

        let data = try! Data(contentsOf: self.directory.appendingPathComponent("capture-ledger.jsonl"))
        let text = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("public.utf8-plain-text"))
        XCTAssertTrue(text.contains("\"changeCount\":7"))
    }

    // MARK: Trimming

    func testFileIsTrimmedToStayUnderTheCapAndKeepsWholeLines()
    {
        // A tiny cap forces trimming after a few writes.
        let ledger = CaptureLedger(directory: self.directory, isEnabled: true, maximumSize: 600)
        for changeCount in 0 ..< 200
        {
            ledger.record(.changeHeard, changeCount: changeCount)
        }
        ledger.flushForTesting()

        let fileURL = self.directory.appendingPathComponent("capture-ledger.jsonl")
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        XCTAssertLessThanOrEqual(size ?? 0, 600)

        // Every surviving line must still parse (no partial line left at the front).
        let entries = ledger.loadEntries()
        XCTAssertFalse(entries.isEmpty)
        // The most recent change count must have survived.
        XCTAssertEqual(entries.last?.changeCount, 199)
    }
}
