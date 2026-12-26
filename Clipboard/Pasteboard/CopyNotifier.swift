//
//  CopyNotifier.swift
//  Clipboard
//
//  Posts a notification for each copy the app hears in the background but isn't allowed to read.
//
//  A Shortcuts automation saves the copy when the notification arrives. The notification is passive, so it's meant
//  to arrive without a banner, unless the person asks for banners to swipe down on, as in Clip. Swiping down saves
//  the copy through the ClipboardNotification extension, and tapping opens the app, which reads the copy itself.
//  It never says what was copied, and it's removed as soon as the copy is saved.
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

    /// The pasteboard only holds the latest copy, so each notification replaces the one before.
    private static let notificationIdentifier = "ClipboardChanged"

    /// How long a copy can wait before the app says it may have been missed.
    private static let timeout: TimeInterval = 60

    private let center = UNUserNotificationCenter.current()
    private var pendingCopies = PendingCopies()

    private init()
    {
    }

    /// iOS only starts the automation with full permission, not the quiet kind it gives without asking. There's never a sound or a badge.
    func requestAuthorization() async
    {
        _ = try? await self.center.requestAuthorization(options: [.alert])
    }

    func post(for date: Date)
    {
        guard let copy = self.pendingCopies.add(date: date) else { return }

        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("Clipboard Changed", comment: "")
        content.body = NSLocalizedString("Swipe down to save it.", comment: "")
        content.categoryIdentifier = Self.categoryIdentifier
        content.threadIdentifier = Self.categoryIdentifier
        content.interruptionLevel = UserDefaults.shared.showsCopyBanners ? .active : .passive

        let request = UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil)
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
        let (_, missedCount) = self.pendingCopies.settle(readAt: date)
        self.recordMissedCopies(missedCount)

        // By date, so a newer copy's notification stays.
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
