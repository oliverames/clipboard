//
//  PendingCopies.swift
//  ClipboardKit
//
//  Keeps track of which copies heard in the background still have to be saved.
//

import Foundation
import UniformTypeIdentifiers

/// Copies that were announced with a notification and haven't been saved yet, oldest first.
///
/// The pasteboard only holds the latest copy, so one read settles every copy made before it: the newest of them
/// was saved, and the others were already gone.
public struct PendingCopies
{
    public struct Copy: Equatable
    {
        public let identifier: String
        public let date: Date
    }

    /// Some apps write to the pasteboard more than once for a single copy.
    public static let repeatInterval: TimeInterval = 0.5

    public private(set) var copies = [Copy]()
    private var lastChangeDate: Date?

    public init() {}

    /// Adds a copy. Returns nil if it's part of the one before it.
    public mutating func add(date: Date) -> Copy?
    {
        defer { self.lastChangeDate = date }
        if let lastChangeDate, date.timeIntervalSince(lastChangeDate) < Self.repeatInterval { return nil }

        let copy = Copy(identifier: "Copy-" + UUID().uuidString, date: date)
        self.copies.append(copy)
        return copy
    }

    /// Settles the copies made by the time the pasteboard was read.
    public mutating func settle(readAt date: Date) -> (settled: [Copy], missedCount: Int)
    {
        let settled = self.copies.filter { $0.date <= date }
        self.copies.removeAll { $0.date <= date }
        return (settled, max(0, settled.count - 1))
    }

    /// Gives up on a copy. Returns whether it was still waiting.
    public mutating func expire(_ copy: Copy) -> Bool
    {
        guard let index = self.copies.firstIndex(of: copy) else { return false }
        self.copies.remove(at: index)
        return true
    }
}

/// Whether a shortcut has saved the newest copy, and if not, why the app can't be sure of it. The reasons go in the log.
public enum ShortcutCopyState: String
{
    case saved
    case formattingMissing = "the shortcut saved the words, not the formatting"
    case noShortcut = "no shortcut has saved a copy"
    case notHeard = "no copy heard since the app started"
    case tooSoon = "the shortcut ran less than half a second after the copy"
    case notSaved = "the copy is newer than the shortcut's last save"
}

public extension UserDefaults
{
    /// Records that the pasteboard was read and its copy is in the history. The app hears about it through `didChangePasteboard`.
    func markBackgroundRead(startedAt date: Date)
    {
        self.lastBackgroundReadDate = max(date, self.lastBackgroundReadDate ?? .distantPast)
    }

    /// Records that a shortcut read the pasteboard and its copy is in the history.
    func markShortcutRead(startedAt date: Date, isRich: Bool)
    {
        guard date >= self.lastShortcutReadDate ?? .distantPast else { return }
        self.lastShortcutReadDate = date
        self.lastShortcutReadWasRich = isRich
    }

    /// Whether a shortcut has saved the newest copy, so the app needn't paste it again.
    ///
    /// - Parameters:
    ///   - heardDate: When the app heard of the newest copy, or nil if it hasn't heard of one since it started.
    ///   - offersRichFormats: Whether the pasteboard has an image, a document or formatted text. Part of a web page can reach a
    ///     shortcut as its address alone, so the app still has to read the rest.
    func shortcutCopyState(heardAt heardDate: Date?, offersRichFormats: Bool) -> ShortcutCopyState
    {
        guard let readDate = self.lastShortcutReadDate else { return .noShortcut }
        guard let heardDate else { return .notHeard }

        // Shortcuts gets the copy a moment before its action starts. A copy made in between isn't the one it saved.
        // On an iPhone, a copy's own run starts 0.9 seconds after it at the earliest.
        guard readDate.timeIntervalSince(heardDate) >= 0.5 else { return readDate > heardDate ? .tooSoon : .notSaved }
        return (self.lastShortcutReadWasRich || !offersRichFormats) ? .saved : .formattingMissing
    }

    /// How long to give a shortcut that may still be saving the newest copy, or nil if there's nothing to wait for.
    func shortcutWait(for state: ShortcutCopyState, heardAt heardDate: Date?, now: Date = Date()) -> TimeInterval?
    {
        guard state == .notSaved || state == .tooSoon, let heardDate, self.allowsSaving(by: .shortcut) else { return nil }

        // It usually takes one to three seconds.
        let wait = heardDate.addingTimeInterval(4).timeIntervalSince(now)
        return (wait > 0 && wait <= 4) ? wait : nil
    }
}

public extension UTType
{
    /// Whether a pasteboard type holds an image, a document or formatted text.
    static func isRichFormat(_ identifier: String) -> Bool
    {
        guard let type = UTType(identifier) else { return false }
        return [.image, .rtf, .html, .rtfd, .flatRTFD].contains { type.conforms(to: $0) } || PasteboardItemRepresentation.documentType(in: [identifier]) != nil
    }
}
