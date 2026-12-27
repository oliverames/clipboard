//
//  LockMonitor.swift
//  Clipboard
//
//  Says when the iPhone locks. iOS's public signal is about protected data, which needs a passcode and can come after the
//  Lock Screen shows, so this also listens to the one the lock screen sends.
//

import UIKit
import notify

/// Only used on the main queue.
final class LockMonitor
{
    private var token = NOTIFY_TOKEN_INVALID

    var isLocked: Bool {
        var state: UInt64 = 0
        if self.token != NOTIFY_TOKEN_INVALID { notify_get_state(self.token, &state) }
        return state != 0 || !UIApplication.shared.isProtectedDataAvailable
    }

    func start(onLock: @escaping () -> Void)
    {
        let status = notify_register_dispatch("com.apple.springboard.lockstate", &self.token, .main) { [weak self] _ in
            if self?.isLocked == true { onLock() }
        }
        if status != NOTIFY_STATUS_OK { self.token = NOTIFY_TOKEN_INVALID }
        Diagnostics.shared.log("Watching for the iPhone to lock; status=\(status)")

        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { _ in onLock() }
    }
}
