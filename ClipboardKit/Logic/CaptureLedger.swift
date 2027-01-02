//
//  CaptureLedger.swift
//  ClipboardKit
//
//  A small, shared ledger of background-capture events, written into
//  the App Group so the app, the widget extension, and the keyboard all append to
//  the same file. It records what happened and when — a pasteboard change was
//  heard, a widget reload was asked for, the widget ran, a clipping was saved, or
//  a copy was missed — so the capture pipeline can be measured instead of guessed
//  at. It never records clipboard contents: only the change count, the event, and
//  which process logged it. (ac158ef removed content logging deliberately; keep it
//  out of here too.)
//

import Foundation

/// A single kind of thing that can happen in the capture pipeline.
public enum CaptureEvent: String, Codable, CaseIterable
{
    /// The app heard the pasteboard change (CFNotification / PBServerConnection listener).
    case changeHeard
    /// The app asked the system to run the widget (WidgetCenter.reloadTimelines).
    case reloadRequested
    /// The widget extension's timeline provider actually ran.
    case widgetRan
    /// The capture extension ran at the app's request.
    case extensionRan
    /// A clipping was written to the store.
    case saved
    /// The current change count was already saved, so nothing was written.
    case duplicate
    /// The store wasn't ready yet, so the copy waited for it.
    case storeWaited
    /// The store never became ready, so the copy couldn't be saved here.
    case storeUnavailable
    /// The system wouldn't let this process see the pasteboard.
    case readRefused
    /// The app gave up asking the widget without a save landing.
    case missed
    /// The app read the pasteboard itself on returning to the foreground.
    case foregroundRead
    /// The app posted a notification for a copy it couldn't read.
    case notificationPosted
    /// A shortcut handed the app a copy.
    case shortcutRan
    /// The copy was left out on purpose, such as during a pause or because it's private.
    case skipped
}

/// Which process wrote a ledger entry.
public enum CaptureSource: String, Codable
{
    case app
    case widget
    case captureExtension
    case notification
    case keyboard
    case other

    public static var current: CaptureSource
    {
        guard let identifier = Bundle.main.bundleIdentifier else { return .other }
        if identifier.hasSuffix(".ClipboardReader") { return .widget }
        if identifier.hasSuffix(".ClipboardCapture") { return .captureExtension }
        if identifier.hasSuffix(".ClipboardNotification") { return .notification }
        if identifier.hasSuffix(".ClipboardKeyboard") { return .keyboard }
        // The app's own bundle id has no extension suffix.
        if identifier.contains("ClipboardReader") { return .widget }
        if identifier.contains("ClipboardKeyboard") { return .keyboard }
        return .app
    }
}

/// One line in the ledger.
public struct CaptureLedgerEntry: Codable
{
    public let date: Date
    public let source: CaptureSource
    public let event: CaptureEvent
    /// The pasteboard change count this entry is about, when known. The change
    /// count is the join key that lets a reload be matched to the save it caused.
    public let changeCount: Int?
    /// Which retry this was, for reload requests.
    public let attempt: Int?
    /// A short, content-free note (e.g. an error description or a type-identifier list).
    public let note: String?

    public init(date: Date = Date(), source: CaptureSource = .current, event: CaptureEvent, changeCount: Int? = nil, attempt: Int? = nil, note: String? = nil)
    {
        self.date = date
        self.source = source
        self.event = event
        self.changeCount = changeCount
        self.attempt = attempt
        self.note = note
    }
}

/// Aggregate numbers computed from the ledger, for the Diagnostics screen.
public struct CaptureStats
{
    // One of each per copy. A copy that repeats the last clipping counts as saved, because it is in the history.
    public var copies = 0
    public var copiesSaved = 0
    public var copiesSkipped = 0
    public var copiesMissed = 0
    /// Copies that something may still save.
    public var copiesPending = 0

    // How often each step ran.
    public var changesHeard = 0
    public var notifications = 0
    public var shortcutRuns = 0
    public var foregroundReads = 0
    public var reloadsRequested = 0
    public var widgetRuns = 0
    public var readsRefused = 0
    public var storeUnavailables = 0

    public var firstEventDate: Date?
    public var lastEventDate: Date?

