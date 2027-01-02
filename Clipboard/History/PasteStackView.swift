//
//  PasteStackView.swift
//  Clipboard
//
//  What's lined up to paste, next one first. Rows can be moved, taken out, and dragged into other apps.
//

import UIKit
import SwiftUI

import ClipboardKit

struct PasteStackView: View
{
    @State private var stack = PasteStack.current

    @Environment(\.dismiss)
    private var dismiss

    /// Deleted clippings are left out.
    private var rows: [PasteStackRow] {
        let context = DatabaseManager.shared.persistentContainer.viewContext
        var counts = [URL: Int]()
        return self.stack.clippingURIs.compactMap { (url) in
            guard let item = PasteStack.item(at: url, in: context) else { return nil }
            counts[url, default: 0] += 1
            return PasteStackRow(id: .init(url: url, occurrence: counts[url, default: 0]), item: item)
        }
    }

    var body: some View {
        let rows = self.rows

        NavigationStack {
            Group {
                if rows.isEmpty
                {
                    ContentUnavailableView("Nothing to Paste", systemImage: "square.stack.3d.up", description: Text("Select clippings and tap Paste Stack, or turn on Collect Copies in Order."))
                }
                else
                {
                    PasteStackList(rows: rows, onChange: self.replace(with:))
                        .ignoresSafeArea()
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Paste Stack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Reverse Order", systemImage: "arrow.up.arrow.down") { self.replace(with: rows.map(\.id.url).reversed()) }
                        Button("Clear Stack", systemImage: "trash", role: .destructive) { PasteStack.clear(); self.reload() }
                    }
                    .disabled(rows.isEmpty)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", role: .confirm) { self.dismiss() }
                }
            }
        }
        // The keyboard can paste from it meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: .backgroundSavingDidChange)) { _ in self.reload() }
    }

    private func replace(with urls: [URL])
    {
        if !PasteStack.replace(self.stack.clippingURIs, with: urls) { Haptics.warning() }
        self.reload()
    }

    private func reload() { self.stack = PasteStack.current }
}

private struct PasteStackRow: Identifiable
{
    /// The same clipping can be in the stack twice.
    struct ID: Hashable
    {
        var url: URL
        var occurrence: Int
    }

    var id: ID
    var item: PasteboardItem
}

/// The rows, in a collection view because a row of a SwiftUI list can't be dragged to another app with everything its clipping holds.
private struct PasteStackList: UIViewRepresentable
{
    var rows: [PasteStackRow]

    /// Called with the new order, or with what's left.
    var onChange: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(list: self) }

    func makeUIView(context: Context) -> UICollectionView { context.coordinator.makeCollectionView() }

    func updateUIView(_ collectionView: UICollectionView, context: Context)
    {
        context.coordinator.update(self)
    }

    @MainActor final class Coordinator: NSObject
    {
        private var list: PasteStackList
        private var dataSource: UICollectionViewDiffableDataSource<Int, PasteStackRow.ID>!
        private var draggedIDs = [PasteStackRow.ID]()

        init(list: PasteStackList) { self.list = list }

        func makeCollectionView() -> UICollectionView
        {
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.footerMode = .supplementary
            configuration.trailingSwipeActionsConfigurationProvider = { [weak self] (indexPath) in
                UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: NSLocalizedString("Delete", comment: "")) { (_, _, completion) in
                    self?.remove(at: indexPath.item)
                    completion(true)
                }])
            }

            let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
            collectionView.allowsSelection = false
            collectionView.dragDelegate = self
            collectionView.dropDelegate = self
            collectionView.dragInteractionEnabled = true // It's off on iPhone.

            let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, PasteStackRow.ID> { [weak self] (cell, indexPath, id) in
                guard let row = self?.list.rows.first(where: { $0.id == id }) else { return }
                cell.contentConfiguration = UIHostingConfiguration { PasteStackLabel(item: row.item, number: indexPath.item + 1) }
                cell.accessories = [.delete(displayed: .always), .reorder(displayed: .always)]
            }
            let footerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { (footer, _, _) in
                var content = UIListContentConfiguration.footer()
                content.text = NSLocalizedString("The Clipboard keyboard pastes from the top. Drag to change the order, or into another app.", comment: "")
                footer.contentConfiguration = content
            }

            self.dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { $0.dequeueConfiguredReusableCell(using: cellRegistration, for: $1, item: $2) }
            self.dataSource.supplementaryViewProvider = { (collectionView, _, indexPath) in collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath) }
            self.dataSource.reorderingHandlers.canReorderItem = { _ in true }
            self.dataSource.reorderingHandlers.didReorder = { [weak self] in self?.list.onChange($0.finalSnapshot.itemIdentifiers.map(\.url)) }
            return collectionView
        }

        func update(_ list: PasteStackList)
        {
            self.list = list

            let oldIDs = Set(self.dataSource.snapshot().itemIdentifiers)
            var snapshot = NSDiffableDataSourceSnapshot<Int, PasteStackRow.ID>()
            snapshot.appendSections([0])
            snapshot.appendItems(list.rows.map(\.id))
            snapshot.reconfigureItems(list.rows.map(\.id).filter(oldIDs.contains)) // Their numbers change.
            self.dataSource.apply(snapshot, animatingDifferences: !oldIDs.isEmpty)
        }

        private func remove(at index: Int)
        {
            var urls = self.list.rows.map(\.id.url)
            guard urls.indices.contains(index) else { return }
            urls.remove(at: index)
            self.list.onChange(urls)
        }
    }
}

