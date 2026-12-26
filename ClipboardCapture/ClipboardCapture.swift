//
//  ClipboardCapture.swift
//  ClipboardCapture
//
//  Reads the pasteboard while the app is in the background.
//
//  iOS withholds the general pasteboard from a backgrounded app but not from an app extension.
//  The app starts this one itself for each copy it hears, so unlike a widget reload it isn't
//  rationed by the system, and no notification is involved. Its activation rule never matches,
//  so it doesn't show up in the share sheet.
//

import CoreLocation
import Foundation

import ClipboardKit

@objc(ClipboardCapture)
final class ClipboardCapture: NSObject, NSExtensionRequestHandling
{
    func beginRequest(with context: NSExtensionContext)
    {
        var location: CLLocation?
        if let userInfo = (context.inputItems.first as? NSExtensionItem)?.userInfo,
           let latitude = userInfo["latitude"] as? Double,
           let longitude = userInfo["longitude"] as? Double
        {
            location = CLLocation(latitude: latitude, longitude: longitude)
        }

        PasteboardCapturer.shared.capture(location: location) {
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
