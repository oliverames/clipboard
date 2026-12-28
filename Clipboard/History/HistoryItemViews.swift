//
//  HistoryItemViews.swift
//  Clipboard
//
//  The two ways the history draws a clipping: a list row and a grid card.
//  Both are hosted in collection view cells through UIHostingConfiguration.
//

import SwiftUI

import ClipboardKit

/// What a row or card needs to draw one clipping. The view controller fills it in, so the cells stay cheap.
struct HistoryItemContent
{
    var item: PasteboardItem
    var kind: ClippingKind
    var title: AttributedString
    var subtitle: String?
    var thumbnail: UIImage?
    var linkPreview: LinkPreview?
    var isLinkAddress: Bool
    var fileCount = 0
    var isSearchHit = false

    /// Only filled in for cards.
    var size: String?

    var icon: UIImage? { self.linkPreview?.icon }

    var symbolName: String {
        guard self.kind == .document, self.fileCount == 1, let file = self.item.preferredRepresentation else { return self.kind.symbolName }
        return file.documentSymbolName
    }
}

// MARK: - List row

struct HistoryRow: View
{
    var content: HistoryItemContent
    var isSelecting = false
    var selectionNumber: Int?

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    @ScaledMetric(relativeTo: .body)
    private var tileSize = 44.0

    var body: some View {
        let isAccessibilitySize = self.dynamicTypeSize.isAccessibilitySize
        let layout = isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        HStack(spacing: 12) {
            if self.isSelecting { SelectionBadge(number: self.selectionNumber) }
            layout { self.contents(isAccessibilitySize: isAccessibilitySize) }
        }
        .padding(.vertical, 4)
        // On an iPad with a keyboard, the selected row's text would turn white for a dark background it doesn't have.
        .foregroundStyle(Color(uiColor: .label))
    }

