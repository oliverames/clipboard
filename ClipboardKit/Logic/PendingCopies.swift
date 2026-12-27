//
//  PendingCopies.swift
//  ClipboardKit
//
//  Keeps track of which copies heard in the background still have to be saved.
//

import Foundation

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
    private static let repeatInterval: TimeInterval = 0.5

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

public extension UserDefaults
{
    /// Records that the pasteboard was read and its copy is in the history. The app hears about it through `didChangePasteboard`.
    func markBackgroundRead(startedAt date: Date)
    {
        self.lastBackgroundReadDate = max(date, self.lastBackgroundReadDate ?? .distantPast)
    }
}
