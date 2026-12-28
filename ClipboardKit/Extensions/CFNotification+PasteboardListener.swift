//
//  CFNotification+PasteboardListener.swift
//  ClipboardKit
//
//  Created by Riley Testut on 6/13/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import CoreFoundation

public extension CFNotificationName
{
    static let didChangePasteboard: CFNotificationName = CFNotificationName("com.rileytestut.Clip.DidChangePasteboard" as CFString)
    
    static let ignoreNextPasteboardChange: CFNotificationName = CFNotificationName("com.rileytestut.Clip.IgnoreNextPasteboardChange" as CFString)

    /// Posted when a Shortcuts action or the widget pauses or resumes saving, so the app can show it.
    static let didChangeSavingPause: CFNotificationName = CFNotificationName("com.oliverames.clipboard.DidChangeSavingPause" as CFString)
}
