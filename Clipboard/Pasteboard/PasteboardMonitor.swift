//
//  PasteboardMonitor.swift
//  Clip
//
//  Created by Riley Testut on 6/11/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import AVFoundation
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit

import ClipboardKit
import Roxas

extension Notification.Name
{
    /// Posted when a copy wasn't saved because it might be from a pause.
    static let didSkipPossiblyPausedCopy = Notification.Name("DidSkipPossiblyPausedCopyNotification")
}

private let PasteboardMonitorDidChangePasteboard: @convention(c) (CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?) -> Void =
{ (center, observer, name, object, userInfo) in
    ApplicationMonitor.shared.pasteboardMonitor.didChangePasteboard()
}

private let PasteboardMonitorIgnoreNextPasteboardChange: @convention(c) (CFNotificationCenter?, UnsafeMutableRawPointer?, CFNotificationName?, UnsafeRawPointer?, CFDictionary?) -> Void =
{ (center, observer, name, object, userInfo) in
    ApplicationMonitor.shared.pasteboardMonitor.ignoreNextPasteboardChange = true
}

class PasteboardMonitor
{
    /// Delays, in seconds, between retries of a failed daemon read.
    private static let daemonReadRetryDelays: [TimeInterval] = [1, 3]

    private(set) var isStarted = false
    fileprivate var ignoreNextPasteboardChange = false

    /// How long to wait before checking whether the widget saved the pasteboard.
    private static let widgetCheckDelay: TimeInterval = 20

    /// How many times to ask the widget before giving up on a copy.
    private static let widgetMaximumAttempts = 9

    /// Whether a widget capture is currently in flight.
    private var isTriggerRunning = false
    private var triggerAttempts = 0
    private var triggerStartDate: Date?
    /// The pasteboard change count the current widget trigger is trying to capture.
    private var triggerChangeCount = 0

    /// The last copy the app started reading itself, so a change and an activation never both save it.
    private var claimedChangeCount = 0

    /// When the app last heard of a copy, including while iOS hid its change count.
    private var lastChangeDate: Date?
    private var lastWriteDate: Date?

    /// Whether the app is reading a copy it found when it became active, and what waits for that.
    private var isReadingUponActivation = false
    private var activationHandlers = [() -> Void]()

    /// Whether the current copy was left out because it might be from a pause. The history offers to save it, and nothing
    /// replaces it before the person has answered.
    private(set) var hasPossiblyPausedCopy = false
    /// Whether a copy arrived while the app was on screen but not active.
    private var isWaitingForActivation = false
}

extension PasteboardMonitor
{
    func start(completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        guard !self.isStarted else { return }
        self.isStarted = true

        CopyNotifier.shared.start()
        self.registerForNotifications()
        completionHandler(.success(()))
    }
}

extension PasteboardMonitor
{
    /// Reads the pasteboard from the daemon. iOS allows it while the app is active.
    func savePasteboardUsingDaemonReader()
    {
        let types = UIPasteboard.general.types(forItemSet: nil) ?? []
        guard !PrivateCopy.isMarkedPrivate(types: types.joined()) else {
            CaptureLedger.shared.recordSave(.failure(PasteboardError.privateItem), changeCount: UIPasteboard.general.changeCount)
            return
        }

        // The copy can change before it's read, so what the reader returns also says whether it's private or was made
        // from Clipboard's own history.
        let reader = PasteboardDaemonReader()
        reader.markerTypes = Array(PrivateCopy.markers) + [UTI.clipping]
        reader.additionalTypes = { PasteboardFormats.additionalTypes(in: $0, loaded: $1) }

        self.readFromDaemon(reader: reader, attempt: 0)
    }

