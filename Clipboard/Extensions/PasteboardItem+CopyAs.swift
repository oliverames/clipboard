//
//  PasteboardItem+CopyAs.swift
//  Clipboard
//

import UIKit
import UniformTypeIdentifiers

import ClipboardKit

extension ClippingTransform
{
    /// Transforms are grouped in menus by what they do.
    enum Group: CaseIterable
    {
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
            }
        }
    }

    var group: Group {
        switch self
        {
        case .uppercase, .lowercase, .titleCase, .camelCase, .snakeCase, .kebabCase: return .letterCase
        case .prettyJSON, .minifiedJSON, .stripMarkdown: return .format
        case .urlEncode, .urlDecode, .base64Encode, .base64Decode: return .encoding
        case .trimWhitespace, .sortLines, .removeDuplicateLines: return .lines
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
        }
    }
}

private extension ClippingTransform
{
    /// Whether it can refuse some text. Only the whole text says whether it does: the start of valid JSON isn't valid.
    var canFail: Bool {
        switch self
        {
        case .prettyJSON, .minifiedJSON, .urlDecode, .base64Decode: return true
        default: return false
        }
    }

    /// The start of the result, or nil if the transform can't apply to the text.
    func preview(of text: String) -> String?
    {
        guard let result = self.apply(to: self.canFail ? text : String(text.prefix(2_000))) else { return nil }
        let line = result.split(maxSplits: 1, whereSeparator: \.isNewline).first.map(String.init) ?? result
        return String(line.prefix(40))
    }
}

extension PasteboardItem
{
    /// A "Copy As" menu that copies the clipping's text after a transformation. Each action previews its result,
    /// and transformations that can't apply to the text stay visible but disabled.
    func makeCopyAsMenu(onCopy: (() -> Void)? = nil) -> UIMenu?
    {
        switch self.preferredRepresentation?.type
        {
        case .text, .attributedText, .url: break
        case .image, .document, nil: return nil
        }

        // The previews are only worked out when the menu opens, and off the main thread.
        let actions = UIDeferredMenuElement.uncached { [weak self] (completionHandler) in
            guard let text = self?.contentText else { return completionHandler([]) }

            DispatchQueue.global(qos: .userInitiated).async {
                let previews = Dictionary(uniqueKeysWithValues: ClippingTransform.allCases.map { ($0, $0.preview(of: text)) })
                DispatchQueue.main.async { completionHandler(Self.makeTransformMenus(for: text, previews: previews, onCopy: onCopy)) }
            }
        }

        return UIMenu(title: NSLocalizedString("Copy As", comment: ""), image: UIImage(systemName: "wand.and.sparkles"), children: [actions])
    }

    private static func makeTransformMenus(for text: String, previews: [ClippingTransform: String?], onCopy: (() -> Void)?) -> [UIMenuElement]
    {
        ClippingTransform.Group.allCases.map { (group) in
            let actions = ClippingTransform.allCases.filter { $0.group == group }.map { (transform) in
                let preview = previews[transform] ?? nil

                return UIAction(title: transform.title, subtitle: preview, image: UIImage(systemName: transform.symbolName), attributes: preview == nil ? .disabled : []) { _ in
                    guard let result = transform.apply(to: text) else { return }

                    // The marker keeps the result out of the history, now and the next time the app opens.
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: result, UTI.clipping: [:]]])
                    onCopy?()
                }
            }

            return UIMenu(title: group.title, options: .displayInline, children: actions)
        }
    }
}
