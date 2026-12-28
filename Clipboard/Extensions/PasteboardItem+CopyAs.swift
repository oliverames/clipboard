//
//  PasteboardItem+CopyAs.swift
//  Clipboard
//

import UIKit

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
        case .prettyJSON, .minifiedJSON, .stripMarkdown: return .format
        case .urlEncode, .urlDecode, .base64Encode, .base64Decode, .unixTimeToDate, .dateToUnixTime, .decodeJWT, .sha256: return .encoding
        case .trimWhitespace, .sortLines, .removeDuplicateLines: return .lines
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
        case .cleanLinks, .extractLinks, .extractEmails, .extractPhoneNumbers, .unixTimeToDate, .dateToUnixTime, .decodeJWT: return true
        default: return false
        }
    }

    /// The start of the result, or nil if the transform can't apply to the text.
    func preview(of text: String) -> String?
    {
        guard let result = self.apply(to: self.needsWholeText ? text : String(text.prefix(2_000))) else { return nil }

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
        case .image, .document, nil: return nil
        }

        // The previews are only worked out when the menu opens, and off the main thread.
        let actions = UIDeferredMenuElement.uncached { [weak self] (completionHandler) in
            guard let self, let text = self.contentText else { return completionHandler([]) }
            let formatActions = self.makeFormatActions(for: text, onCopy: onCopy)

            DispatchQueue.global(qos: .userInitiated).async {
                let previews = Dictionary(uniqueKeysWithValues: ClippingTransform.allCases.map { ($0, $0.preview(of: text)) })
                DispatchQueue.main.async { completionHandler(formatActions + Self.makeTransformMenus(for: text, previews: previews, onCopy: onCopy)) }
            }
        }

        return UIMenu(title: NSLocalizedString("Copy As", comment: ""), image: UIImage(systemName: "wand.and.sparkles"), children: [actions])
    }

    /// Copies that depend on what the clipping is, not only on its text.
    @MainActor private func makeFormatActions(for text: String, onCopy: (() -> Void)?) -> [UIMenuElement]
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
            actions.append(action(NSLocalizedString("Plain Text", comment: ""), "text.alignleft", text))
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
