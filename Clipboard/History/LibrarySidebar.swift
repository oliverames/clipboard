//
//  LibrarySidebar.swift
//  Clipboard
//
//  The first column when there's room for several, as on iPad or an open iPhone Duo:
//  collections, smart categories and lists, each with how many clippings it holds.
//

import SwiftUI
import Combine
import CoreData

import ClipboardKit

/// A row of the sidebar.
enum SidebarItem: Hashable
{
    case collection(HistoryCollection)
    case category(SmartCategory)
}

/// What the sidebar has selected, shared with the split view that owns it.
@MainActor @Observable
final class SidebarModel
{
    var selection: SidebarItem? = .collection(.history)
    private(set) var counts = SidebarCounts()

    @ObservationIgnored private var changes: AnyCancellable?

    /// Keeps the counts current. Core Data does the counting, so no clippings are loaded for it.
    func startCounting()
    {
        guard self.changes == nil else { return }

        let center = NotificationCenter.default
        let viewContext = DatabaseManager.shared.persistentContainer.viewContext

        self.changes = Publishers.MergeMany(
            center.publisher(for: .NSManagedObjectContextObjectsDidChange, object: viewContext).map { _ in }.eraseToAnyPublisher(),
            center.publisher(for: .NSManagedObjectContextDidSave, object: viewContext).map { _ in }.eraseToAnyPublisher(),
            center.publisher(for: .settingsDidChange).map { _ in }.eraseToAnyPublisher(),
            UserDefaults.shared.publisher(for: \.historyLimit).map { _ in }.eraseToAnyPublisher()
        )
        .debounce(for: .seconds(0.2), scheduler: RunLoop.main)
        .sink { [weak self] in self?.count() }
    }

    private func count()
    {
        // The store may still be loading at launch.
        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return }

            DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
                guard let counts = try? SidebarCounts(in: context) else { return }
                DispatchQueue.main.async { if counts != self.counts { self.counts = counts } }
            }
        }
    }
}

/// How many clippings each row of the sidebar holds.
struct SidebarCounts: Equatable
{
    var history = 0
    var favorites = 0
    var expired = 0
    var trash = 0
    var categories = [SmartCategory: Int]()
    var lists = [NSManagedObjectID: Int]()

    init() {}