    @ViewBuilder
    private func contents(isAccessibilitySize: Bool) -> some View
    {
        ClippingTile(kind: self.content.kind, icon: self.content.icon, thumbnail: self.content.thumbnail, color: self.content.item.color, symbolName: self.content.symbolName, category: self.content.item.shownCategory(as: self.content.kind))
            .frame(width: self.tileSize, height: self.tileSize)

        VStack(alignment: .leading, spacing: 3) {
            Text(self.content.title)
                .font(self.content.kind.isCode ? .callout.monospaced() : .body)
                .lineLimit(self.content.isLinkAddress ? 1 : (isAccessibilitySize ? 4 : 2))
                .truncationMode(self.content.isLinkAddress ? .middle : .tail)

            HistoryMetadata(content: self.content)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Separators start where the text does, as in Mail and Messages, whichever side the outer display's column is on.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

// MARK: - Grid card

struct HistoryCard: View
{
    var content: HistoryItemContent
    var isSelected = false
    var selectionNumber: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            self.preview
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            self.footer
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(self.isSelected ? Color.accentColor : Color(uiColor: .separator).opacity(0.4), lineWidth: self.isSelected ? 2.5 : 0.5)
        }
        .overlay(alignment: .topTrailing) {
            if let selectionNumber = self.selectionNumber { NumberBadge(number: selectionNumber).padding(8) }
        }
    }

    private var category: SmartCategory? { self.content.item.shownCategory(as: self.content.kind) }

    /// What it is, how big and how old, on one line.
    private var footer: some View {
        HStack(spacing: 5) {
            Image(systemName: self.category?.symbolName ?? self.content.symbolName)
                .foregroundStyle(self.category?.color ?? self.content.kind.color)
                .accessibilityHidden(true)

            Text(self.content.size ?? self.content.subtitle ?? self.content.kind.title)
                .lineLimit(1)

            Spacer(minLength: 4)

            if self.content.item.isPinned
            {
                Image(systemName: "pin.fill").foregroundStyle(.orange)
            }

            if self.content.item.isFavorite
            {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
            }

            Text(self.content.item.ageText())
                .lineLimit(1)
                .layoutPriority(1)
        }
        .font(.caption)
        .imageScale(.small)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var preview: some View {
        if let thumbnail = self.content.thumbnail
        {
            // Filling the card would cut the ends off a picture's words.
            let isText = self.content.kind == .image && self.content.fileCount == 1 && self.content.item.hasRecognizedText

            Color(uiColor: isText ? .tertiarySystemFill : .clear)
                .overlay {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: isText ? .fit : .fill)
                }
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    if self.content.fileCount > 1
                    {
                        self.caption(Text("\(Image(systemName: "square.on.square")) \(self.content.fileCount)"))
                            .accessibilityHidden(true)
                    }
                    else if self.content.kind == .document
                    {
                        self.caption(Text(self.content.title))
                    }
                }
        }
        else if let color = self.content.item.color
        {
            // The checkerboard of the system's color picker would be too busy here, so a clear color fades into the card.
            color.color
                .overlay(alignment: .bottomLeading) { self.caption(Text(self.content.title)) }
        }
        else if self.content.kind == .link
        {
            self.link
        }
        else if self.content.kind == .document
        {
            VStack(alignment: .leading, spacing: 8) {
                ClippingTile(kind: .document, symbolName: self.content.symbolName)
                    .frame(width: 36, height: 36)

                Text(self.content.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(3)
                    .truncationMode(.middle)
            }
            .padding([.horizontal, .top], 12)
        }
        else
        {
            Group {
                if case .code(let language) = self.content.kind, !self.content.isSearchHit
                {
                    CodeText(code: String(String(self.content.title.characters).prefix(600)), language: language, font: .caption.monospaced())
                }
                else
                {
                    // A few words get larger type, so the card isn't mostly empty. A long one, such as an address, would break and gain a hyphen.
                    let title = String(self.content.title.characters.prefix(61))
                    let isShort = title.count <= 60 && title.split(whereSeparator: \.isWhitespace).allSatisfy { $0.count <= 12 }
                    Text(self.content.title).font(self.content.kind.isCode ? .caption.monospaced() : (isShort ? .title3.weight(.medium) : .subheadline))
                }
            }
            .padding([.horizontal, .top], 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The card's fixed height decides how many lines fit; a fade marks where the text continues.
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    @ViewBuilder
    private var link: some View {
        let photoPreview = self.content.linkPreview.flatMap { $0.hasPhoto ? $0 : nil }

        VStack(alignment: .leading, spacing: 8) {
            if let photoPreview
            {
                LinkPhoto(preview: photoPreview)
                    .frame(maxWidth: .infinity)
            }
            else
            {
                ClippingTile(kind: .link, icon: self.content.icon)
                    .frame(width: 36, height: 36)
                    .padding([.horizontal, .top], 12)
            }

            Text(self.content.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(photoPreview == nil ? 3 : 2)
                .fixedSize(horizontal: false, vertical: photoPreview != nil)
                .truncationMode(self.content.isLinkAddress ? .middle : .tail)
                .padding(.horizontal, 12)
        }
    }

    private func caption(_ text: Text) -> some View
    {
        text
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: .capsule)
            .padding(8)
    }
}

/// An empty circle, or the clipping's place in the order chosen.
private struct SelectionBadge: View
{
    var number: Int?

    @ScaledMetric(relativeTo: .footnote)
    private var size = 24.0

    var body: some View {
        if let number = self.number
        {
            NumberBadge(number: number)
        }
        else
        {
            Circle()
                .strokeBorder(Color(uiColor: .tertiaryLabel), lineWidth: 1.5)
                .frame(width: self.size, height: self.size)
        }
    }
}

// MARK: - Shared

/// The second line of a row: state symbols, then the source or kind, then the age.
private struct HistoryMetadata: View
{
    var content: HistoryItemContent

    var body: some View {
        HStack(spacing: 5) {
            if self.content.item.isPinned
            {
                Image(systemName: "pin.fill").foregroundStyle(.orange)
            }

            if self.content.item.isFavorite
            {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
            }

            Text([self.content.subtitle ?? self.content.kind.title, self.content.item.ageText()].joined(separator: " · "))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.footnote)
        .imageScale(.small)
    }
}

/// A message above the history about something that needs doing.
struct HistoryNote
{
    var title: String
    var detail: String
    var symbolName: String?
    var actionTitle: String?
    var action: () -> Void = {}
    /// By default, opens the page about how copies are saved.
    var secondaryTitle = NSLocalizedString("How It Works", comment: "")
    var secondaryAction: (() -> Void)?
    /// Nil when only fixing the problem makes the note go away.
    var onDismiss: (() -> Void)?
}

struct HistoryNoteView: View
{
    var note: HistoryNote

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    var body: some View {
        // The symbol gets its own column, so the text and buttons share one edge. Very large text needs the whole width.
        let layout = self.dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))

        layout {
            if let symbolName = self.note.symbolName
            {
                Image(systemName: symbolName)
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 12) {
                // The list's header dims its text, so the colors are named.
                VStack(alignment: .leading, spacing: 3) {
                    Text(self.note.title)
                        .font(.headline)
                        .foregroundStyle(Color(.label))
                        .padding(.trailing, self.note.onDismiss == nil ? 0 : 28)

                    Text(self.note.detail)
                        .font(.subheadline)
                        .foregroundStyle(Color(.secondaryLabel))
                }
                .fixedSize(horizontal: false, vertical: true)

                if self.note.actionTitle != nil || self.note.secondaryAction != nil
                {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { self.buttons }
                        VStack(alignment: .leading, spacing: 8) { self.buttons }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .overlay(alignment: .topTrailing) {
            if let onDismiss = self.note.onDismiss
            {
                Button("Dismiss", systemImage: "xmark", action: onDismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(.secondaryLabel))
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var buttons: some View {
        Group {
            if let actionTitle = self.note.actionTitle
            {
                Button(actionTitle, action: self.note.action)
                    .buttonStyle(.borderedProminent)
            }

            if let secondaryAction = self.note.secondaryAction
            {
                Button(self.note.secondaryTitle, action: secondaryAction)
                    .buttonStyle(.bordered)
            }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .buttonBorderShape(.capsule)
    }
}

/// The filters above the history: a chip for each content type and smart category in use, or two menus when the chips don't all fit.
struct FilterBar: View
{
    var selection: ContentFilter
    var categories: [SmartCategory] = []
    var selectedCategory: SmartCategory?
    var onSelect: (ContentFilter) -> Void
    var onSelectCategory: (SmartCategory) -> Void = { _ in }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            self.chips
            HStack(spacing: 8) { self.menus }
            VStack(alignment: .leading, spacing: 8) { self.menus }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var chips: some View {
        HStack(spacing: 8) {
            ForEach(ContentFilter.allCases, id: \.self) { filter in
                // A chosen category narrows the history too, so All isn't what's showing.
                let isSelected = (filter == self.selection) && !(filter == .all && self.selectedCategory != nil)
                Button { self.onSelect(filter) } label: { FilterLabel(title: filter.title, symbolName: filter.symbolName) }
                    .filterStyle(tint: .accentColor, isSelected: isSelected)
            }

            if !self.categories.isEmpty
            {
                Divider()
                    .frame(height: 22)
                    .padding(.horizontal, 2)

                ForEach(self.categories) { category in
                    Button { self.onSelectCategory(category) } label: { FilterLabel(title: category.title, symbolName: category.symbolName) }
                        .filterStyle(tint: category.color, isSelected: category == self.selectedCategory)
                }
            }
        }
    }

    @ViewBuilder
    private var menus: some View {
        let hasFilter = self.selection != .all

        Menu {
            Picker("Type", selection: Binding(get: { self.selection }, set: self.onSelect)) {
                ForEach(ContentFilter.allCases, id: \.self) { filter in
                    Label(filter == .all ? NSLocalizedString("All Types", comment: "") : filter.title, systemImage: filter.symbolName).tag(filter)
                }
            }
        } label: {
            FilterLabel(title: hasFilter ? self.selection.title : NSLocalizedString("All Types", comment: ""), symbolName: self.selection.symbolName, isMenu: true)
        }
        .filterStyle(tint: .accentColor, isSelected: hasFilter)
        .accessibilityLabel(Text("Type"))
        .accessibilityValue(Text(self.selection.title))

        if !self.categories.isEmpty || self.selectedCategory != nil
        {
            Menu {
                // Choosing the current category again clears it.
                Picker("Category", selection: Binding(get: { self.selectedCategory }, set: { category in (category ?? self.selectedCategory).map(self.onSelectCategory) })) {
                    Label("All Categories", systemImage: "sparkles").tag(SmartCategory?.none)
                    ForEach(self.categories) { category in
                        Label(category.title, systemImage: category.symbolName).tag(SmartCategory?.some(category))
                    }
                }
            } label: {
                FilterLabel(title: self.selectedCategory?.title ?? NSLocalizedString("Category", comment: ""), symbolName: self.selectedCategory?.symbolName ?? "sparkles", isMenu: true)
            }
            .filterStyle(tint: self.selectedCategory?.color ?? .accentColor, isSelected: self.selectedCategory != nil)
        }
    }
}

/// Ways to narrow a search, above its results.
struct SearchSuggestionBar: View
{
    var suggestions: [SearchToken]
    var onSelect: (SearchToken) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(self.suggestions, id: \.self) { (token) in
                    Button { self.onSelect(token) } label: { FilterLabel(title: token.title, symbolName: token.symbolName) }
                        .filterStyle(tint: .accentColor, isSelected: true)
                        .accessibilityRemoveTraits(.isSelected)
                        .accessibilityHint(Text("Narrows the search."))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }
}

private struct FilterLabel: View
{
    var title: String
    var symbolName: String
    var isMenu = false

    var body: some View {
        // Inside a list, a Label reserves a column for its icon, which leaves a wide gap in a chip.
        HStack(spacing: 6) {
            Image(systemName: self.symbolName)
                .accessibilityHidden(true)
            Text(self.title)
                .lineLimit(1)

            if self.isMenu
            {
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .font(.subheadline.weight(.medium))
    }
}

private extension View
{
    func filterStyle(tint: Color, isSelected: Bool) -> some View
    {
        self
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(isSelected ? tint : .secondary)
            .background {
                if isSelected
                {
                    Capsule().fill(tint.opacity(0.12))
                }
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