extension PasteStackList.Coordinator: UICollectionViewDragDelegate, UICollectionViewDropDelegate
{
    private func dragItems(at indexPath: IndexPath) -> [UIDragItem]
    {
        // It can have been locked or deleted since it was listed.
        guard let id = self.dataSource.itemIdentifier(for: indexPath), !self.draggedIDs.contains(id),
              let item = PasteStack.item(at: id.url, in: DatabaseManager.shared.persistentContainer.viewContext) else { return [] }

        let dragItems = item.dragItems()
        if !dragItems.isEmpty { self.draggedIDs.append(id) }
        return dragItems
    }

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem]
    {
        self.draggedIDs = []
        session.localContext = self
        return self.dragItems(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, itemsForAddingTo session: any UIDragSession, at indexPath: IndexPath, point: CGPoint) -> [UIDragItem]
    {
        session.localContext as? Self === self ? self.dragItems(at: indexPath) : []
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: any UIDragSession) { self.draggedIDs = [] }

    /// A row dropped back in the stack moves there.
    func collectionView(_ collectionView: UICollectionView, canHandle session: any UIDropSession) -> Bool
    {
        session.localDragSession?.localContext as? Self === self && self.draggedIDs.count == 1
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: any UIDropSession, withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal
    {
        self.draggedIDs.count == 1 ? UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath) : UICollectionViewDropProposal(operation: .cancel)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: any UICollectionViewDropCoordinator)
    {
        var ids = self.dataSource.snapshot().itemIdentifiers
        guard let id = self.draggedIDs.first, let index = ids.firstIndex(of: id) else { return }

        ids.remove(at: index)
        let newIndex = min(coordinator.destinationIndexPath?.item ?? ids.count, ids.count)
        ids.insert(id, at: newIndex)
        self.list.onChange(ids.map(\.url))

        for dropItem in coordinator.items { coordinator.drop(dropItem.dragItem, toItemAt: IndexPath(item: newIndex, section: 0)) }
    }
}

private struct PasteStackLabel: View
{
    var item: PasteboardItem
    var number: Int

    var body: some View {
        let kind = ClippingKind(self.item, detectsCode: false)
        let title = self.item.customTitle ?? self.item.linkURL.flatMap { LinkPreviewStore.shared.preview(for: $0)?.title } ?? self.item.listTitle ?? kind.title

        HStack(spacing: 12) {
            NumberBadge(number: self.number)

            VStack(alignment: .leading, spacing: 2) {
                Text(title.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " "))
                    .lineLimit(2)

                // A Label would line its symbol up with a list's icon column.
                Text("\(Image(systemName: kind.symbolName)) \(kind.title)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A clipping's place in an order.
struct NumberBadge: View
{
    var number: Int

    @ScaledMetric(relativeTo: .footnote)
    private var size = 24.0

    var body: some View {
        Text(self.number, format: .number)
            .font(.footnote.weight(.bold).monospacedDigit())
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .foregroundStyle(.white)
            .frame(width: self.size, height: self.size)
            .background(Color.accentColor, in: .circle)
    }
}
