//
//  SearchToken.swift
//  Clipboard
//
//  Parts of a search that aren't words: a type, a category or how recent a clipping is.
//

import UIKit

import ClipboardKit

enum SearchToken: Hashable
{
    case type(ContentFilter)
    case category(SmartCategory)
    case days(Int)

    static let dates: [SearchToken] = [.days(1), .days(7), .days(30)]

    static var all: [SearchToken] {
        let categories = UserDefaults.shared.usesSmartCategories ? SmartCategory.allCases.map(SearchToken.category) : []
        return self.dates + ContentFilter.allCases.filter { $0 != .all }.map(SearchToken.type) + categories
    }

    var title: String {
        switch self
        {
        case .type(let filter): return filter.title
        case .category(let category): return category.title
        case .days(1): return NSLocalizedString("Last Day", comment: "")
        case .days(7): return NSLocalizedString("Last Week", comment: "")
        case .days: return NSLocalizedString("Last Month", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .type(let filter): return filter.symbolName
        case .category(let category): return category.symbolName
        case .days: return "calendar"
        }
    }

    /// Two types or two dates can't both hold, so a new one takes the place of the old.
    func replaces(_ token: SearchToken) -> Bool
    {
        switch (self, token)
        {
        case (.type, .type), (.category, .category), (.days, .days): return true
        default: return false
        }
    }

    func matches(_ item: PasteboardItem, kind: ClippingKind) -> Bool
    {
        switch self
        {
        case .type(let filter): return filter.matches(kind)
        case .category(let category): return item.category == category
        case .days(let days): return item.date >= Date(timeIntervalSinceNow: -Double(days) * 24 * 60 * 60)
        }
    }

    /// Dates before anything is typed, then whatever starts with the last word.
    static func suggestions(for text: String, excluding tokens: [SearchToken]) -> [SearchToken]
    {
        guard !text.isEmpty else { return tokens.isEmpty ? self.dates : [] }

        let word = text.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard word.count >= 2 else { return [] }
        return self.all.filter { (token) in
            !tokens.contains(token) && token.title.split(separator: " ").contains { $0.range(of: word, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
        }.prefix(3).map { $0 }
    }

    /// The text without the word that became a token.
    static func removingLastWord(from text: String) -> String
    {
        text.split(separator: " ", omittingEmptySubsequences: false).dropLast().joined(separator: " ")
    }
}
