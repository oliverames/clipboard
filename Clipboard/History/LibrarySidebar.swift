//
//  LibrarySidebar.swift
//  Clipboard
//
//  The first column when there's room for several, as on iPad or an open iPhone Duo:
//  collections, smart categories and lists, each with how many clippings it holds.
//

import SwiftUI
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
}

struct LibrarySidebar: View
{
    var model: SidebarModel
    var onSelect: (SidebarItem) -> Void

    @FetchRequest(fetchRequest: PasteboardItem.historyFetchRequest())
    private var allHistory: FetchedResults<PasteboardItem>

    @FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND isFavorite == YES"))
    private var favorites: FetchedResults<PasteboardItem>

    @FetchRequest(fetchRequest: PasteboardItem.trashFetchRequest())
    private var trash: FetchedResults<PasteboardItem>

    @FetchRequest(fetchRequest: PasteboardItem.expiredFetchRequest())
    private var expired: FetchedResults<PasteboardItem>

    @FetchRequest(sortDescriptors: [SortDescriptor(\ClippingList.name, comparator: .localizedStandard)])
    private var lists: FetchedResults<ClippingList>

    var body: some View {
        let history = self.allHistory.withinHistoryLimit
        let counts = Dictionary(grouping: history.compactMap(\.category), by: { $0 }).mapValues(\.count)

        // Only a tap reports a selection. Changes made elsewhere already show what they select.
        let selection = Binding<SidebarItem?>(get: { self.model.selection }, set: { $0.map(self.onSelect) })

        List(selection: selection) {
            Section {
                self.row(.collection(.history), title: NSLocalizedString("All Clippings", comment: ""), symbolName: "tray.full", count: history.count)
                self.row(.collection(.favorites), title: NSLocalizedString("Favorites", comment: ""), symbolName: "star", count: self.favorites.count)
                self.row(.collection(.expired), title: NSLocalizedString("Older Clippings", comment: ""), symbolName: "clock.arrow.circlepath", count: self.expired.count)
                self.row(.collection(.trash), title: NSLocalizedString("Trash", comment: ""), symbolName: "trash", count: self.trash.count)
            }

            if !counts.isEmpty
            {
                Section("Smart Categories") {
                    ForEach(SmartCategory.allCases.filter { counts[$0] != nil }) { category in
                        self.row(.category(category), title: category.title, symbolName: category.symbolName, count: counts[category] ?? 0, tint: category.color)
                    }
                }
            }

            if !self.lists.isEmpty
            {
                Section("Lists") {
                    ForEach(self.lists, id: \.objectID) { list in
                        self.row(.collection(.list(list.objectID)), title: list.name, symbolName: "list.bullet.rectangle", count: list.items.filter { $0.trashedDate == nil && !$0.isMarkedForDeletion }.count)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ item: SidebarItem, title: String, symbolName: String, count: Int = 0, tint: Color = .accentColor) -> some View
    {
        Label {
            Text(title).lineLimit(2)
        } icon: {
            Image(systemName: symbolName).foregroundStyle(tint)
        }
        .badge(count)
        .tag(item)
    }
}