    /// The share of the copies Clipboard should have saved that it didn't, 0...1. Nil when there are none yet.
    public var missRate: Double?
    {
        let count = self.copiesSaved + self.copiesMissed
        return count > 0 ? Double(self.copiesMissed) / Double(count) : nil
    }

    public init() {}
}

/// Decides whether a pasteboard change count still needs handling, so the widget's
/// read is idempotent: if the system starts the widget more than once for the same
/// copy, only the first run does work. A change count of 0 is treated as "unknown"
/// and always processed (the pasteboard reports 0 before anything is read).
public enum ChangeCountGate
{
    /// The system restarts the count from zero when the device restarts, so a count
    /// handled before then says nothing about the copy that has the same count now.
    public static func shouldProcess(_ changeCount: Int, lastHandled: Int, handledSinceRestart: Bool = true) -> Bool
    {
        guard changeCount != 0, handledSinceRestart else { return true }
        return changeCount != lastHandled
    }

    /// When the device last started.
    public static var restartDate: Date
    {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return .distantPast }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec))
    }
}

public extension UserDefaults
{
    /// Whether the copy with this change count still has to be saved. Shared by the app and its extensions.
    func needsCapture(changeCount: Int) -> Bool
    {
        let isSinceRestart = self.lastSavedChangeCountDate.map { $0 >= ChangeCountGate.restartDate } ?? false
        return ChangeCountGate.shouldProcess(changeCount, lastHandled: self.lastSavedChangeCount, handledSinceRestart: isSinceRestart)
    }

    func markCaptured(changeCount: Int)
    {
        guard changeCount != 0 else { return }
        self.lastSavedChangeCount = changeCount
        self.lastSavedChangeCountDate = Date()
    }
}

public final class CaptureLedger
{
    public static let shared = CaptureLedger()

    private let queue = DispatchQueue(label: "com.oliverames.clipboard.capture-ledger")
    private let coordinator = NSFileCoordinator()
    private let maximumSize: Int
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()

    /// Where the ledger file lives. Nil in the default instance means "derive from the
    /// App Group container at use time"; tests inject a temporary directory instead.
    private let directoryOverride: URL?
    private let isEnabledOverride: Bool?

    private init()
    {
        self.directoryOverride = nil
        self.isEnabledOverride = nil
        self.maximumSize = 128 * 1024

        self.encoder = Self.makeEncoder()
        self.decoder.dateDecodingStrategy = .custom(Self.decodeDate)
    }

    /// Dedicated instance for tests: a fixed directory, an explicit enabled flag, and a
    /// small size cap so trimming can be exercised without writing megabytes.
    public init(directory: URL, isEnabled: Bool = true, maximumSize: Int = 128 * 1024)
    {
        self.directoryOverride = directory
        self.isEnabledOverride = isEnabled
        self.maximumSize = maximumSize

        self.encoder = Self.makeEncoder()
        self.decoder.dateDecodingStrategy = .custom(Self.decodeDate)
    }

