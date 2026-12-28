//
//  ClippingKind.swift
//  ClipboardKit
//
//  How a clipping presents itself: its kind, name, symbol, and accent color. The app,
//  the keyboard, and the map all draw clippings the same way from this one description.
//

import UIKit
import SwiftUI

public enum ClippingKind: Equatable
{
    case text
    case richText
    case image
    case link
    case document
    case color
    case code(CodeLanguage)

    /// Goes up when kinds are worked out differently, so that stored ones are worked out again.
    static let storedPrefix = "2:"

    var storedName: String {
        let name: String
        switch self
        {
        case .text: name = "text"
        case .richText: name = "richText"
        case .image: name = "image"
        case .link: name = "link"
        case .document: name = "document"
        case .color: name = "color"
        case .code(let language): name = "code." + language.rawValue
        }
        return Self.storedPrefix + name
    }

    /// The kind saved with a clipping, or nil if it hasn't been worked out yet.
    public init?(stored storedName: String?)
    {
        guard let storedName, storedName.hasPrefix(Self.storedPrefix) else { return nil }

        switch storedName.dropFirst(Self.storedPrefix.count)
        {
        case "text": self = .text
        case "richText": self = .richText
        case "image": self = .image
        case "link": self = .link
        case "document": self = .document
        case "color": self = .color
        case let name where name.hasPrefix("code."):
            guard let language = CodeLanguage(rawValue: String(name.dropFirst("code.".count))) else { return nil }
            self = .code(language)
        default: return nil
        }
    }

    /// - Parameter detectsCode: Finding code takes a while, so pass false where a guess will do until the kind is stored.
    public init(_ item: PasteboardItem, detectsCode: Bool = true)
    {
        if let kind = ClippingKind(stored: item.kindName)
        {
            self = kind
            return
        }

        if item.linkURL != nil
        {
            self = .link
            return
        }

        switch item.preferredRepresentation?.type
        {
        case .image?: self = .image
        case .document?: self = .document
        case .url? where item.combinedText != nil: self = .text
        case .url?: self = .link
        case .attributedText?, .text?:
            if item.color != nil
            {
                self = .color
                return
            }

            // Detection only needs the start of a clipping, and long clippings shouldn't stall scrolling.
            if detectsCode, let text = item.contentText, let language = CodeDetector.detect(String(text.prefix(4_000)))
            {
                self = .code(language)
            }
            else
            {
                self = (item.preferredRepresentation?.type == .attributedText) ? .richText : .text
            }
        case .other?, nil: self = .text
        }
    }

    /// A short name for the kind, such as "Text", "Link", or a code language like "Swift".
    public var title: String {
        switch self
        {
        case .text: return NSLocalizedString("Text", comment: "")
        case .richText: return NSLocalizedString("Rich Text", comment: "")
        case .image: return NSLocalizedString("Image", comment: "")
        case .link: return NSLocalizedString("Link", comment: "")
        case .document: return NSLocalizedString("Document", comment: "")
        case .color: return NSLocalizedString("Color", comment: "")
        case .code(let language): return language.displayName
        }
    }

    public var symbolName: String {
        switch self
        {
        case .text: return "text.alignleft"
        case .richText: return "textformat"
        case .image: return "photo"
        case .link: return "link"
        case .document: return "doc"
        case .color: return "paintpalette"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// The accent that tells kinds apart at a glance. System colors adapt to dark mode and Increase Contrast.
    public var tintColor: UIColor {
        switch self
        {
        case .text: return .systemGray
        case .richText: return .systemOrange
        case .image: return .systemPink
        case .link: return .systemBlue
        case .document: return .systemTeal
        case .color: return .systemPurple
        case .code: return .systemIndigo
        }
    }

    public var color: Color { Color(uiColor: self.tintColor) }

    public var isCode: Bool {
        if case .code = self { return true }
        return false
    }
}

public extension PasteboardItem
{
    private static let relativeDateFormatter = RelativeDateTimeFormatter()

    /// What text is about, which tells it apart better than being text does. Nil for other kinds, or with categories turned off.
    func shownCategory(as kind: ClippingKind) -> SmartCategory?
    {
        return (kind == .text || kind == .richText) && UserDefaults.shared.usesSmartCategories ? self.category : nil
    }

    /// A spoken summary for VoiceOver: kind, content, age, and state, in that order.
    func accessibilityDescription(kind: ClippingKind, title: String?) -> String
    {
        var parts = [kind.title]

        if let title, !title.isEmpty
        {
            parts.append(String(title.prefix(200)))
        }

        let age = Self.relativeDateFormatter.localizedString(for: self.date, relativeTo: Date())
        parts.append(age)

        if self.isPinned { parts.append(NSLocalizedString("Pinned", comment: "")) }
        if self.isFavorite { parts.append(NSLocalizedString("Favorite", comment: "")) }

        return parts.joined(separator: ", ")
    }
}
