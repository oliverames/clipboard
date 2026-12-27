//
//  UTI.swift
//  ClipboardKit
//
//  Created by Riley Testut on 6/14/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation

public struct UTI
{
    public static let clipping = "com.oliverames.clipboard.Clipping"

    /// Where a snapshot keeps a copied document's file name. PasteboardDaemonReader.m writes it, and it's never put on the pasteboard.
    public static let suggestedName = "com.oliverames.clipboard.SuggestedName"
}