    private func readFromDaemon(reader: PasteboardDaemonReader, attempt: Int)
    {
        Diagnostics.shared.log("Daemon read start; attempt=\(attempt) state=\(UIApplication.shared.applicationState.rawValue)")

        reader.readGeneralPasteboard { (snapshots, error) in
            #if DEBUG
            self.logDaemonComparison(snapshots: snapshots, error: error)
            #endif

            let types = snapshots?.map { $0.keys.sorted() } ?? []
            Diagnostics.shared.log("Daemon read finished; attempt=\(attempt) items=\(snapshots?.count ?? 0) types=\(types) error=\(error.map { String(describing: $0) } ?? "none")")

            // If the private path is unavailable, keep the existing UIPasteboard behavior as a fallback.
            guard let snapshots = snapshots, !snapshots.isEmpty else {
                // The pasteboard is sometimes briefly unavailable right after it changes, so retry
                // a few times before giving up on it.
                if attempt < Self.daemonReadRetryDelays.count
                {
                    let delay = Self.daemonReadRetryDelays[attempt]
                    Diagnostics.shared.log("Daemon read retrying in \(delay)s")
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        self.readFromDaemon(reader: reader, attempt: attempt + 1)
                    }
                    return
                }

                NSLog("Pasteboard daemon read failed, falling back to UIPasteboard: %@", error?.localizedDescription ?? "no items")
                self.savePasteboardUsingUIPasteboard()
                return
            }

            let changeCount = UIPasteboard.general.changeCount
            DatabaseManager.shared.savePasteboard(snapshot: snapshots) { (result) in
                CaptureLedger.shared.recordSave(result, changeCount: changeCount)

                switch result
                {
                case .success: Diagnostics.shared.log("Daemon snapshot saved")
                case .failure(let error as PasteboardError) where error.isSkippedCopy: Diagnostics.shared.log("Daemon snapshot skipped: \(error)")
                case .failure(let error):
                    NSLog("Failed to save pasteboard daemon snapshot, falling back to UIPasteboard: %@", error.localizedDescription)
                    Diagnostics.shared.log("Daemon snapshot save failed: \(error)")
                    self.savePasteboardUsingUIPasteboard()
                }
            }
        }
    }

    func savePasteboardUsingUIPasteboard()
    {
        Diagnostics.shared.log("UIPasteboard read start; state=\(UIApplication.shared.applicationState.rawValue)")
        
        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount
        Diagnostics.shared.log("UIPasteboard raw: changeCount=\(changeCount) types=\(pasteboard.types) items=\(pasteboard.numberOfItems)")

        DatabaseManager.shared.savePasteboard { (result) in
            CaptureLedger.shared.recordSave(result, changeCount: changeCount)

            switch result
            {
            case .success: Diagnostics.shared.log("UIPasteboard snapshot saved")
            case .failure(let error as PasteboardError) where error.isSkippedCopy: Diagnostics.shared.log("UIPasteboard snapshot skipped: \(error)")
            case .failure(let error):
                Diagnostics.shared.log("UIPasteboard snapshot save failed: \(error)")
            }
        }
    }

    /// Gives a copy that couldn't be read last time another try on each visit to the app.
    func willEnterForeground()
    {
        self.claimedChangeCount = 0
    }

    /// Hands a copy that arrived while the app was on screen but not active to the extension, as the app is
    /// leaving the screen without having become active.
    func didEnterBackground()
    {
        guard self.isWaitingForActivation else { return }
        self.isWaitingForActivation = false
        self.saveFromBackground(date: Date())
    }

    /// Saves a copy that hasn't been saved yet, whether it was made while the app was closed or while something
    /// such as the screenshot editor or Control Center covered it.
    ///
    /// - Parameter completionHandler: Called once the pasteboard can be replaced without losing a copy.
    func savePasteboardUponBecomingActive(completionHandler: (() -> Void)? = nil)
    {
        self.isWaitingForActivation = false

        if let completionHandler { self.activationHandlers.append(completionHandler) }
        defer { self.finishActivation() }

        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount

        // Checking the change count first means iOS only asks about pasting when there is something new to read.
        guard changeCount != 0 else { return }
        defer { UserDefaults.shared.pasteboardCheckDate = Date() }

        guard UserDefaults.shared.needsCapture(changeCount: changeCount) else { return }

        // Password managers clear the pasteboard after a while. In the background that looks like a copy nothing could read.
        guard pasteboard.numberOfItems > 0 else {
            CaptureLedger.shared.record(.skipped, changeCount: changeCount, note: "the clipboard was cleared")
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            return
        }

        // This is a newer copy than the one in question, made while the app was suspended.
        self.forgetPossiblyPausedCopy(keepingHandlers: completionHandler == nil ? 0 : 1)

        // A copy made during a pause stays unsaved, even after the pause.
        switch UserDefaults.shared.pausedCopyAnswer(heardAt: self.lastChangeDate)
        {
        case .save: break
        case .skip:
            CaptureLedger.shared.record(.skipped, changeCount: changeCount, note: "paused")
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            return

        case .unknown:
            // Copies made in Clipboard are already in the history.
            guard !pasteboard.contains(pasteboardTypes: [UTI.clipping]) else { break }
            CaptureLedger.shared.record(.skipped, changeCount: changeCount, note: "possibly paused")
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            self.hasPossiblyPausedCopy = true
            NotificationCenter.default.post(name: .didSkipPossiblyPausedCopy, object: nil)
            return
        }

        // With Save by Itself the shortcut has usually saved it, and reading it again would show iOS's paste message for nothing.
        // Listing the formats doesn't count as pasting. A shortcut only gets one item, so the app reads a copy of several.
        let offersRichFormats = pasteboard.types(forItemSet: nil)?.joined().contains(where: UTType.isRichFormat) ?? true
        let state = UserDefaults.shared.shortcutCopyState(heardAt: self.lastChangeDate, offersRichFormats: offersRichFormats)
        let isSaved = (state == .saved) || (state == .formattingMissing && !UserDefaults.shared.pastesMissingFormatting)
        guard pasteboard.numberOfItems > 1 || !isSaved else {
            CaptureLedger.shared.record(.duplicate, changeCount: changeCount, note: "saved by the shortcut")
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            return
        }

        // Opened right after a copy, the app would paste what the shortcut is about to save. Not while something waits to replace the copy.
        if pasteboard.numberOfItems == 1, self.activationHandlers.isEmpty, let wait = UserDefaults.shared.shortcutWait(for: state, heardAt: self.lastChangeDate)
        {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                guard UIApplication.shared.applicationState == .active else { return }
                self.savePasteboardUponBecomingActive()
            }
            return
        }

        // iOS's own paste alert makes the app inactive and active again, so each copy gets one try or it would ask forever.
        guard self.claim(changeCount: changeCount) else { return }

        self.readUponActivation(changeCount: changeCount, reason: isSaved ? "several items" : state.rawValue)
    }

    func savePossiblyPausedCopy()
    {
        self.hasPossiblyPausedCopy = false
        self.readUponActivation(changeCount: UIPasteboard.general.changeCount)
    }

    func discardPossiblyPausedCopy()
    {
        self.hasPossiblyPausedCopy = false
        self.finishActivation()
    }

    /// Reads the current copy, asking the person for permission to paste if iOS wants that.
    func readUponActivation(changeCount: Int, reason: String? = nil)
    {
        let pasteboard = UIPasteboard.general

        // The names of the formats, never what's in them, show what kind of copy the shortcut couldn't read.
        let formats = "formats: " + pasteboard.types.prefix(12).joined(separator: ", ")
        CaptureLedger.shared.record(.foregroundRead, changeCount: changeCount, note: [reason, formats].compactMap { $0 }.joined(separator: " · "))
        let date = Date()
        self.isReadingUponActivation = true

        pasteboard.requestReadAccess {
            DatabaseManager.shared.savePasteboard(isNewCopy: false) { (result) in
                CaptureLedger.shared.recordSave(result, changeCount: changeCount)
                Diagnostics.shared.log("Foreground read finished: \(result)")

                DispatchQueue.main.async {
                    self.isReadingUponActivation = false
                    self.finishActivation()
                }

                switch result
                {
                case .success: CopyNotifier.shared.settle(readAt: date)
                case .failure(let error as PasteboardError) where error.isSkippedCopy: CopyNotifier.shared.settle(readAt: date)
                case .failure: break
                }
            }
        }
    }
}