    init(in context: NSManagedObjectContext) throws
    {
        func count(_ predicate: NSPredicate?) throws -> Int
        {
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = predicate
            return try context.count(for: fetchRequest)
        }

        let history = try PasteboardItem.historyPredicate(in: context)
        self.history = try count(history)
        self.favorites = try count(NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND isFavorite == YES AND \(PasteboardItem.unlockedFormat)"))
        self.expired = try count(PasteboardItem.expiredFetchRequest().predicate)
        self.trash = try count(PasteboardItem.trashFetchRequest().predicate)

        if UserDefaults.shared.usesSmartCategories
        {
            for category in SmartCategory.allCases
            {
                let count = try count(NSCompoundPredicate(andPredicateWithSubpredicates: [history, NSPredicate(format: "categoryName == %@", category.rawValue)]))
                if count > 0 { self.categories[category] = count }
            }
        }

        for list in try context.fetch(ClippingList.fetchRequest())
        {
            if let rule = list.rule
            {
                self.lists[list.objectID] = try context.fetch(PasteboardItem.historyFetchRequest()).withinHistoryLimit.filter(rule.matches).count
                continue
            }

            guard !list.isLocked else { continue }
            self.lists[list.objectID] = try count(NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND ANY lists == %@ AND \(PasteboardItem.unlockedFormat)", list))
        }
    }
}

struct LibrarySidebar: View
{
    var model: SidebarModel
    var onSelect: (SidebarItem) -> Void

    @FetchRequest(sortDescriptors: [SortDescriptor(\ClippingList.name, comparator: .localizedStandard)])
    private var lists: FetchedResults<ClippingList>

    var body: some View {
        let counts = self.model.counts

        // Only a tap reports a selection. Changes made elsewhere already show what they select.
        let selection = Binding<SidebarItem?>(get: { self.model.selection }, set: { $0.map(self.onSelect) })

        List(selection: selection) {
            Section {
                self.row(.collection(.history), title: NSLocalizedString("All Clippings", comment: ""), symbolName: "tray.full", count: counts.history)
                self.row(.collection(.favorites), title: NSLocalizedString("Favorites", comment: ""), symbolName: "star", count: counts.favorites)
                self.row(.collection(.expired), title: NSLocalizedString("Older Clippings", comment: ""), symbolName: "clock.arrow.circlepath", count: counts.expired)
                self.row(.collection(.trash), title: NSLocalizedString("Trash", comment: ""), symbolName: "trash", count: counts.trash)
            }

            self.section("Lists", self.lists.filter { !$0.isSmart }, counts: counts)
            self.section("Smart Lists", self.lists.filter(\.isSmart), counts: counts)

            if !counts.categories.isEmpty
            {
                Section("Smart Categories") {
                    ForEach(SmartCategory.allCases.filter { counts.categories[$0] != nil }) { category in
                        self.row(.category(category), title: category.title, symbolName: category.symbolName, count: counts.categories[category] ?? 0, tint: category.color)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onAppear { self.model.startCounting() }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ lists: [ClippingList], counts: SidebarCounts) -> some View
    {
        if !lists.isEmpty
        {
            Section(title) {
                ForEach(lists, id: \.objectID) { list in
                    self.row(.collection(.list(list.objectID)), title: list.name, symbolName: list.symbolName, isLocked: list.isLocked, count: counts.lists[list.objectID] ?? 0, tint: list.color.map { Color(uiColor: $0.uiColor) } ?? .accentColor)
                        .onDrop(of: [.data, .text, .url, .image], isTargeted: nil) { (itemProviders) in
                            guard !list.isSmart else { return false }
                            self.add(itemProviders, to: list)
                            return true
                        }
                }
            }
        }
    }

    /// Files clippings dragged from the history, and saves anything dragged from another app.
    private func add(_ itemProviders: [NSItemProvider], to list: ClippingList)
    {
        let clippings = itemProviders.filter { $0.hasItemConformingToTypeIdentifier(PasteboardItem.dragIdentifier) }
        for itemProvider in clippings
        {
            itemProvider.loadDataRepresentation(forTypeIdentifier: PasteboardItem.dragIdentifier) { (data, _) in
                DispatchQueue.main.async {
                    guard let itemURL = data.flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }), !list.isDeleted, list.managedObjectContext != nil,
                          let item = DatabaseManager.shared.clipping(at: itemURL), !item.lists.contains(list) else { return }

                    item.mutableSetValue(forKey: "lists").add(list)
                    try? DatabaseManager.shared.saveViewContext(canUndo: !list.isLocked)
                    if list.isLocked { PasteStack.removeMissing(in: DatabaseManager.shared.persistentContainer.viewContext) }
                    Haptics.success()
                }
            }
        }

        let otherItems = itemProviders.filter { !clippings.contains($0) }
        guard !otherItems.isEmpty else { return }

        DatabaseManager.shared.saveDroppedItems(otherItems, to: list.objectID, isDrop: true) { (result) in
            if case .success = result { Haptics.success() } else { Haptics.warning() }
        }
    }

    private func row(_ item: SidebarItem, title: String, symbolName: String, isLocked: Bool = false, count: Int = 0, tint: Color = .accentColor) -> some View
    {
        Label {
            Text(title).lineLimit(2)
        } icon: {
            Image(systemName: symbolName).foregroundStyle(tint)
        }
        .badge(isLocked ? Text("\(Image(systemName: "lock.fill"))").accessibilityLabel(Text("Locked")) : count > 0 ? Text(count, format: .number) : nil)
        .tag(item)
    }
}
