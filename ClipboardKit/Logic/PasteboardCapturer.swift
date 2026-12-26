//
//  PasteboardCapturer.swift
//  ClipboardKit
//
//  Saves the current copy from an extension's process. On an iPhone, iOS refuses that read while
//  another app is in front, and the refusal is recorded so the caller can tell.
//

import UIKit

/// Reads the pasteboard and stores it. Its state is only touched on the main queue.
public final class PasteboardCapturer
{
    public static let shared = PasteboardCapturer()

    /// The system stops an extension that takes too long, so a stuck read gives up before that.
    private static let timeout: TimeInterval = 10

    /// Whether the last capture found a copy it couldn't read.
    public private(set) var didFailToRead = false

    private var route = SavingRoute.captureExtension
    private var isCapturing = false
    private var completionHandlers = [() -> Void]()

    private init()
    {
    }

    /// Saves the current copy, then calls the completion handler whether or not there was anything to save.
    public func capture(for route: SavingRoute, completionHandler: @escaping () -> Void)
    {
        DispatchQueue.main.async {
            self.completionHandlers.append(completionHandler)

            // Requests can come in quick succession, such as for two widget sizes or two copies.
            guard !self.isCapturing else { return }
            self.isCapturing = true
            self.route = route

            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) {
                self.callCompletionHandlers()
            }

            UserDefaults.shared.registerAppDefaults()
            self.captureCurrentCopy()
        }
    }
}

private extension PasteboardCapturer
{
    func callCompletionHandlers()
    {
        let completionHandlers = self.completionHandlers
        self.completionHandlers.removeAll()
        completionHandlers.forEach { $0() }
    }

    func finish()
    {
        self.isCapturing = false
        self.callCompletionHandlers()
    }

    func captureCurrentCopy()
    {
        guard UserDefaults.shared.allowsSaving(by: self.route) else
        {
            self.didFailToRead = false
            return self.finish()
        }

        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount

        CaptureLedger.shared.record(CaptureSource.current == .widget ? .widgetRan : .extensionRan, changeCount: changeCount)
        self.didFailToRead = false

        // Asking for the items themselves would load every type of every item, and a
        // large image that way is more than an extension's memory limit allows.
        guard pasteboard.numberOfItems > 0 else
        {
            // The system reports a pasteboard it won't share as empty with a change count of 0,
            // so that isn't the same as having nothing to save.
            if changeCount == 0
            {
                CaptureLedger.shared.record(.readRefused, changeCount: changeCount)
                self.didFailToRead = true
            }
            return self.finish()
        }

        // Idempotent by change count: if this copy was already saved (by another
        // extension, or by the app itself), don't read or write it again.
        guard UserDefaults.shared.needsCapture(changeCount: changeCount) else
        {
            CaptureLedger.shared.record(.duplicate, changeCount: changeCount, note: "change count already handled")
            return self.finish()
        }

        // The store loads asynchronously. A copy that arrives before it is ready
        // waits for it here rather than being dropped.
        if !DatabaseManager.shared.isStarted
        {
            CaptureLedger.shared.record(.storeWaited, changeCount: changeCount)
        }

        DatabaseManager.shared.prepare { (result) in
            DispatchQueue.main.async {
                switch result
                {
                case .failure:
                    NSLog("Capture: Failed to prepare the database.")
                    CaptureLedger.shared.record(.storeUnavailable, changeCount: changeCount)
                    self.didFailToRead = true
                    self.finish()

                case .success:
                    DatabaseManager.shared.savePasteboard { (result) in
                        CaptureLedger.shared.recordSave(result, changeCount: changeCount)
                        if case .failure(PasteboardError.noItem) = result { self.didFailToRead = true }

                        // Another copy can arrive while this one is being saved. It has no run of its own if
                        // its request was folded into this one, so save it now.
                        if case .success = result, UIPasteboard.general.changeCount != changeCount
                        {
                            self.captureCurrentCopy()
                        }
                        else
                        {
                            self.finish()
                        }
                    }
                }
            }
        }
    }
}
