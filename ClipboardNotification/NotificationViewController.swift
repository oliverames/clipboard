//
//  NotificationViewController.swift
//  ClipboardNotification
//
//  Saves the current copy when its notification is swiped down. The notification is on screen then, which is
//  when iOS lets an extension read the pasteboard.
//

import UIKit
import UserNotifications
import UserNotificationsUI

import ClipboardKit

@objc(NotificationViewController)
final class NotificationViewController: UIViewController, UNNotificationContentExtension
{
    /// The first read can come just before the notification counts as being on screen.
    private static let retryDelay: TimeInterval = 0.5
    private static let maximumAttempts = 4

    private let label = UILabel()
    private var notification: UNNotification?
    private var openDate = Date()

    override func viewDidLoad()
    {
        super.viewDidLoad()

        self.label.text = NSLocalizedString("Saving…", comment: "")
        self.label.font = .preferredFont(forTextStyle: .headline)
        self.label.adjustsFontForContentSizeCategory = true
        self.label.textAlignment = .center
        self.label.numberOfLines = 0
        self.label.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.label)

        NSLayoutConstraint.activate([
            self.label.leadingAnchor.constraint(equalTo: self.view.layoutMarginsGuide.leadingAnchor),
            self.label.trailingAnchor.constraint(equalTo: self.view.layoutMarginsGuide.trailingAnchor),
            self.label.topAnchor.constraint(equalTo: self.view.topAnchor, constant: 16),
            self.label.bottomAnchor.constraint(equalTo: self.view.bottomAnchor, constant: -16)
        ])
    }

    func didReceive(_ notification: UNNotification)
    {
        UserDefaults.shared.registerAppDefaults()

        // Keeps the app from removing the notification while it's being read.
        self.openDate = Date()
        self.notification = notification
        UserDefaults.shared.copyNotificationOpenDate = self.openDate

        guard UserDefaults.shared.allowsSaving(by: .notification) else {
            self.label.text = UserDefaults.shared.isSavingPaused
                ? NSLocalizedString("Saving is paused, so this copy wasn't saved.", comment: "")
                : NSLocalizedString("Saving with a banner is off. Tap to open Clipboard and save this copy.", comment: "")
            return
        }

        self.save(notification, attempt: 1)
    }

    override func viewDidDisappear(_ animated: Bool)
    {
        super.viewDidDisappear(animated)
        self.removeNotification()
    }

    private func removeNotification()
    {
        guard let request = self.notification?.request else { return }

        let copyIdentifier = request.content.userInfo[UserDefaults.copyIdentifierKey] as? String
        guard UserDefaults.shared.closeCopyNotification(for: copyIdentifier, openedAt: self.openDate) else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [request.identifier])
    }

    private func save(_ notification: UNNotification, attempt: Int)
    {
        let startDate = Date()

        PasteboardCapturer.shared.capture(for: .notification) { (error) in
            guard error != nil else { return self.finish(notification, startDate: startDate) }

            guard attempt < Self.maximumAttempts else {
                self.label.text = NSLocalizedString("Couldn't save this copy. Tap to open Clipboard and save it.", comment: "")
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) {
                self.save(notification, attempt: attempt + 1)
            }
        }
    }

    private func finish(_ notification: UNNotification, startDate: Date)
    {
        // Lets the app remove the notifications for earlier copies as well.
        UserDefaults.shared.markBackgroundRead(startedAt: startDate)
        UserDefaults.shared.lastAutomaticSaveDate = startDate
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), .didChangePasteboard, nil, nil, true)

        // A newer copy's notification may have arrived in this view during the save. It's saving its own copy.
        guard notification === self.notification else { return }
        self.removeNotification()
        self.extensionContext?.dismissNotificationContentExtension()
    }
}