    // Copies can be less than a second apart, so dates keep their milliseconds. Lines from build 25 and earlier have none.
    private static let dateFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func makeEncoder() -> JSONEncoder
    {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { (date, encoder) in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Self.dateFormat))
        }
        return encoder
    }

    private static func decodeDate(from decoder: Decoder) throws -> Date
    {
        let string = try decoder.singleValueContainer().decode(String.self)
        return try (try? Self.dateFormat.parse(string)) ?? Date.ISO8601FormatStyle().parse(string)
    }

    /// Whether capture logging is on, which it is until the person turns it off. The statistics need it.
    public var isEnabled: Bool
    {
        if let isEnabledOverride = self.isEnabledOverride { return isEnabledOverride }
        return UserDefaults.shared.captureDiagnosticsEnabled
    }

    private var fileURL: URL?
    {
        if let directoryOverride = self.directoryOverride
        {
            return directoryOverride.appendingPathComponent("capture-ledger.jsonl")
        }

        guard
            let appGroup = Bundle.main.appGroups.first,
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return nil }

        return (TestStore.isActive ? TestStore.testDirectoryURL ?? container : container).appendingPathComponent("capture-ledger.jsonl")
    }

    /// Blocks until all queued writes have been flushed. For tests only.
    public func flushForTesting()
    {
        self.queue.sync {}
    }

    /// The current ledger file, if one exists. Exposed so a device test can pull it.
    public var ledgerFileURL: URL?
    {
        guard let fileURL = self.fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return fileURL
    }

    /// Copies the ledger to `destination`, overwriting it. Used by the device test to
    /// stage the ledger where `devicectl` can copy it off the phone. Before the first event the copy is empty.
    @discardableResult
    public func exportCopy(to destination: URL) -> Bool
    {
        self.queue.sync {}
        do { try (self.ledgerFileURL.map { try Data(contentsOf: $0) } ?? Data()).write(to: destination, options: .atomic); return true }
        catch { return false }
    }

    /// Append one event. Cheap and fire-and-forget; safe to call from any process.
    public func record(_ event: CaptureEvent, changeCount: Int? = nil, attempt: Int? = nil, note: String? = nil)
    {
        guard self.isEnabled else { return }

        let entry = CaptureLedgerEntry(source: .current, event: event, changeCount: changeCount, attempt: attempt, note: note)

        self.queue.async {
            self.append(entry)
        }
    }

    /// Records how saving a copy went, and marks the copy handled unless trying again could help.
    ///
    /// - Parameter snapshot: What arrived, if it's known. When it can't be saved, its formats and sizes are noted, never what's in it.
    public func recordSave(_ result: Result<Void, Error>, changeCount: Int, snapshot: [[String: Data]] = [])
    {
        func note(_ reason: String) -> String
        {
            let items = snapshot.prefix(5).map { (item) in
                item.filter { $0.key != UTI.suggestedName }.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value.count) bytes)" }.joined(separator: ", ")
            }
            return ([reason] + items).joined(separator: " · ")
        }

        switch result
        {
        case .success:
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            self.record(.saved, changeCount: changeCount)

        case .failure(PasteboardError.duplicateItem):
            // Same content as the last clipping.
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            self.record(.duplicate, changeCount: changeCount)

        case .failure(PasteboardError.privateItem):
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            self.record(.skipped, changeCount: changeCount, note: "private")

        case .failure(PasteboardError.blankItem):
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            self.record(.skipped, changeCount: changeCount, note: "empty text")

        case .failure(PasteboardError.unsupportedItem):
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            self.record(.storeUnavailable, changeCount: changeCount, note: note("unsupported item"))

        case .failure(let error):
            self.record(.storeUnavailable, changeCount: changeCount, note: note(String(describing: error)))
        }
    }

    private func append(_ entry: CaptureLedgerEntry)
    {
        guard let fileURL = self.fileURL else { return }
        guard let line = try? self.encoder.encode(entry), let newline = "\n".data(using: .utf8) else { return }

        var coordinationError: NSError?
        self.coordinator.coordinate(writingItemAt: fileURL, options: [], error: &coordinationError) { (url) in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0

            if size > 0, size + line.count + 1 <= self.maximumSize, let handle = try? FileHandle(forWritingTo: url)
            {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line + newline)
                return
            }

            // Keep the file bounded by dropping whole lines from the front.
            let existing = self.trimmed((try? Data(contentsOf: url)) ?? Data(), toAtMost: self.maximumSize / 2)
            try? (existing + line + newline).write(to: url, options: .atomic)
        }
    }

    /// Drops whole leading lines until the data is at most `limit` bytes.
    private func trimmed(_ data: Data, toAtMost limit: Int) -> Data
    {
        guard data.count > limit else { return data }

        let newline = UInt8(ascii: "\n")
        var start = data.count - limit
        // Advance to just past the next newline so we never keep a partial line.
        while start < data.count, data[data.startIndex + start] != newline
        {
            start += 1
        }
        if start < data.count { start += 1 }
        guard start < data.count else { return Data() }

        return data.subdata(in: (data.startIndex + start) ..< data.endIndex)
    }

    /// Parse the ledger into entries, oldest first. Reads under coordination.
    public func loadEntries() -> [CaptureLedgerEntry]
    {
        guard let fileURL = self.fileURL else { return [] }

        var data = Data()
        var coordinationError: NSError?
        self.coordinator.coordinate(readingItemAt: fileURL, options: [], error: &coordinationError) { (url) in
            data = (try? Data(contentsOf: url)) ?? Data()
        }

        guard !data.isEmpty else { return [] }

        var entries = [CaptureLedgerEntry]()
        for line in data.split(separator: UInt8(ascii: "\n")) where !line.isEmpty
        {
            if let entry = try? self.decoder.decode(CaptureLedgerEntry.self, from: Data(line))
            {
                entries.append(entry)
            }
        }
        return entries
    }

    /// How long a copy can go unsaved before it counts as missed. Matches the time `CopyNotifier` waits.
    private static let missInterval: TimeInterval = 60

    /// Pure, testable aggregation from a list of entries, oldest first.
    ///
    /// Copies are followed one by one, because in the background iOS reports a change count of 0 for all of them. One read
    /// only gets the newest copy, so a save settles that one, and older ones that are still waiting were missed.
    public static func stats(from entries: [CaptureLedgerEntry], since startDate: Date? = nil, now: Date = Date()) -> CaptureStats
    {
        let entries = entries.filter { $0.date >= startDate ?? .distantPast }
        enum Outcome { case waiting, saved, skipped }

        struct Copy
        {
            var date: Date
            var lastChangeDate: Date
            var changeCount: Int
            var outcome = Outcome.waiting
        }

        var stats = CaptureStats()
        var copies = [Copy]()

        func settle(_ entry: CaptureLedgerEntry, as outcome: Outcome)
        {
            let changeCount = entry.changeCount ?? 0

            // Another process can finish a save after the next copy was heard, and a known change count says which copy it was.
            // Without one, it's the newest.
            let match = changeCount == 0 ? nil : copies.lastIndex { $0.changeCount == changeCount }
            let newest = copies.indices.last.flatMap { changeCount == 0 || copies[$0].changeCount == 0 ? $0 : nil }

            // The app can find a copy it never heard, because it wasn't running. If the newest one is settled, this isn't it,
            // unless all it found is what a shortcut had saved.
            let isKnown = match != nil || newest.map { copies[$0].outcome == .waiting || entry.event == .duplicate } ?? false
            guard isKnown, let index = match ?? newest else
            {
                if changeCount != 0 { copies.append(Copy(date: entry.date, lastChangeDate: entry.date, changeCount: changeCount, outcome: outcome)) }
                return
            }

            // Reading a saved copy again changes nothing.
            if copies[index].outcome != .saved { copies[index].outcome = outcome }
            if copies[index].changeCount == 0 { copies[index].changeCount = changeCount }
        }

        for entry in entries
        {
            if stats.firstEventDate == nil { stats.firstEventDate = entry.date }
            stats.lastEventDate = entry.date

            switch entry.event
            {
            case .changeHeard:
                stats.changesHeard += 1
                let changeCount = entry.changeCount ?? 0

                // Some apps write to the pasteboard more than once for one copy.
                if let last = copies.last, entry.date.timeIntervalSince(last.lastChangeDate) < PendingCopies.repeatInterval || (changeCount != 0 && changeCount == last.changeCount)
                {
                    copies[copies.count - 1].lastChangeDate = entry.date
                }
                else
                {
                    copies.append(Copy(date: entry.date, lastChangeDate: entry.date, changeCount: changeCount))
                }

            case .saved, .duplicate: settle(entry, as: .saved)
            case .skipped: settle(entry, as: .skipped)
            case .notificationPosted: stats.notifications += 1
            case .shortcutRan: stats.shortcutRuns += 1
            case .foregroundRead: stats.foregroundReads += 1
            case .reloadRequested: stats.reloadsRequested += 1
            case .widgetRan: stats.widgetRuns += 1
            case .readRefused: stats.readsRefused += 1
            case .storeUnavailable: stats.storeUnavailables += 1
            case .extensionRan, .storeWaited, .missed: break
            }
        }

        stats.copies = copies.count
        for (index, copy) in copies.enumerated()
        {
            switch copy.outcome
            {
            case .saved: stats.copiesSaved += 1
            case .skipped: stats.copiesSkipped += 1
            case .waiting where index == copies.count - 1 && now.timeIntervalSince(copy.date) < Self.missInterval: stats.copiesPending += 1
            case .waiting: stats.copiesMissed += 1
            }
        }
        return stats
    }

    public func clear()
    {
        guard let fileURL = self.fileURL else { return }

        self.queue.sync {
            var coordinationError: NSError?
            self.coordinator.coordinate(writingItemAt: fileURL, options: .forDeleting, error: &coordinationError) { (url) in
                try? Data().write(to: url, options: .atomic)
            }
        }
    }
}
