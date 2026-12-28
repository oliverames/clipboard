//
//  SmartCategory.swift
//  ClipboardKit
//
//  What a clipping is about, as opposed to ClippingKind, which is the format it was copied in.
//

import Foundation
import SwiftUI

public enum SmartCategory: String, Codable, CaseIterable, Identifiable
{
    case contact
    case place
    case event
    case order
    case money
    case travel
    case food
    case reading
    case message
    case note
    case passcode

    public var id: String { self.rawValue }

    public var title: String {
        switch self
        {
        case .contact: return NSLocalizedString("Contacts", comment: "")
        case .place: return NSLocalizedString("Places", comment: "")
        case .event: return NSLocalizedString("Dates & Plans", comment: "")
        case .order: return NSLocalizedString("Orders", comment: "")
        case .money: return NSLocalizedString("Money", comment: "")
        case .travel: return NSLocalizedString("Travel", comment: "")
        case .food: return NSLocalizedString("Food", comment: "")
        case .reading: return NSLocalizedString("Reading", comment: "")
        case .message: return NSLocalizedString("Messages", comment: "")
        case .note: return NSLocalizedString("Notes & Ideas", comment: "")
        case .passcode: return NSLocalizedString("Passcodes", comment: "")
        }
    }

    public var symbolName: String {
        switch self
        {
        case .contact: return "person.crop.circle"
        case .place: return "mappin.and.ellipse"
        case .event: return "calendar"
        case .order: return "shippingbox"
        case .money: return "creditcard"
        case .travel: return "airplane"
        case .food: return "fork.knife"
        case .reading: return "book"
        case .message: return "bubble.left"
        case .note: return "lightbulb"
        case .passcode: return "key"
        }
    }

    public var color: Color {
        switch self
        {
        case .contact: return .blue
        case .place: return .red
        case .event: return .orange
        case .order: return .brown
        case .money: return .green
        case .travel: return .teal
        case .food: return .pink
        case .reading: return .indigo
        case .message: return .mint
        case .note: return .yellow
        case .passcode: return .gray
        }
    }

    private static let detector: NSDataDetector? = {
        let types: NSTextCheckingResult.CheckingType = [.phoneNumber, .address, .link]
        return try? NSDataDetector(types: types.rawValue)
    }()

    /// The category for a clipping that is nothing but one recognizable value, such as a phone number.
    /// These need no judgment, so they're settled without the model, and work where there isn't one.
    public init?(wholeValue text: String)
    {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 300 else { return nil }

        // A sign-in code: "482913", "G-482913" or "482-913".
        if text.wholeMatch(of: /(?:[A-Z]{1,3}-)?\d{6}|\d{3}[- ]\d{3}/) != nil
        {
            self = .passcode
            return
        }

        let range = NSRange(text.startIndex..., in: text)

        guard let match = Self.detector?.firstMatch(in: text, options: [], range: range), match.range == range
        else { return nil }

        switch match.resultType
        {
        case .phoneNumber: self = .contact
        case .address: self = .place
        case .link where match.url?.scheme == "mailto": self = .contact
        default: return nil
        }
    }
}

public extension PasteboardItem
{
    /// Stored for a clipping that was looked at and fits no category, so it isn't looked at again.
    private static let uncategorizedName = "none"

    /// Setting this, even to nil, marks the clipping as sorted.
    var category: SmartCategory? {
        get { self.categoryName.flatMap(SmartCategory.init(rawValue:)) }
        set { self.categoryName = newValue?.rawValue ?? Self.uncategorizedName }
    }

    var needsCategory: Bool { self.categoryName == nil }
}
