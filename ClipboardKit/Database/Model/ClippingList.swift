//
//  ClippingList.swift
//  ClipboardKit
//

import CoreData
import SwiftUI

@objc(ClippingList)
public class ClippingList: NSManagedObject
{
    /* Properties */
    @NSManaged public var name: String
    @NSManaged public internal(set) var date: Date?
    /// Whether the list's clippings stay out of sight everywhere until it's unlocked.
    @NSManaged public var isLocked: Bool
    /// Whether clippings leave the list once they've been dragged or shared somewhere.
    @NSManaged public var isShelf: Bool
    @NSManaged var colorName: String?
    @NSManaged var iconName: String?
    @NSManaged var ruleData: Data?

    /* iCloud. See `DatabaseManager+Sync`. */
    @NSManaged public internal(set) var syncID: String?
    /// Its ID in iCloud before it was locked. It takes the ID back when it's unlocked.
    @NSManaged var syncWithdrawnID: String?
    @NSManaged var syncDate: Date?
    @NSManaged var syncLocalState: String?
    @NSManaged var syncSentState: String?
    @NSManaged public internal(set) var syncRecordData: Data?

    /* Relationships */
    @nonobjc public var items: Set<PasteboardItem> {
        return self._items as? Set<PasteboardItem> ?? []
    }
    @NSManaged @objc(items) private var _items: NSSet?

    private override init(entity: NSEntityDescription, insertInto context: NSManagedObjectContext?)
    {
        super.init(entity: entity, insertInto: context)
    }

    public init(name: String, context: NSManagedObjectContext)
    {
        super.init(entity: ClippingList.entity(), insertInto: context)

        self.name = name
        self.date = Date()
    }

    override public func prepareForDeletion()
    {
        super.prepareForDeletion()

        guard let syncID = self.syncID, let context = self.managedObjectContext else { return }
        SyncDeletion.add(syncID, isList: true, to: context)
    }
}

public extension ClippingList
{
    enum Color: String, CaseIterable
    {
        case red, orange, yellow, green, blue, purple, pink, gray

        public var uiColor: UIColor {
            switch self
            {
            case .red: return .systemRed
            case .orange: return .systemOrange
            case .yellow: return .systemYellow
            case .green: return .systemGreen
            case .blue: return .systemBlue
            case .purple: return .systemPurple
            case .pink: return .systemPink
            case .gray: return .systemGray
            }
        }

        public var title: String {
            switch self
            {
            case .red: return NSLocalizedString("Red", comment: "")
            case .orange: return NSLocalizedString("Orange", comment: "")
            case .yellow: return NSLocalizedString("Yellow", comment: "")
            case .green: return NSLocalizedString("Green", comment: "")
            case .blue: return NSLocalizedString("Blue", comment: "")
            case .purple: return NSLocalizedString("Purple", comment: "")
            case .pink: return NSLocalizedString("Pink", comment: "")
            case .gray: return NSLocalizedString("Gray", comment: "")
            }
        }
    }

    /// Nil for a list that has the app's tint.
    var color: Color? {
        get { self.colorName.flatMap(Color.init(rawValue:)) }
        set { self.colorName = newValue?.rawValue }
    }

    /// What a smart list looks for. Nil for a list that's filled by hand.
    var rule: ListRule? {
        get { self.ruleData.flatMap { try? JSONDecoder().decode(ListRule.self, from: $0) } }
        set { self.ruleData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var isSmart: Bool { self.ruleData != nil }

    /// A locked list never lets go of a clipping by itself, because that would show it in the history.
    var emptiesWithUse: Bool { self.isShelf && !self.isLocked && !self.isSmart }

    /// The symbols to choose from.
    static let icons = [
        "bookmark", "tag", "flag", "heart", "bolt", "lightbulb", "folder", "tray", "archivebox", "paperclip",
        "briefcase", "building.2", "house", "cart", "creditcard", "gift", "fork.knife", "airplane", "car", "map",
        "person.2", "bubble.left", "envelope", "phone", "globe", "book", "graduationcap", "newspaper", "pencil", "quote.opening",
        "chevron.left.forwardslash.chevron.right", "terminal", "wrench.and.screwdriver", "paintpalette", "camera", "photo", "film", "music.note", "gamecontroller", "leaf"
    ]

    /// The symbol chosen for it. Nil for the usual one.
    var icon: String? {
        get { self.iconName }
        set { self.iconName = newValue }
    }

    static func defaultSymbolName(isSmart: Bool) -> String { isSmart ? "gearshape" : "list.bullet.rectangle" }

    var symbolName: String { self.iconName ?? Self.defaultSymbolName(isSmart: self.isSmart) }

    /// The list's symbol in its color, for menus, which drop a tint unless the image insists.
    var menuImage: UIImage? {
        let image = UIImage(systemName: self.symbolName)
        return self.color.flatMap { image?.withTintColor($0.uiColor, renderingMode: .alwaysOriginal) } ?? image
    }

    @nonobjc class func fetchRequest() -> NSFetchRequest<ClippingList>
    {
        return NSFetchRequest<ClippingList>(entityName: "ClippingList")
    }
}

public extension PasteboardItem
{
    /// Takes the clipping off any shelf it's on. It stays in the history. Returns whether it was on one.
    @discardableResult
    func takeOffShelves() -> Bool
    {
        let shelves = self.lists.filter(\.emptiesWithUse)
        guard !shelves.isEmpty else { return false }

        shelves.forEach { self.mutableSetValue(forKey: "lists").remove($0) }
        // The shelf may have been all that kept it.
        if self.isPastHistoryLimit { self.returnToHistory() }
        return true
    }
}
