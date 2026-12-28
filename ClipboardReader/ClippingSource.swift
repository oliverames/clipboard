//
//  ClippingSource.swift
//  ClipboardReader
//
//  What a widget shows and a shortcut searches: the newest clippings, or those in one place.
//

import AppIntents
import CoreData
import WidgetKit

import ClipboardKit

/// Asked for when the widget is edited.
struct ChooseClippingsIntent: WidgetConfigurationIntent
{
    static let title: LocalizedStringResource = "Choose Clippings"
    static let description = IntentDescription("Chooses which clippings the widget shows.")
    static let isDiscoverable = false

    @Parameter(title: "Show")
    var source: ClippingSource?
}

struct ClippingSource: AppEntity
{
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Clippings")
    static let defaultQuery = ClippingSourceQuery()

    static let recent = ClippingSource(id: "recent", name: NSLocalizedString("Recent", comment: ""), symbolName: "clock")
    static let favorites = ClippingSource(id: "favorites", name: NSLocalizedString("Favorites", comment: ""), symbolName: "star")
    static let pinned = ClippingSource(id: "pinned", name: NSLocalizedString("Pinned", comment: ""), symbolName: "pin")

    /// One of the names above, or a list's object URI.
    var id: String
    var name: String
    var symbolName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(self.name)", image: .init(systemName: self.symbolName))
    }

    /// Nil for the newest clippings, where the widget shows how many there are instead.
    var widgetName: String? { self.id == Self.recent.id ? nil : self.name }
}

struct ClippingSourceQuery: EntityQuery
{
    func entities(for identifiers: [String]) async throws -> [ClippingSource]
    {
        let sources = try await self.suggestedEntities()
        return identifiers.compactMap { (id) in sources.first { $0.id == id } }
    }

    /// Locked lists stay out. A list that's locked or deleted later isn't found, and the widget goes back to the newest clippings.
    func suggestedEntities() async throws -> [ClippingSource]
    {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DatabaseManager.shared.prepare { continuation.resume(with: $0) }
        }

        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let lists = try await context.perform {
            let fetchRequest = ClippingList.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "isLocked == NO")
            return try context.fetch(fetchRequest)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { ClippingSource(id: $0.objectID.uriRepresentation().absoluteString, name: $0.name, symbolName: $0.symbolName) }
        }
        return [.recent, .favorites, .pinned] + lists
    }

    func defaultResult() async -> ClippingSource? { .recent }
}

extension ClippingSource
{
    /// The ones to show, in the app's order. Widgets get little memory, so only what shows is loaded.
    func items(limit: Int, in context: NSManagedObjectContext) -> [PasteboardItem]
    {
        let fetchRequest = PasteboardItem.historyFetchRequest()
        fetchRequest.fetchLimit = limit

        var predicates = [fetchRequest.predicate!]
        var rule: ListRule?

        // Favorites and lists keep clippings that are too old for the history.
        let kept = NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND \(PasteboardItem.unlockedFormat)")

        switch self.id
        {
        case Self.recent.id:
            guard let history = try? PasteboardItem.historyPredicate(in: context) else { return [] }
            predicates = [history]
            fetchRequest.sortDescriptors?.removeFirst()

        case Self.favorites.id: predicates = [kept, NSPredicate(format: "isFavorite == YES")]
        case Self.pinned.id: predicates.append(NSPredicate(format: "isPinned == YES"))
        default:
            guard let objectID = URL(string: self.id).flatMap({ context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: $0) }),
                  let list = try? context.existingObject(with: objectID) as? ClippingList, !list.isLocked else { return [] }

            if list.isSmart
            {
                guard let listRule = list.rule, let history = try? PasteboardItem.historyPredicate(in: context) else { return [] }
                rule = listRule
                predicates = [history]
                fetchRequest.fetchLimit = 0
                fetchRequest.fetchBatchSize = 20
            }
            else
            {
                predicates = [kept, NSPredicate(format: "ANY lists == %@", list)]
            }
        }

        // A sign-in code would stay on the Home Screen after it's deleted.
        predicates.append(NSPredicate(format: "deletionDate == nil"))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        let items = (try? context.fetch(fetchRequest)) ?? []
        guard let rule else { return items }

        var matches = [PasteboardItem]()
        for item in items
        {
            autoreleasepool {
                if rule.matches(item) { return matches.append(item) }
                if !item.hasFault(forRelationshipNamed: "representations") { item.representations.forEach { context.refresh($0, mergeChanges: false) } }
                context.refresh(item, mergeChanges: false)
            }
            if matches.count == limit { break }
        }
        return matches
    }
}
