//
//  ShortcutFileRequests.swift
//  ClipboardKit
//
//  Matches a shortcut's request for a file with the check that allowed it.
//

import Foundation

/// The checks that said a copy needs the action that takes files, until that action runs.
///
/// Each copy of the shortcut runs the check and then the action, and runs can overlap.
public struct ShortcutFileRequests: Codable, Equatable
{
    public enum Answer: Equatable
    {
        /// The check ran at this time.
        case allowed(Date)

        /// The check ran, but the action came too late, such as after a permission question nobody answered.
        case late

        /// No check ran, so the content could be a page Shortcuts just downloaded.
        case notRequested
    }

    private static let limit: TimeInterval = 120

    /// Overlapping runs finish within this time unless one is waiting for an answer.
    private static let overlap: TimeInterval = 60

    /// Checks whose action hasn't run yet.
    private var waiting = [Date]()
    private var latest: Date?

    public init() {}

    public mutating func add(_ date: Date)
    {
        self.waiting.append(date)
        self.latest = date
    }

    /// Takes the check that belongs to an action that runs now. The oldest is first in line, but one left behind by a
    /// run that stopped gives way to a newer one.
    public mutating func take(at now: Date) -> Answer
    {
        // Leave out dates from before the clock was changed.
        self.waiting.removeAll { $0 > now || now.timeIntervalSince($0) > 3600 }

        let current = self.waiting.filter { now.timeIntervalSince($0) < Self.limit }
        if let date = current.first(where: { now.timeIntervalSince($0) < Self.overlap }) ?? current.first
        {
            self.waiting.removeAll { $0 <= date }
            return .allowed(date)
        }

        if let latest, abs(now.timeIntervalSince(latest)) < Self.limit { return .allowed(latest) }
        guard !self.waiting.isEmpty else { return .notRequested }

        self.waiting = []
        return .late
    }
}

public extension UserDefaults
{
    private static let shortcutFileRequestsLock = NSLock()

    /// Changes the requests, which are stored because iOS can end the app between a check and its action.
    func updateShortcutFileRequests<Result>(_ change: (inout ShortcutFileRequests) -> Result) -> Result
    {
        Self.shortcutFileRequestsLock.withLock {
            let key = "shortcutFileRequests"
            var requests = self.data(forKey: key).flatMap { try? JSONDecoder().decode(ShortcutFileRequests.self, from: $0) } ?? ShortcutFileRequests()
            defer { self.set(try? JSONEncoder().encode(requests), forKey: key) }
            return change(&requests)
        }
    }
}
