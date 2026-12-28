//
//  PasteboardItem+CopyAs.swift
//  Clipboard
//

import UIKit
import SwiftUI

import ClipboardKit

extension ClippingTransform
{
    /// Transforms are grouped in menus by what they do.
    enum Group: CaseIterable
    {
        case contents
        case letterCase
        case format
        case encoding
        case lines

        var title: String {
            switch self
            {
            case .letterCase: return NSLocalizedString("Case", comment: "")
            case .format: return NSLocalizedString("Format", comment: "")
            case .encoding: return NSLocalizedString("Encode and Decode", comment: "")
            case .lines: return NSLocalizedString("Clean Up", comment: "")
            case .contents: return NSLocalizedString("Links and Contacts", comment: "")
            }
        }
    }

    var group: Group {
        switch self
        {
        case .uppercase, .lowercase, .titleCase, .camelCase, .snakeCase, .kebabCase: return .letterCase
        case .prettyJSON, .minifiedJSON, .stripMarkdown, .stripHTML, .markdownQuote, .markdownToHTML, .fillPlaceholders: return .format
        case .urlEncode, .urlDecode, .base64Encode, .base64Decode, .unixTimeToDate, .dateToUnixTime, .decodeJWT, .sha256, .jsonEscape: return .encoding
        case .trimWhitespace, .singleLine, .smartPunctuation, .sortLines, .removeDuplicateLines: return .lines
        case .cleanLinks, .extractLinks, .extractEmails, .extractPhoneNumbers: return .contents
        }
    }

