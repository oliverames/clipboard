//
//  PasteStackActivity.swift
//  ClipboardKit
//
//  What the Paste Stack's Live Activity shows. The app fills it in, and the widget draws it.
//

import ActivityKit
import CoreData

public struct PasteStackAttributes: ActivityAttributes
{
    public struct ContentState: Codable, Hashable
    {
        public var remaining: Int
        public var total: Int
        public var nextTitle: String
        public var nextKindName: String?

        public var nextKind: ClippingKind { ClippingKind(stored: self.nextKindName) ?? .text }

        public init(remaining: Int, total: Int, nextTitle: String, nextKind: ClippingKind?)
        {
            self.remaining = remaining
            self.total = total
            // Everything in a Live Activity has to fit in 4 KB.
            self.nextTitle = String(nextTitle.prefix(120))
            self.nextKindName = nextKind?.storedName
        }
    }

    public init() {}
}

public extension PasteStack
{
    /// Nil when there's nothing to show.
    static func activityState(in context: NSManagedObjectContext) -> PasteStackAttributes.ContentState?
    {
        let stack = self.current
        guard stack.isActive else { return nil }

        let remaining = self.remaining(in: context)
        let next = remaining.first
        guard next != nil || stack.isCollecting else { return nil }

        let kind = next.map { ClippingKind($0, detectsCode: false) }
        let title = next.flatMap { (item) in item.customTitle ?? item.linkURL.flatMap { LinkPreviewStore.savedPreview(for: $0, maximumPixelSize: 1).title } ?? item.listTitle } ?? kind?.title ?? ""
        return PasteStackAttributes.ContentState(remaining: remaining.count, total: stack.total,
                                                 nextTitle: title.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " "), nextKind: kind)
    }
}