private extension PasteboardMonitor
{
    /// Call this when a newer copy has replaced the one in question. What waited for an answer about it would replace
    /// the newer one, so it's dropped, except for the last few handlers.
    func forgetPossiblyPausedCopy(keepingHandlers count: Int = 0)
    {
        guard self.hasPossiblyPausedCopy else { return }
        self.hasPossiblyPausedCopy = false
        self.activationHandlers = self.activationHandlers.suffix(count)

        // Takes away the note that offers to save it.
        NotificationCenter.default.post(name: .didSkipPossiblyPausedCopy, object: nil)
    }

    func finishActivation()
    {
        guard !self.isReadingUponActivation, !self.hasPossiblyPausedCopy else { return }
        let handlers = self.activationHandlers
        self.activationHandlers.removeAll()
        handlers.forEach { $0() }
    }

    /// Whether the caller is the first to read this copy.
    func claim(changeCount: Int) -> Bool
    {
        guard changeCount != 0 else { return true }
        guard changeCount != self.claimedChangeCount else { return false }
        self.claimedChangeCount = changeCount
        return true
    }

    func registerForNotifications()
    {
        // Set up UIKit's pasteboard connection now. If its first use came from inside a change
        // notification, it would wait on the queue that delivers the notification and crash the app.
        _ = UIPasteboard.general.changeCount

        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, nil, PasteboardMonitorDidChangePasteboard, CFNotificationName.didChangePasteboard.rawValue, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, nil, PasteboardMonitorIgnoreNextPasteboardChange, CFNotificationName.ignoreNextPasteboardChange.rawValue, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil) }
        }, CFNotificationName.didChangeSavingPause.rawValue, nil, .deliverImmediately)

        #if !targetEnvironment(simulator)
        let beginListeningSelector = ["Notifications", "Change", "Pasteboard", "To", "Listening", "begin"].reversed().joined()

        let className = ["Connection", "Server", "PB"].reversed().joined()

        let PBServerConnection = NSClassFromString(className) as AnyObject
        _ = PBServerConnection.perform(NSSelectorFromString(beginListeningSelector))
        #endif

        let changedNotification = ["changed", "pasteboard", "apple", "com"].reversed().joined(separator: ".")
        NotificationCenter.default.addObserver(self, selector: #selector(PasteboardMonitor.pasteboardDidUpdate), name: Notification.Name(changedNotification), object: nil)
    }

    @objc func pasteboardDidUpdate()
    {
        // The notification arrives on the pasteboard connection's own queue.
        DispatchQueue.main.async { self.handlePasteboardChange() }
    }

    func handlePasteboardChange()
    {
        let date = Date()

        // Some apps write one copy more than once. A later write would make it look newer than the shortcut's save.
        if self.lastWriteDate.map({ date.timeIntervalSince($0) >= PendingCopies.repeatInterval }) ?? true { self.lastChangeDate = date }
        self.lastWriteDate = date

        self.forgetPossiblyPausedCopy()

        // In the background iOS reports a change count of 0.
        let changeCount = UIPasteboard.general.changeCount
        Diagnostics.shared.log("Pasteboard change notification; state=\(UIApplication.shared.applicationState.rawValue) ignore=\(self.ignoreNextPasteboardChange)")
        CaptureLedger.shared.record(.changeHeard, changeCount: changeCount)

        guard !self.ignoreNextPasteboardChange else {
            self.ignoreNextPasteboardChange = false
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            CaptureLedger.shared.record(.skipped, changeCount: changeCount, note: "made in Clipboard")
            return
        }

        guard !UserDefaults.shared.isSavingPaused else {
            CaptureLedger.shared.record(.skipped, changeCount: changeCount, note: "paused")
            UserDefaults.shared.markCaptured(changeCount: changeCount)
            CopyNotifier.shared.discardPendingCopies()
            return
        }

        DispatchQueue.main.async {
            let applicationState = UIApplication.shared.applicationState

            if applicationState == .active
            {
                // Don't save or notify for items copied from within Clipboard.
                guard !UIPasteboard.general.contains(pasteboardTypes: [UTI.clipping]) else {
                    CaptureLedger.shared.record(.skipped, changeCount: changeCount, note: "made in Clipboard")
                    UserDefaults.shared.markCaptured(changeCount: changeCount)
                    return
                }
            }

            if !DatabaseManager.shared.isStarted
            {
                CaptureLedger.shared.record(.storeWaited, changeCount: changeCount)
            }

            // The store loads asynchronously, so a copy that arrives during launch waits for it.
            DatabaseManager.shared.prepare { (preparation) in
                DispatchQueue.main.async {
                    guard case .success = preparation else {
                        CaptureLedger.shared.record(.storeUnavailable, changeCount: changeCount)
                        return
                    }

                    switch applicationState
                    {
                    case .active: break

                    case .inactive:
                        // Something such as the screenshot editor covers the app. iOS refuses the extension here
                        // too, but the app can read the copy itself as soon as it's active.
                        if UIApplication.shared.applicationState == .active
                        {
                            self.savePasteboardUponBecomingActive()
                        }
                        else
                        {
                            self.isWaitingForActivation = true
                        }
                        return

                    default:
                        // iOS hides the copy from the app here, so have something it does show the copy to save it.
                        self.saveFromBackground(date: date)
                        return
                    }

                    guard self.claim(changeCount: changeCount) else { return }

                    if UserDefaults.shared.usesPasteboardDaemonReader && PasteboardDaemonReader.isAvailable()
                    {
                        self.savePasteboardUsingDaemonReader()
                    }
                    else
                    {
                        self.savePasteboardUsingUIPasteboard()
                    }
                }
            }
        }
    }

    #if DEBUG
    func logDaemonComparison(snapshots: [[String: Data]]?, error: Error?)
    {
        let daemonTypes = snapshots?.map { $0.keys.sorted() } ?? []
        let pasteboard = UIPasteboard.general

        NSLog("Pasteboard daemon read: %@ types: %@", error.map { "error: \($0)" } ?? "success", daemonTypes.description)
        NSLog("UIPasteboard comparison: changeCount: %ld types: %@ hasStrings: %@ hasImages: %@ hasURLs: %@ applicationState: %ld",
              pasteboard.changeCount,
              pasteboard.types.description,
              String(pasteboard.hasStrings),
              String(pasteboard.hasImages),
              String(pasteboard.hasURLs),
              UIApplication.shared.applicationState.rawValue)
    }
    #endif

    /// Saves a copy the app can't read itself, in the way the person chose.
    func saveFromBackground(date: Date)
    {
        let method = UserDefaults.shared.backgroundSavingMethod
        guard method != .off else { return CaptureLedger.shared.record(.skipped, note: "background saving off") }

        CopyNotifier.shared.post(for: date)

        // Without notifications the automation never starts, so the extension is all that's left to try.
        guard method == .automatic else { return }
        UNUserNotificationCenter.current().getNotificationSettings { (settings) in
            guard settings.authorizationStatus != .authorized else { return }
            DispatchQueue.main.async { self.captureUsingExtension() }
        }
    }

    /// Has the capture extension save the copy, and falls back to the widget if that doesn't work.
    func captureUsingExtension()
    {
        CaptureExtensionClient.capture { (error) in
            guard let error else { return Diagnostics.shared.log("The capture extension handled the pasteboard.") }

            Diagnostics.shared.log("The capture extension failed, asking the widget: \(error)")
            self.presentWidgetTrigger()
        }
    }

    /// Asks the system to start the widget extension, which tries to read the pasteboard and save it.
    ///
    /// On an iPhone running iOS 27.4 that read is refused too. The system throttles how often it will start
    /// a widget, so the request is made again until the store shows the copy was saved.
    func presentWidgetTrigger()
    {
        let changeCount = UIPasteboard.general.changeCount

        // If a trigger is already in flight and a newer copy arrives, keep the same
        // loop but aim it at the newest change count and give it a fresh deadline.
        // The widget always reads whatever is current, so the newest copy is the one
        // that gets saved; this just stops an early give-up from dropping it.
        guard !self.isTriggerRunning else {
            Diagnostics.shared.log("Widget trigger already running; coalescing to changeCount=\(changeCount).")
            if changeCount != self.triggerChangeCount
            {
                self.triggerChangeCount = changeCount
                self.triggerAttempts = 0
                self.triggerStartDate = Date()
            }
            return
        }

        self.isTriggerRunning = true
        self.triggerAttempts = 0
        self.triggerStartDate = Date()
        self.triggerChangeCount = changeCount

        self.askWidgetToCapture()
    }

    private func askWidgetToCapture()
    {
        WidgetCenter.shared.reloadTimelines(ofKind: "ClipboardReader")

        Diagnostics.shared.log("Asked the widget to capture the pasteboard; attempt=\(self.triggerAttempts + 1)")
        CaptureLedger.shared.record(.reloadRequested, changeCount: self.triggerChangeCount, attempt: self.triggerAttempts + 1)

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.widgetCheckDelay) {
            guard self.isTriggerRunning, let startDate = self.triggerStartDate else { return }

            // The widget reads whatever is current and marks its change count, so go by that. "Any
            // clipping saved since we started" can be an older copy, so it only stands in for a
            // copy with no count.
            let changeCount = UIPasteboard.general.changeCount
            self.triggerChangeCount = changeCount
            let isHandled = changeCount != 0 && !UserDefaults.shared.needsCapture(changeCount: changeCount)

            DatabaseManager.shared.hasItemSaved(after: startDate) { (wasSaved) in
                DispatchQueue.main.async {
                    guard self.isTriggerRunning else { return }

                    guard !(isHandled || (changeCount == 0 && wasSaved)) else {
                        Diagnostics.shared.log("The widget saved the pasteboard.")
                        self.isTriggerRunning = false
                        return
                    }

                    guard self.triggerAttempts < Self.widgetMaximumAttempts else {
                        Diagnostics.shared.log("The widget never saved the pasteboard.")
                        CaptureLedger.shared.record(.missed, changeCount: self.triggerChangeCount, attempt: self.triggerAttempts + 1)
                        self.isTriggerRunning = false
                        return
                    }

                    self.triggerAttempts += 1
                    self.askWidgetToCapture()
                }
            }
        }
    }
}

private extension PasteboardMonitor
{
    func didChangePasteboard()
    {
        // First, so the notification goes even if loading the change fails.
        if let date = UserDefaults.shared.lastBackgroundReadDate
        {
            CopyNotifier.shared.settle(readAt: date)
        }

        DatabaseManager.shared.refresh()
    }
}
