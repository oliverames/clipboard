//
//  CopyNotifier.swift
//  Clipboard
//
//  Posts a quiet notification for each copy the app hears in the background but isn't allowed to read.
//
//  The notification is what lets something else read the copy: a Shortcuts automation that runs when it
//  arrives, or the ClipboardNotification extension when it's pulled down. It never says what was copied, and
//  it's removed as soon as the copy is saved.
//

import UIKit
import UserNotifications

import ClipboardKit

extension Notification.Name
{
    static let backgroundSavingDidChange = Notification.Name("BackgroundSavingDidChangeNotification")
}

/// Its state is only touched on the main queue.
final class CopyNotifier
{
    static let shared = CopyNotifier()

    /// Matches `UNNotificationExtensionCategory` in the ClipboardNotification extension.
    private static let categoryIdentifier = "ClipboardCopy"

    /// How long a copy can wait before the app says it may have been missed.
    private static let timeout: TimeInterval = 60

    private let center = UNUserNotificationCenter.current()
    private var pendingCopies = PendingCopies()

    private init()
    {
    }

    /// Asks for quiet delivery, which iOS grants without an alert. Notifications then only appear in Notification
    /// Center, with no banner, sound or badge.
    func requestAuthorization() async
    {
        _ = try? await self.center.requestAuthorization(options: [.alert, .provisional])
    }

    func post(for date: Date)
    {
        guard let copy = self.pendingCopies.add(date: date) else { return }

        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("New Copy", comment: "")
        content.body = NSLocalizedString("Pull down to save it to Clipboard.", comment: "")
        content.categoryIdentifier = Self.categoryIdentifier
        content.threadIdentifier = Self.categoryIdentifier
        content.interruptionLevel = .passive

        let request = UNNotificationRequest(identifier: copy.identifier, content: content, trigger: nil)
        self.center.add(request) { (error) in
            Diagnostics.shared.log("Posted a copy notification; error=\(error.map { String(describing: $0) } ?? "none")")
            CaptureLedger.shared.record(.notificationPosted, note: error.map { String(describing: $0) })
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) {
            guard self.pendingCopies.expire(copy) else { return }
            UserDefaults.shared.lastMissedCopyDate = copy.date
            self.recordMissedCopies(1)
            NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        }
    }

    /// Removes the notifications for copies made by the time the pasteboard was read.
    func settle(readAt date: Date)
    {
        let (settled, missedCount) = self.pendingCopies.settle(readAt: date)
        self.recordMissedCopies(missedCount)

        if !settled.isEmpty
        {
            self.center.removeDeliveredNotifications(withIdentifiers: settled.map(\.identifier))
        }

        // Also covers copies that timed out, and those posted before the app was last started.
        self.center.getDeliveredNotifications { (notifications) in
            let identifiers = notifications.filter { $0.request.content.categoryIdentifier == Self.categoryIdentifier && $0.date <= date }.map(\.request.identifier)
            guard !identifiers.isEmpty else { return }
            self.center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    private func recordMissedCopies(_ count: Int)
    {
        guard count > 0 else { return }
        UserDefaults.shared.missedCopyCount += count
        CaptureLedger.shared.record(.missed, note: "\(count) not read in time")
    }
}
