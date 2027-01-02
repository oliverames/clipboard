//
//  HistoryViewController+Selection.swift
//  Clipboard
//
//  Choosing several clippings, to merge, file, trash or line them up in the Paste Stack.
//

import UIKit
import SwiftUI
import CoreData

import ClipboardKit

extension HistoryViewController
{
    /// Keeps the order they were chosen in, which is the order the Paste Stack and a merge use.
    var chosenItems: [PasteboardItem] { self.chosenObjectIDs.compactMap(self.item(withObjectID:)) }

    func setSelecting(_ isSelecting: Bool, choosing item: PasteboardItem? = nil)
    {
        guard isSelecting != self.isSelecting else { return }
        self.isSelecting = isSelecting // A two-finger drag has already turned editing on.

        self.chosenObjectIDs = []
        self.collectionView.isEditing = isSelecting
        self.navigationController?.setToolbarHidden(!isSelecting, animated: true)
        self.updateNavigationItems()

        if isSelecting, let item, let indexPath = self.dataSource.indexPath(for: item.objectID)
        {
            self.collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            self.chosenObjectIDs = [item.objectID]
        }

        self.updateSelectionItems()
        if !isSelecting
        {
            self.collectionView.indexPathsForSelectedItems?.forEach { self.collectionView.deselectItem(at: $0, animated: false) }
            self.updateSelection()
        }
    }

    /// Everything shown, ready to drag out together.
    func selectAll()
    {
        self.setSelecting(true)

        // The collection view gives its selection in no particular order.
        self.chosenObjectIDs = self.dataSource.snapshot().itemIdentifiers
        for objectID in self.chosenObjectIDs
        {
            self.collectionView.selectItem(at: self.dataSource.indexPath(for: objectID), animated: false, scrollPosition: [])
        }
        self.didChangeChosenItems()
    }

    /// Hears about each change to what's chosen.
    func didChangeChosenItems()
    {
        let selected = (self.collectionView.indexPathsForSelectedItems ?? []).compactMap { self.dataSource.itemIdentifier(for: $0) }
        self.chosenObjectIDs = self.chosenObjectIDs.filter(selected.contains) + selected.filter { !self.chosenObjectIDs.contains($0) }
        self.updateSelectionItems()
    }

    /// A clipping's place in the order chosen, counting from 1.
    func selectionNumber(of objectID: NSManagedObjectID) -> Int?
    {
        self.chosenObjectIDs.firstIndex(of: objectID).map { $0 + 1 }
    }

    func updateSelectionItems()
    {
        guard self.collectionView.isEditing else
        {
            self.navigationItem.title = self.title(for: self.collection)
            return self.setToolbarItems(nil, animated: false)
        }

        // Taking one out moves the rest up.
        self.collectionView.visibleCells.forEach { $0.setNeedsUpdateConfiguration() }

        let items = self.chosenItems
        self.navigationItem.title = items.isEmpty ? NSLocalizedString("Select Clippings", comment: "") : String(format: NSLocalizedString("%d Selected", comment: ""), items.count)

        func button(_ title: String, _ symbolName: String, isEnabled: Bool, _ action: @escaping () -> Void) -> UIBarButtonItem
        {
            let button = UIBarButtonItem(title: title, image: UIImage(systemName: symbolName), primaryAction: UIAction { _ in action() })
            button.isEnabled = isEnabled
            return button
        }

        let trashButton = button(NSLocalizedString("Move to Trash", comment: ""), "trash", isEnabled: !items.isEmpty) { [weak self] in self?.trash(items) }

        let listMenu = UIMenu(children: self.fetchLists().filter { !$0.isSmart }.map { (list) in
            UIAction(title: list.name, image: list.menuImage) { [weak self] _ in self?.add(items, to: list) }
        })
        let listButton = UIBarButtonItem(title: NSLocalizedString("Add to List", comment: ""), image: UIImage(systemName: "text.badge.plus"), menu: listMenu)
        listButton.isEnabled = !items.isEmpty && !listMenu.children.isEmpty

        let mergeButton = button(NSLocalizedString("Merge", comment: ""), "arrow.trianglehead.merge", isEnabled: items.count > 1 && items.allSatisfy { $0.contentText != nil }) { [weak self] in
            self?.merge(items)
        }

        // A column has no room for the words, and would drop the button.
        let stackImage = self.isColumn ? UIImage(systemName: "square.stack.3d.up.fill") : nil
        let stackButton = UIBarButtonItem(primaryAction: UIAction(title: NSLocalizedString("Paste Stack", comment: ""), image: stackImage) { [weak self] _ in
            PasteStack.load(items)
            self?.setSelecting(false)
            self?.confirm(NSLocalizedString("Ready to Paste in Order", comment: ""), systemImage: "square.stack.3d.up.fill")
        })
        stackButton.style = .prominent
        stackButton.isEnabled = !items.isEmpty && !items.contains(where: \.isLocked)

        self.setToolbarItems([trashButton, .flexibleSpace(), listButton, mergeButton, stackButton], animated: false)
    }

    private func trash(_ items: [PasteboardItem])
    {
        items.forEach { $0.trashedDate = Date() }
        self.saveChanges()
        self.setSelecting(false)

        self.confirmTrash(in: self.view) { [weak self] in
            items.forEach { $0.trashedDate = nil }
            self?.saveChanges()
        }
    }

