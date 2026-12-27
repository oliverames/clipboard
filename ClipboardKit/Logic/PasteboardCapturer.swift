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

    private var route = SavingRoute.captureExtension
    private var isCapturing = false
    private var captureCount = 0
    private var completionHandlers = [(Error?) -> Void]()

    private init()
    {
    }

    /// Saves the current copy, then calls the completion handler. It gets an error if there was a copy that should have
    /// been saved and wasn't, and nil if the copy was saved, was saved before or is one to skip.
    public func capture(for route: SavingRoute, completionHandler: @escaping (Error?) -> Void)
    {
        DispatchQueue.main.async {
            self.completionHandlers.append(completionHandler)

            // Requests can come in quick succession, such as for two widget sizes or two copies.
            guard !self.isCapturing else { return }
            self.isCapturing = true
            self.route = route
            self.captureCount += 1

            let capture = self.captureCount
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) {
                self.finish(capture, error: PasteboardError.timedOut)
            }

            UserDefaults.shared.registerAppDefaults()
            self.captureCurrentCopy(capture)
        }
    }
}

private extension PasteboardCapturer
{
    /// Does nothing if this capture is over, as a timeout or a slow read can still arrive while a later one runs.
    func finish(_ capture: Int, error: Error? = nil)
    {
        guard self.isCapturing, capture == self.captureCount else { return }
        self.isCapturing = false

        let completionHandlers = self.completionHandlers
        self.completionHandlers.removeAll()
        completionHandlers.forEach { $0(error) }
    }

    func captureCurrentCopy(_ capture: Int)
    {
        guard UserDefaults.shared.allowsSaving(by: self.route) else { return self.finish(capture) }

        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount

        CaptureLedger.shared.record(CaptureSource.current == .widget ? .widgetRan : .extensionRan, changeCount: changeCount)

        // Asking for the items themselves would load every type of every item, and a
        // large image that way is more than an extension's memory limit allows.
        guard pasteboard.numberOfItems > 0 else
        {
            // The system reports a pasteboard it won't share as empty with a change count of 0,
            // so that isn't the same as having nothing to save.
            if changeCount == 0
            {
                CaptureLedger.shared.record(.readRefused, changeCount: changeCount)
                return self.finish(capture, error: PasteboardError.noItem)
            }
            return self.finish(capture)
        }

        // Idempotent by change count: if this copy was already saved (by another
        // extension, or by the app itself), don't read or write it again.
        guard UserDefaults.shared.needsCapture(changeCount: changeCount) else
        {
            CaptureLedger.shared.record(.duplicate, changeCount: changeCount, note: "change count already handled")
            return self.finish(capture)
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
                case .failure(let error):
                    NSLog("Capture: Failed to prepare the database.")
                    CaptureLedger.shared.record(.storeUnavailable, changeCount: changeCount)
                    self.finish(capture, error: error)

                case .success:
                    // The extension and the widget can run long after the copy was made.
                    DatabaseManager.shared.savePasteboard(isNewCopy: self.route == .notification) { (result) in
                        CaptureLedger.shared.recordSave(result, changeCount: changeCount)

                        switch result
                        {
                        // Another copy can arrive while this one is being saved. It has no run of its own if
                        // its request was folded into this one, so save it now.
                        case .success where UIPasteboard.general.changeCount != changeCount: self.captureCurrentCopy(capture)
                        case .success: self.finish(capture)
                        case .failure(let error as PasteboardError) where error.isSkippedCopy: self.finish(capture)
                        case .failure(let error): self.finish(capture, error: error)
                        }
                    }
                }
            }
        }
    }
}
