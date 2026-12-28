//
//  ListLock.swift
//  Clipboard
//
//  Opens locked lists with Face ID or the passcode, until the app leaves the screen.
//

import LocalAuthentication
import UIKit

extension Notification.Name
{
    /// Comes first, while an open clipping can still be told apart.
    static let willHideLockedClippings = Notification.Name("WillHideLockedClippingsNotification")
    static let listLockDidChange = Notification.Name("ListLockDidChangeNotification")
}

@MainActor
final class ListLock
{
    static let shared = ListLock()

    private(set) var isUnlocked = false
    /// Whether locked clippings may have been on screen until now. Only of use while they're being hidden.
    private(set) var wasUnlocked = false
    private var isAsking = false

    private init()
    {
        // iOS takes its picture for the app switcher after this.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { ListLock.shared.lock() }
        }
    }

    /// Whether the device has a passcode, without which there's nothing to ask for.
    static var isAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    func unlock() async
    {
        guard !self.isUnlocked, !self.isAsking else { return }

        self.isAsking = true
        defer { self.isAsking = false }

        let context = LAContext()
        var error: NSError?

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        {
            let reason = NSLocalizedString("Open your locked lists.", comment: "")
            guard (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else { return }
        }
        else if (error as? LAError)?.code != .passcodeNotSet
        {
            return
        }
        // Turning off the passcode takes the passcode, so whoever did that could open the lists anyway.

        guard UIApplication.shared.applicationState != .background else { return }
        self.isUnlocked = true
        NotificationCenter.default.post(name: .listLockDidChange, object: nil)
    }

    func lock()
    {
        self.wasUnlocked = self.isUnlocked
        self.isUnlocked = false
        NotificationCenter.default.post(name: .willHideLockedClippings, object: nil)
        NotificationCenter.default.post(name: .listLockDidChange, object: nil)
    }
}
