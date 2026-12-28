//
//  UIPasteboard+PasteboardItem.swift
//  ClipboardKit
//
//  Created by Riley Testut on 5/26/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import UIKit
import UniformTypeIdentifiers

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

    /// Copies text that came from a clipping. The marker keeps it out of the history, now and the next time the app opens.
    func copyResult(_ text: String)
    {
        self.setItems([[UTType.utf8PlainText.identifier: text, UTI.clipping: [:]]])
    }

    /// Copies formatted text along with its plain text and HTML, so every app gets the best one it can take.
    func copyResult(_ document: MarkdownDocument)
    {
        let text = document.attributedString
        var item: [String: Any] = [UTType.utf8PlainText.identifier: text.string, UTType.html.identifier: Data("<meta charset=\"utf-8\">\(document.html)".utf8), UTI.clipping: [:]]
        item[UTType.rtf.identifier] = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        self.setItems([item])
    }

    func copy(_ pasteboardItem: PasteboardItem)
    {
        defer { DatabaseManager.shared.deleteAfterCopying(pasteboardItem) }

        let items = Dictionary(grouping: pasteboardItem.representations, by: \.itemIndex).sorted { $0.key < $1.key }.map(\.value)

        guard pasteboardItem.representations.contains(where: { $0.type == .document }) else
        {
            return self.setItems(items.map { (representations) in
                var item = representations.reduce(into: [:]) { $0[$1.uti] = $1.pasteboardValue }
                item[UTI.clipping] = [:]
                return item
            }, options: [:])
        }

        // Only an item provider can carry a file name.
        self.itemProviders = pasteboardItem.itemProviders()
    }
}

public extension PasteboardItem
{
    /// The clipping in every format it has, with one provider for each thing that was copied.
    /// `onLoad` is called on any thread, each time something reads one of the formats.
    func itemProviders(onLoad: (@Sendable () -> Void)? = nil) -> [NSItemProvider]
    {
        let items = Dictionary(grouping: self.representations, by: \.itemIndex).sorted { $0.key < $1.key }.map(\.value)

        return items.map { (representations) in
            let itemProvider = NSItemProvider()
            itemProvider.suggestedName = representations.lazy.compactMap(\.name).first

            for representation in representations
            {
                guard let data = representation.itemProviderData else { continue }
                itemProvider.registerDataRepresentation(forTypeIdentifier: representation.uti, visibility: .all) { $0(data, nil); onLoad?(); return nil }
            }
            itemProvider.registerDataRepresentation(forTypeIdentifier: UTI.clipping, visibility: .all) { $0(Data(), nil); return nil }
            return itemProvider
        }
    }
}

public extension PasteboardItemRepresentation
{
    /// Text and links aren't stored as data, and an item provider only takes data.
    var itemProviderData: Data? {
        switch self.type
        {
        case .text: return self.stringValue.map { Data($0.utf8) }
        case .url: return self.urlValue?.dataRepresentation
        case .attributedText, .image, .document, .other: return self.dataValue
        }
    }
}
