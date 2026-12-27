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

    var icon: UIImage? { self.linkPreview?.icon }
}

// MARK: - List row

struct HistoryRow: View
{
    var content: HistoryItemContent

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    @ScaledMetric(relativeTo: .body)
    private var tileSize = 44.0

    var body: some View {
        let isAccessibilitySize = self.dynamicTypeSize.isAccessibilitySize
        let layout = isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        layout {
            ClippingTile(kind: self.content.kind, icon: self.content.icon, thumbnail: self.content.thumbnail)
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
        .padding(.vertical, 4)
    }
}

// MARK: - Grid card

struct HistoryCard: View
{
    var content: HistoryItemContent
    var isSelected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header: kind and age, as in Paste's cards.
            HStack(spacing: 6) {
                Image(systemName: self.content.kind.symbolName)
                    .foregroundStyle(self.content.kind.color)
                Text(self.content.kind.title)
                    .fontWeight(.semibold)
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
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.caption)
            .imageScale(.small)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            self.preview
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(self.isSelected ? Color.accentColor : Color(uiColor: .separator).opacity(0.4), lineWidth: self.isSelected ? 2.5 : 0.5)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let thumbnail = self.content.thumbnail
        {
            Color.clear
                .overlay {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
        }
        else if self.content.kind == .link
        {
            let photoPreview = self.content.linkPreview.flatMap { $0.hasPhoto ? $0 : nil }

            VStack(alignment: .leading, spacing: 8) {
                if let photoPreview
                {
                    LinkPhoto(preview: photoPreview)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, -12)
                }
                else
                {
                    ClippingTile(kind: .link, icon: self.content.icon)
                        .frame(width: 40, height: 40)
                }

                Text(self.content.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(photoPreview == nil ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: photoPreview != nil)
                    .truncationMode(self.content.isLinkAddress ? .middle : .tail)

                if photoPreview == nil { Spacer(minLength: 0) }

                if let subtitle = self.content.subtitle
                {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding([.horizontal, .bottom], 12)
        }
        else
        {
            Text(self.content.title)
                .font(self.content.kind.isCode ? .caption.monospaced() : .subheadline)
                .padding([.horizontal, .bottom], 12)
                // The card's fixed height decides how many lines fit; a fade marks where the text continues.
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                }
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

/// Says above the history that an older shortcut needs replacing.
struct OldShortcutNote: View
{
    var onSetUp: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        // The list's header dims its text, so the colors are named.
        VStack(alignment: .leading, spacing: 10) {
            Text("Images Need the New Shortcut")
                .font(.headline)
                .foregroundStyle(Color(.label))
                .padding(.trailing, 32)
            Text("Your shortcut still saves links and text, but no longer images or formatting. Adding the new one takes five taps.")
                .font(.subheadline)
                .foregroundStyle(Color(.secondaryLabel))
            Button("Set Up", action: self.onSetUp)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .overlay(alignment: .topTrailing) {
            Button("Dismiss", systemImage: "xmark", action: self.onDismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(Color(.secondaryLabel))
                .font(.system(size: 18))
                .frame(width: 52, height: 52)
                .contentShape(.rect)
        }
        .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 20))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// The filter chips above the history: one per content type, then one per smart category in use.
struct FilterBar: View
{
    var selection: ContentFilter
    var categories: [SmartCategory] = []
    var selectedCategory: SmartCategory?
    var onSelect: (ContentFilter) -> Void
    var onSelectCategory: (SmartCategory) -> Void = { _ in }

    private static let margin = 16.0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(ContentFilter.allCases, id: \.self) { filter in
                        // A chosen category narrows the history too, so All isn't what's showing.
                        let isSelected = (filter == self.selection) && !(filter == .all && self.selectedCategory != nil)
                        FilterChip(title: filter.title, symbolName: filter.symbolName, tint: .accentColor, isSelected: isSelected) { self.onSelect(filter) }
                    }

                    if !self.categories.isEmpty
                    {
                        Divider()
                            .frame(height: 22)
                            .padding(.horizontal, 2)

                        ForEach(self.categories) { category in
                            FilterChip(title: category.title, symbolName: category.symbolName, tint: category.color, isSelected: category == self.selectedCategory) { self.onSelectCategory(category) }
                                .id(category)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .contentMargins(.horizontal, Self.margin, for: .scrollContent)
            .scrollIndicators(.hidden)
            .mask {
                // The bar can end beside the side column instead of at the screen's edge, so chips fade out there.
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.margin)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.margin)
                }
            }
            .onChange(of: self.selectedCategory, initial: true) { _, category in
                // The sidebar can choose a category whose chip is out of sight.
                guard let category else { return }
                withAnimation { proxy.scrollTo(category, anchor: .center) }
            }
        }
    }
}

private struct FilterChip: View
{
    var title: String
    var symbolName: String
    var tint: Color
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: self.action) {
            // Inside a list, a Label reserves a column for its icon, which leaves a wide gap in a chip.
            HStack(spacing: 6) {
                Image(systemName: self.symbolName)
                    .accessibilityHidden(true)
                Text(self.title)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(self.isSelected ? self.tint : .secondary)
        .background {
            if self.isSelected
            {
                Capsule().fill(self.tint.opacity(0.12))
            }
        }
        .accessibilityAddTraits(self.isSelected ? .isSelected : [])
    }
}