    var symbolName: String {
        switch self
        {
        case .uppercase: return "textformat.size.larger"
        case .lowercase: return "textformat.size.smaller"
        case .titleCase: return "textformat"
        case .camelCase, .snakeCase, .kebabCase: return "character.cursor.ibeam"
        case .prettyJSON: return "curlybraces"
        case .minifiedJSON: return "arrow.down.right.and.arrow.up.left"
        case .stripMarkdown: return "number"
        case .urlEncode, .urlDecode: return "link"
        case .base64Encode, .base64Decode: return "lock.doc"
        case .trimWhitespace: return "scissors"
        case .sortLines: return "arrow.up.arrow.down"
        case .removeDuplicateLines: return "line.3.horizontal.decrease"
        case .cleanLinks: return "eraser"
        case .extractLinks: return "link"
        case .extractEmails: return "envelope"
        case .extractPhoneNumbers: return "phone"
        case .unixTimeToDate, .dateToUnixTime: return "clock"
        case .decodeJWT: return "key.horizontal"
        case .sha256: return "number"
        case .fillPlaceholders: return "curlybraces.square"
        case .singleLine: return "arrow.right.to.line"
        case .smartPunctuation: return "quote.opening"
        case .jsonEscape: return "curlybraces"
        case .stripHTML: return "chevron.left.forwardslash.chevron.right"
        case .markdownQuote: return "text.quote"
        case .markdownToHTML: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

private extension ClippingTransform
{
    /// Whether it needs the whole text, because the start gives another result or none. The start of valid JSON isn't valid.
    var needsWholeText: Bool {
        switch self
        {
        case .prettyJSON, .minifiedJSON, .urlDecode, .base64Decode, .sha256: return true
        default: return self.isHiddenWhenUnavailable
        }
    }

    /// Whether it only suits a few clippings, so the menu leaves it out of the rest.
    var isHiddenWhenUnavailable: Bool {
        switch self
        {
        case .cleanLinks, .extractLinks, .extractEmails, .extractPhoneNumbers, .unixTimeToDate, .dateToUnixTime, .decodeJWT, .fillPlaceholders, .stripHTML, .markdownToHTML: return true
        default: return false
        }
    }

    /// The start of the result, or nil if the transform can't apply to the text.
    func preview(of text: String) -> String?
    {
        // A preview shouldn't read the clipboard, which can make iOS ask about pasting.
        let previewText = (self == .fillPlaceholders) ? text.replacing(#/\{\{\s*clipboard\s*\}\}/#.ignoresCase(), with: "…") : text
        guard let result = self.apply(to: self.needsWholeText ? previewText : String(text.prefix(2_000))) ?? (previewText != text ? previewText : nil) else { return nil }

        // A link on its own has nothing to extract.
        if self.group == .contents, result == text.trimmingCharacters(in: .whitespacesAndNewlines) { return nil }

        let line = result.split(maxSplits: 1, whereSeparator: \.isNewline).first.map(String.init) ?? result
        return String(line.prefix(40))
    }
}

extension PasteboardItem
{
    /// A "Copy As" menu that copies the clipping's text after a transformation. Each action previews its result,
    /// and common transformations that can't apply to the text stay visible but disabled.
    @MainActor func makeCopyAsMenu(onCopy: (() -> Void)? = nil) -> UIMenu?
    {
        switch self.preferredRepresentation?.type
        {
        case .text, .attributedText, .url: break
        case .image, .document, .other, nil: return nil
        }

        // The previews are only worked out when the menu opens, and off the main thread.
        let actions = UIDeferredMenuElement.uncached { [weak self] (completionHandler) in
            guard let self, let text = self.contentText else { return completionHandler([]) }
            let formattedText = text.utf8.count <= 500_000 ? self.representations.first { $0.type == .attributedText }?.attributedStringValue : nil

            // Code has marks and indents that only look like Markdown.
            let isCode = if case .code = ClippingKind(self) { true } else { false }

            DispatchQueue.global(qos: .userInitiated).async {
                let document = isCode ? nil : MarkdownDocument(text).flatMap { $0.isFormatted ? $0 : nil }
                let markdown = formattedText?.markdown
                let previews = Dictionary(uniqueKeysWithValues: ClippingTransform.allCases.map { ($0, $0 == .markdownToHTML && document == nil ? nil : $0.preview(of: text)) })
                DispatchQueue.main.async {
                    let formatActions = self.makeFormatActions(for: text, markdown: markdown, onCopy: onCopy)
                    completionHandler(Self.makeRichTextAction(for: document, onCopy: onCopy) + formatActions + Self.makeCustomFilterMenu(for: text, onCopy: onCopy) + Self.makeWritingToolsMenu(for: text) + Self.makeTransformMenus(for: text, previews: previews, onCopy: onCopy))
                }
            }
        }

        return UIMenu(title: NSLocalizedString("Copy As", comment: ""), image: UIImage(systemName: "wand.and.sparkles"), children: [actions])
    }

    @MainActor private static func makeRichTextAction(for document: MarkdownDocument?, onCopy: (() -> Void)?) -> [UIMenuElement]
    {
        guard let document else { return [] }
        return [UIAction(title: NSLocalizedString("Rich Text", comment: ""), subtitle: NSLocalizedString("From Markdown", comment: ""), image: UIImage(systemName: "textformat")) { _ in
            UIPasteboard.general.copyResult(document)
            onCopy?()
        }]
    }

    /// Copies that depend on what the clipping is, not only on its text.
    @MainActor private func makeFormatActions(for text: String, markdown: String?, onCopy: (() -> Void)?) -> [UIMenuElement]
    {
        func action(_ title: String, _ symbolName: String, _ result: String) -> UIAction
        {
            UIAction(title: title, subtitle: String(result.prefix(40)), image: UIImage(systemName: symbolName)) { _ in
                UIPasteboard.general.copyResult(result)
                onCopy?()
            }
        }

        var actions = [UIAction]()

        if self.representations.contains(where: { $0.type == .attributedText })
        {
            if UserDefaults.shared.copiesPlainText
            {
                actions.append(UIAction(title: NSLocalizedString("With Formatting", comment: ""), image: UIImage(systemName: "textformat")) { _ in
                    UIPasteboard.general.copy(self, asPlainText: false)
                    onCopy?()
                })
            }
            else { actions.append(action(NSLocalizedString("Plain Text", comment: ""), "text.alignleft", text)) }

            if let markdown, !markdown.isEmpty
            {
                actions.append(action(NSLocalizedString("Markdown", comment: ""), "number", markdown))
            }
        }

        if let color = self.color
        {
            actions += color.notations.map { action($0.title, "paintpalette", $0.text) }
        }

        if let link = self.linkURL
        {
            // Brackets would end the title early, and parentheses the address.
            let title = (LinkPreviewStore.shared.preview(for: link)?.title ?? link.host() ?? link.absoluteString)
                .replacing(#/[\[\]\\]/#) { "\\" + $0.output }
            let address = link.absoluteString.replacing("(", with: "%28").replacing(")", with: "%29")
            actions.append(action(NSLocalizedString("Markdown Link", comment: ""), "link.badge.plus", "[\(title)](\(address))"))
        }

        return actions.isEmpty ? [] : [UIMenu(options: .displayInline, children: actions)]
    }

    @MainActor private static func makeCustomFilterMenu(for text: String, onCopy: (() -> Void)?) -> [UIMenuElement]
    {
        let actions = CustomFilter.saved.map { (filter) in
            UIAction(title: filter.name, image: UIImage(systemName: "camera.filters")) { _ in
                guard let result = filter.apply(to: text) else { return Haptics.warning() }
                UIPasteboard.general.copyResult(result)
                onCopy?()
            }
        }
        return actions.isEmpty ? [] : [UIMenu(title: NSLocalizedString("My Filters", comment: ""), options: .displayInline, children: actions)]
    }

    /// Left out where Apple Intelligence is off or the text is too long, rather than shown and refused.
    @MainActor private static func makeWritingToolsMenu(for text: String) -> [UIMenuElement]
    {
        guard WritingTool.isAvailable, text.count <= WritingTool.maximumLength, text.split(maxSplits: 8, whereSeparator: \.isWhitespace).count > 8 else { return [] }

        let actions = WritingTool.allCases.map { (tool) in
            UIAction(title: tool.title, image: UIImage(systemName: tool.symbolName)) { _ in
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                var presenter = scenes.first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
                while let presented = presenter?.presentedViewController { presenter = presented }
                presenter?.present(UIHostingController(rootView: WritingToolsView(tool: tool, text: text)), animated: true)
            }
        }
        return [UIMenu(title: NSLocalizedString("Apple Intelligence", comment: ""), options: .displayInline, children: actions)]
    }

    private static func makeTransformMenus(for text: String, previews: [ClippingTransform: String?], onCopy: (() -> Void)?) -> [UIMenuElement]
    {
        ClippingTransform.Group.allCases.compactMap { (group) in
            let actions = ClippingTransform.allCases.filter { $0.group == group }.compactMap { (transform) -> UIAction? in
                let preview = previews[transform] ?? nil
                if preview == nil, transform.isHiddenWhenUnavailable { return nil }

                return UIAction(title: transform.title, subtitle: preview, image: UIImage(systemName: transform.symbolName), attributes: preview == nil ? .disabled : []) { _ in
                    guard let result = transform.apply(to: text) else { return }

                    UIPasteboard.general.copyResult(result)
                    onCopy?()
                }
            }

            return actions.isEmpty ? nil : UIMenu(title: group.title, options: .displayInline, children: actions)
        }
    }
}
