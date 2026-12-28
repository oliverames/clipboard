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

    func copy(_ pasteboardItem: PasteboardItem, asPlainText: Bool = UserDefaults.shared.copiesPlainText) { self.copy([pasteboardItem], asPlainText: asPlainText) }

    /// Copies everything in the clippings, one after another, in every format they have.
    ///
    /// - Parameter asPlainText: Whether text leaves its formatting behind. Links, images and documents stay what they are.
    func copy(_ pasteboardItems: [PasteboardItem], asPlainText: Bool = UserDefaults.shared.copiesPlainText)
    {
        defer { pasteboardItems.forEach { DatabaseManager.shared.deleteAfterCopying($0) } }

        guard pasteboardItems.contains(where: { $0.representations.contains { $0.type == .document } }) else
        {
            return self.setItems(pasteboardItems.flatMap(\.representationsByItem).map { (representations) in
                if asPlainText, let item = representations.plainTextItem { return item }

                var item = representations.reduce(into: [:]) { $0[$1.uti] = $1.pasteboardValue }
                item[UTI.clipping] = [:]
                return item
            }, options: [:])
        }

        // Only an item provider can carry a file name.
        self.itemProviders = pasteboardItems.flatMap { $0.itemProviders(asPlainText: asPlainText) }
    }
}

public extension PasteboardItem
{
    /// The formats of each thing that was copied, in order.
    var representationsByItem: [[PasteboardItemRepresentation]] {
        Dictionary(grouping: self.representations, by: \.itemIndex).sorted { $0.key < $1.key }.map(\.value)
    }

    /// The clipping in every format it has, with one provider for each thing that was copied.
    /// `onLoad` is called on any thread, each time something reads one of the formats.
    func itemProviders(asPlainText: Bool = false, onLoad: (@Sendable () -> Void)? = nil) -> [NSItemProvider]
    {
        return self.representationsByItem.map { (representations) in
            let itemProvider = NSItemProvider()
            itemProvider.suggestedName = representations.lazy.compactMap(\.name).first

            let plainText = asPlainText ? representations.plainText : nil
            if let plainText
            {
                itemProvider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { $0(Data(plainText.utf8), nil); onLoad?(); return nil }
            }

            for representation in representations where plainText == nil || representation.type == .url
            {
                guard let data = representation.itemProviderData else { continue }
                itemProvider.registerDataRepresentation(forTypeIdentifier: representation.uti, visibility: .all) { $0(data, nil); onLoad?(); return nil }
            }
            itemProvider.registerDataRepresentation(forTypeIdentifier: UTI.clipping, visibility: .all) { $0(Data(), nil); return nil }
            return itemProvider
        }
    }
}

private extension Array where Element == PasteboardItemRepresentation
{
    /// Text without its formatting. Nil if it isn't text, or has a picture.
    var plainText: String? {
        guard !self.contains(where: \.type.isFile) else { return nil }
        return (self.first { $0.type == .text } ?? self.first { $0.type == .attributedText })?.stringValue
    }

    /// The plain text, along with its link if it has one.
    var plainTextItem: [String: Any]? {
        guard let text = self.plainText else { return nil }

        var item: [String: Any] = [UTType.utf8PlainText.identifier: text, UTI.clipping: [:]]
        if let link = self.first(where: { $0.type == .url }) { item[link.uti] = link.pasteboardValue }
        return item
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