    private func add(_ items: [PasteboardItem], to list: ClippingList)
    {
        items.forEach { $0.mutableSetValue(forKey: "lists").add(list) }
        self.saveMembership(in: list)
        self.setSelecting(false)
        self.confirm(String(format: NSLocalizedString("Added to %@", comment: ""), list.name), systemImage: "text.badge.plus")
    }

    /// Makes one clipping of several, each on its own line. The originals stay.
    private func merge(_ items: [PasteboardItem])
    {
        let text = items.compactMap(\.contentText).joined(separator: "\n")
        _ = PasteboardItem(text: text, context: DatabaseManager.shared.persistentContainer.viewContext)
        self.saveChanges(canUndo: false)
        self.setSelecting(false)
        self.confirm(NSLocalizedString("Merged", comment: ""))
    }
}

// MARK: - Writing

extension HistoryViewController
{
    func presentNewClipping()
    {
        self.presentEditor(for: nil)
        self.newClippingEditor = self.presentedViewController
    }

    func presentEditor(for item: PasteboardItem?)
    {
        self.present(PasteboardItem.makeEditor(for: item) { [weak self] in self?.saveChanges(canUndo: false) }, animated: true)
    }
}

extension PasteboardItem
{
    static let dragIdentifier = "com.oliverames.clipboard.dragged-clipping"

    @MainActor static func makeEditor(for item: PasteboardItem?, onSave: @escaping () -> Void) -> UIViewController
    {
        UIHostingController(rootView: EditClippingView(item: item) { (title, text, note) in
            let context = DatabaseManager.shared.persistentContainer.viewContext
            guard let item = item ?? text.map({ PasteboardItem(text: $0, context: context) }), !item.isGone else { return }

            if let text, item.contentText != text { item.replaceText(with: text) }
            item.customTitle = title.isEmpty ? nil : title
            item.note = note.isEmpty ? nil : note
            onSave()
        })
    }
}

extension DatabaseManager
{
    @MainActor func takeOffShelves(_ items: [PasteboardItem])
    {
        guard items.filter({ !$0.isGone && $0.takeOffShelves() }).count > 0 else { return }
        // It happens by itself, so it isn't the next thing Undo should reverse.
        try? self.saveViewContext(canUndo: false)
    }
}

// MARK: - Drag and drop

extension PasteboardItem
{
    /// Whether the last drag ended in the app's own search field, which reads a clipping as another app would.
    @MainActor static var wasDroppedInApp = false

    /// Everything a drag of this clipping carries, or nothing if it can't be dragged.
    @MainActor func dragItems() -> [UIDragItem]
    {
        guard self.canBeDragged else { return [] }
        Self.wasDroppedInApp = false
        let itemURL = self.objectID.uriRepresentation()

        // Another app can only read what's dragged once it's dropped there. Lists in the sidebar read just the identifier below.
        let itemProviders = self.itemProviders(onLoad: {
            DispatchQueue.main.async {
                guard !PasteboardItem.wasDroppedInApp else { return }
                DatabaseManager.shared.clipping(at: itemURL).map { DatabaseManager.shared.takeOffShelves([$0]) }
            }
        })

        return itemProviders.map { (itemProvider) in
            // Tells a list in the sidebar which clipping it is. Other apps can't see it.
            itemProvider.registerDataRepresentation(forTypeIdentifier: PasteboardItem.dragIdentifier, visibility: .ownProcess) { $0(itemURL.dataRepresentation, nil); return nil }
            return UIDragItem(itemProvider: itemProvider)
        }
    }
}

extension HistoryViewController: UITextDropDelegate
{
    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, willPerformDrop drop: UITextDropRequest)
    {
        PasteboardItem.wasDroppedInApp = drop.dropSession.localDragSession != nil
    }
}

extension HistoryViewController: UICollectionViewDragDelegate, UICollectionViewDropDelegate
{
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem]
    {
        // Several chosen clippings go together.
        guard let item = self.item(at: indexPath) else { return [] }
        let items = self.chosenObjectIDs.contains(item.objectID) ? self.chosenItems : [item]
        return items.flatMap { $0.dragItems() }
    }

    func collectionView(_ collectionView: UICollectionView, itemsForAddingTo session: UIDragSession, at indexPath: IndexPath, point: CGPoint) -> [UIDragItem]
    {
        return self.item(at: indexPath)?.dragItems() ?? []
    }

    func collectionView(_ collectionView: UICollectionView, canHandle session: UIDropSession) -> Bool
    {
        return session.localDragSession == nil && !self.collection.isForRecovery
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal
    {
        (self.splitViewController as? LibrarySplitViewController)?.revealSidebar(for: session)

        // The newest clipping goes on top wherever it's dropped.
        return UICollectionViewDropProposal(operation: .copy, intent: .unspecified)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator)
    {
        let list = self.currentList().flatMap { $0.isSmart ? nil : $0 }

        DatabaseManager.shared.saveDroppedItems(coordinator.session.items.map(\.itemProvider), to: list?.objectID, isDrop: true) { [weak self] (result) in
            switch result
            {
            case .success: self?.confirm(NSLocalizedString("Saved", comment: ""))
            case .failure(PasteboardError.duplicateItem): self?.confirm(NSLocalizedString("Already Saved", comment: ""))
            case .failure(let error): self?.confirm(error.localizedDescription, systemImage: "exclamationmark.circle.fill")
            }
        }
    }
}
