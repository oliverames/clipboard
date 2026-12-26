//
//  ClipboardCapture.swift
//  ClipboardCapture
//
//  Tries to save a copy the app heard in the background but couldn't read.
//
//  The app starts this extension itself, with no notification, when notifications are off. On an iPhone running
//  iOS 27.4 the read is refused, though the simulator allows it, so CopyNotifier is the main route. Its activation
//  rule never matches, so it doesn't show up in the share sheet.
//

import Foundation

import ClipboardKit

@objc(ClipboardCapture)
final class ClipboardCapture: NSObject, NSExtensionRequestHandling
{
    func beginRequest(with context: NSExtensionContext)
    {
        PasteboardCapturer.shared.capture(for: .captureExtension) {
            if PasteboardCapturer.shared.didFailToRead
            {
                context.cancelRequest(withError: PasteboardError.noItem)
            }
            else
            {
                context.completeRequest(returningItems: nil)
            }
        }
    }
}
