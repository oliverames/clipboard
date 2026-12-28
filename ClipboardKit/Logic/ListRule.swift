//
//  ListRule.swift
//  ClipboardKit
//
//  What a smart list looks for. A clipping has to meet every part that's set.
//

import Foundation

public struct ListRule: Codable, Equatable
{
    public enum Kind: String, Codable, CaseIterable
    {
        case text, richText, image, link, code, color, document

        /// Every language counts as code.
        func matches(_ kind: ClippingKind) -> Bool
        {
            switch (self, kind)
            {
            case (.text, .text), (.richText, .richText), (.image, .image), (.link, .link), (.code, .code), (.color, .color), (.document, .document): return true
            default: return false
            }
        }
    }

    public var kind: Kind?
    public var category: SmartCategory?
    public var text = ""

    /// Only clippings this recent.
    public var days: Int?

    public init() {}

    /// Whether it would take in everything.
    public var isEmpty: Bool { self == ListRule() }

    public func matches(_ item: PasteboardItem) -> Bool
    {
        if let kind = self.kind, !kind.matches(ClippingKind(item, detectsCode: false)) { return false }
        if let category = self.category, item.category != category { return false }
        if let days = self.days, item.date < Date(timeIntervalSinceNow: -Double(days) * 24 * 60 * 60) { return false }

        // Last, because it reads the clipping's text.
        guard !self.text.isEmpty else { return true }
        return [item.customTitle, item.note, item.searchableText, item.linkURL?.absoluteString, item.recognizedText].contains { $0?.localizedStandardContains(self.text) == true }
    }
}
