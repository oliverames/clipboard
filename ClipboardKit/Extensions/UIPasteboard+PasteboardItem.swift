//
//  UIPasteboard+PasteboardItem.swift
//  ClipboardKit
//
//  Created by Riley Testut on 5/26/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import UIKit

public extension UIPasteboard
{
    /// Has iOS ask for permission to paste if it needs to, then calls the completion handler on the main queue.
    ///
    /// Item providers, which is how clippings are read, are refused without an alert when permission is set to
    /// Ask. Only a direct read shows it. The read waits for the person's answer, so it stays off the main thread.
    func requestReadAccess(completionHandler: @escaping () -> Void)
    {
        // Reading a color crashed as of iOS 12.3, and colors aren't saved anyway.
        guard !self.hasColors, let type = self.types.first else { return completionHandler() }

        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.data(forPasteboardType: type)
            DispatchQueue.main.async(execute: completionHandler)
        }
    }

    func copy(_ pasteboardItem: PasteboardItem)
    {
        var representations = pasteboardItem.representations.reduce(into: [:]) { $0[$1.uti] = $1.pasteboardValue }
        representations[UTI.clipping] = [:]
        
        self.setItems([representations], options: [:])
    }
}
