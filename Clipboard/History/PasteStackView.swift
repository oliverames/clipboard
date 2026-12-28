//
//  PasteStackView.swift
//  Clipboard
//
//  What's lined up to paste, next one first. Rows can be moved and taken out.
//

import SwiftUI

import ClipboardKit

struct PasteStackView: View
{
    private struct Row: Identifiable
    {
        var id: Int
        var url: URL
        var item: PasteboardItem
    }

    @State private var stack = PasteStack.current

    @Environment(\.dismiss)
    private var dismiss

    /// The same clipping can be in the stack twice, so a row goes by its place. Deleted clippings are left out.
    private var rows: [Row] {
        let context = DatabaseManager.shared.persistentContainer.viewContext
        return self.stack.clippingURIs.enumerated().compactMap { (index, url) in PasteStack.item(at: url, in: context).map { Row(id: index, url: url, item: $0) } }
    }

    var body: some View {
        let rows = self.rows

        NavigationStack {
            List {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { (index, row) in
                        self.label(for: row.item, number: index + 1)
                    }
                    .onMove { (source, destination) in
                        var urls = rows.map(\.url)
                        urls.move(fromOffsets: source, toOffset: destination)
                        self.replace(with: urls)
                    }
                    .onDelete { (offsets) in
                        var urls = rows.map(\.url)
                        urls.remove(atOffsets: offsets)
                        self.replace(with: urls)
                    }
                } footer: {
                    if !rows.isEmpty { Text("The Clipboard keyboard pastes from the top. Drag to change the order.") }
                }
            }
            .environment(\.editMode, .constant(.active))
            .overlay {
                if rows.isEmpty
                {
                    ContentUnavailableView("Nothing to Paste", systemImage: "square.stack.3d.up", description: Text("Select clippings and tap Paste Stack, or turn on Collect Copies in Order."))
                }
            }
            .navigationTitle("Paste Stack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Reverse Order", systemImage: "arrow.up.arrow.down") { self.replace(with: rows.map(\.url).reversed()) }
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

    private func label(for item: PasteboardItem, number: Int) -> some View
    {
        let kind = ClippingKind(item, detectsCode: false)
        let title = item.customTitle ?? item.linkURL.flatMap { LinkPreviewStore.shared.preview(for: $0)?.title } ?? item.listTitle ?? kind.title

        return HStack(spacing: 12) {
            NumberBadge(number: number)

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

    private func replace(with urls: [URL])
    {
        if !PasteStack.replace(self.stack.clippingURIs, with: urls) { Haptics.warning() }
        self.reload()
    }

    private func reload() { self.stack = PasteStack.current }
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
