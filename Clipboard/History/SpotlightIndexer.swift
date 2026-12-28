//
//  SpotlightIndexer.swift
//  Clipboard
//
//  Keeps the clippings Spotlight can find in step with the history. Off until someone turns it on in Settings.
//

import CoreData
import CoreSpotlight
import UIKit
import UniformTypeIdentifiers

import ClipboardKit

@MainActor
final class SpotlightIndexer
{
    static let shared = SpotlightIndexer()

    private static let indexedKey = "SpotlightIndexedClippings"

    private var task: Task<Void, Never>?
    private var needsUpdate = false

    /// Safe to call often. Changes made during an update are picked up by another one right after it.
    func update()
    {
        guard self.task == nil else { return self.needsUpdate = true }

        // Clippings that were just locked have to leave the index even if the app is closed right after.
        let backgroundTask = UIApplication.shared.beginBackgroundTask()

        self.task = Task {
            repeat
            {
                self.needsUpdate = false
                await self.updateIndex()
            }
            while self.needsUpdate

            self.task = nil
            UIApplication.shared.endBackgroundTask(backgroundTask)
        }
    }

    private func updateIndex() async
    {
        let indexed = UserDefaults.standard.dictionary(forKey: Self.indexedKey) as? [String: Int] ?? [:]
        let isEnabled = UserDefaults.shared.showsInSpotlight
        guard isEnabled || !indexed.isEmpty, DatabaseManager.shared.isStarted else { return }

        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()

        do
        {
            let (current, items) = try await context.perform { try isEnabled ? Self.searchableItems(in: context, indexed: indexed) : ([:], []) }

            // Deleted clippings leave first, in case adding the others fails.
            let removed = indexed.keys.filter { current[$0] == nil }
            if !removed.isEmpty { try await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: Array(removed)) }
            if !items.isEmpty { try await CSSearchableIndex.default().indexSearchableItems(items) }

            UserDefaults.standard.set(current, forKey: Self.indexedKey)
        }
        catch
        {
            Diagnostics.shared.log("Spotlight update failed: \(error)")
        }
    }

    /// What belongs in the index, and the part of it that's new or changed. Sign-in codes and likely secrets never belong.
    private nonisolated static func searchableItems(in context: NSManagedObjectContext, indexed: [String: Int]) throws -> ([String: Int], [CSSearchableItem])
    {
        var current = [String: Int]()
        var searchableItems = [CSSearchableItem]()

        for item in try context.fetch(PasteboardItem.historyFetchRequest()).withinHistoryLimit
        {
            autoreleasepool {
                let text = item.contentText ?? item.recognizedText ?? ""
                guard !item.deletesItself, ![text, item.customTitle, item.note, item.recognizedText].contains(where: { $0.map(PrivateCopy.looksLikeSecret) == true }), let title = item.listTitle else { return }

                let attributes = CSSearchableItemAttributeSet(contentType: .text)
                attributes.title = String(title.prefix(200))
                attributes.contentDescription = [item.note, String(text.prefix(2_000))].compactMap { $0 }.joined(separator: "\n")
                attributes.contentCreationDate = item.date
                attributes.contentURL = item.linkURL

                let identifier = item.objectID.uriRepresentation().absoluteString
                let version = Self.version(of: [attributes.title, attributes.contentDescription])
                current[identifier] = version

                if indexed[identifier] != version
                {
                    searchableItems.append(CSSearchableItem(uniqueIdentifier: identifier, domainIdentifier: "clippings", attributeSet: attributes))
                }
            }
        }

        return (current, searchableItems)
    }

    /// Swift's own hashes change with every launch.
    private nonisolated static func version(of texts: [String?]) -> Int
    {
        texts.compactMap { $0 }.joined(separator: "\n").utf8.reduce(5_381) { ($0 &* 33) ^ Int($1) }
    }
}
