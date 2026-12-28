//
//  CopyNotifier.swift
//  Clipboard
//
//  Posts a notification for each copy the app hears in the background but isn't allowed to read.
//
//  With Save by Itself chosen, a Shortcuts automation saves the copy when the notification arrives. The notification
//  is passive then, so it's meant to arrive without a banner. With Show a Banner chosen, swiping down on it saves the
//  copy through the ClipboardNotification extension, as in Clip. Tapping opens the app, which reads the copy itself.
//  It never says what was copied. It's removed as soon as the copy is saved, shortly after its banner goes away, and
//  when the iPhone locks. Nothing is posted while the iPhone is locked. The automation gets that copy once it's unlocked.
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

    /// How long a copy can wait before the app says it may have been missed. The automation gets longer, because it's
    /// started again for minutes.
    private static var timeout: TimeInterval { UserDefaults.shared.backgroundSavingMethod == .automatic ? 320 : 60 }

    /// How long a notification stays. A banner shows for 7 to 8 seconds, and the automation starts as the notification
    /// arrives and takes 1 to 3.
    private static let notificationLifetime: TimeInterval = 10

    /// When to start the automation again for a copy it hasn't saved. The copy can still be read until the next one
    /// replaces it. The later ones are for Shortcuts itself: on an iPhone it has stopped running automations for over
    /// two minutes.
    private static let retryDelays: [TimeInterval] = [6, 20, 45, 120, 300]

    private let center = UNUserNotificationCenter.current()
    /// Some of these calls wait for iOS to answer, which must not hold up the app's launch. They stay in order.
    private let centerQueue = DispatchQueue(label: "com.oliverames.clipboard.CopyNotifier", qos: .userInitiated)

    private let lockMonitor = LockMonitor()
    private var pendingCopies = PendingCopies()

    /// The copy the current notification is for.
    private var notifiedCopy: PendingCopies.Copy?

    /// A copy the automation wasn't started for, because the iPhone was locked.
    private var copyAwaitingUnlock: PendingCopies.Copy?

    /// The newest copy's timeout and retries. An older copy keeps its timeout, but isn't tried again.
    private var newestCopyWork = [DispatchWorkItem]()

    /// Goes up with each notification. A copy can have several, and each has its own time on screen.
    private var notificationCount = 0

    private init()
    {
    }

    /// Clears what an earlier run left behind, and starts watching for the iPhone to lock.
    func start()
    {
        self.removeNotification()

        self.lockMonitor.start(onLock: { [weak self] in
            Diagnostics.shared.log("The iPhone locked.")
            self?.removeNotification()
        }, onUnlock: { [weak self] in
            self?.saveCopyAwaitingUnlock()
        })
    }

    /// iOS only starts the automation with full permission, not the quiet kind it gives without asking. There's never a
    /// sound or a badge. After the first time, iOS doesn't ask again.
    func requestAuthorization() async
    {
        _ = try? await self.center.requestAuthorization(options: [.alert])
    }

    /// Asks for notifications, or opens their settings if iOS has asked before and won't again.
    @MainActor func turnOnNotifications() async
    {
        if await self.center.notificationSettings().authorizationStatus == .notDetermined
        {
            await self.requestAuthorization()
        }
        else
        {
            await UIApplication.shared.open(URL(string: UIApplication.openNotificationSettingsURLString)!)
        }
    }

    func post(for date: Date)
    {
        guard let copy = self.pendingCopies.add(date: date) else { return }

        self.newestCopyWork = []
        self.tryToSave(copy)
    }

    private func tryToSave(_ copy: PendingCopies.Copy)
    {
        self.schedule(after: Self.timeout) {
            // It gets its time once the iPhone is unlocked.
            guard self.copyAwaitingUnlock != copy || self.pendingCopies.copies.last != copy else { return }
            guard self.pendingCopies.expire(copy) else { return }
            UserDefaults.shared.lastMissedCopyDate = copy.date
            self.recordMissedCopies(1)
            NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        }

        self.notify(for: copy)

        // The notification for the automation is a quiet one, so sending it again shows nothing new.
        for delay in Self.retryDelays
        {
            self.schedule(after: delay) {
                guard self.pendingCopies.copies.last == copy, UserDefaults.shared.backgroundSavingMethod == .automatic, !UserDefaults.shared.isSavingPaused else { return }
                Diagnostics.shared.log("Trying the automation again after \(Int(delay)) seconds.")
                self.notify(for: copy)
            }
        }
    }

    private func schedule(after delay: TimeInterval, _ block: @escaping () -> Void)
    {
        let work = DispatchWorkItem(block: block)
        self.newestCopyWork.append(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Starts over with a copy that arrived while the iPhone was locked, if nothing has replaced or saved it.
    private func saveCopyAwaitingUnlock()
    {
        guard let copy = self.copyAwaitingUnlock else { return }
        self.copyAwaitingUnlock = nil
        guard self.pendingCopies.copies.last == copy, !UserDefaults.shared.isSavingPaused else { return }

        Diagnostics.shared.log("The iPhone unlocked. Trying the automation for a copy that arrived before.")
        self.newestCopyWork.forEach { $0.cancel() }
        self.newestCopyWork = []
        self.tryToSave(copy)
    }

    private func notify(for copy: PendingCopies.Copy)
    {
        guard !self.lockMonitor.isLocked else {
            if UserDefaults.shared.backgroundSavingMethod == .automatic { self.copyAwaitingUnlock = copy }
            return Diagnostics.shared.log("Posted nothing, because the iPhone is locked.")
        }
        self.copyAwaitingUnlock = nil
        self.notifiedCopy = copy
        self.notificationCount += 1
        let notificationCount = self.notificationCount
        UserDefaults.shared.notifiedCopyIdentifier = copy.identifier

        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("Clipboard Changed", comment: "")
        let showsBanner = UserDefaults.shared.backgroundSavingMethod == .banner
        content.body = showsBanner ? NSLocalizedString("Swipe down to save it.", comment: "") : NSLocalizedString("Tap to save the copy.", comment: "")
        content.categoryIdentifier = Self.categoryIdentifier
        content.threadIdentifier = Self.categoryIdentifier
        content.userInfo = [UserDefaults.copyIdentifierKey: copy.identifier]
        content.interruptionLevel = showsBanner ? .active : .passive

        let request = UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil)
        self.centerQueue.async {
            self.center.add(request) { (error) in
                Diagnostics.shared.log("Posted a copy notification; error=\(error.map { String(describing: $0) } ?? "none")")
                CaptureLedger.shared.record(.notificationPosted, note: error.map { String(describing: $0) })

                // It may have locked while the notification was on its way.
                DispatchQueue.main.async {
                    if self.lockMonitor.isLocked { self.removeNotification() }
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.notificationLifetime) {
            // A newer notification has its own time, and one that's pulled down goes when it's closed.
            guard notificationCount == self.notificationCount, (UserDefaults.shared.copyNotificationOpenDate ?? .distantPast) < copy.date else { return }
            self.removeNotification()
        }
    }

    /// Removes the notifications for copies made by the time the pasteboard was read.
    func settle(readAt date: Date)
    {
        let (_, missedCount) = self.pendingCopies.settle(readAt: date)
        self.recordMissedCopies(missedCount)

        // A newer copy's notification stays.
        if let notifiedCopy, notifiedCopy.date <= date { self.removeNotification() }
    }

    /// Gives up on the copies still waiting, because one made during a pause replaced them. Trying the automation again
    /// would save that one.
    func discardPendingCopies()
    {
        self.recordMissedCopies(self.pendingCopies.settle(readAt: Date()).settled.count)
        self.removeNotification()
    }

    private func removeNotification()
    {
        self.notifiedCopy = nil
        self.centerQueue.async {
            self.center.removePendingNotificationRequests(withIdentifiers: [Self.notificationIdentifier])
            self.center.removeDeliveredNotifications(withIdentifiers: [Self.notificationIdentifier])
        }
    }

    private func recordMissedCopies(_ count: Int)
    {
        guard count > 0 else { return }
        UserDefaults.shared.missedCopyCount += count
        CaptureLedger.shared.record(.missed, note: "\(count) not read in time")
    }
}
