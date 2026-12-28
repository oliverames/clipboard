//
//  ClippingCell.swift
//  ClipboardKit
//
//  Created by Riley Testut on 5/25/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import SwiftUI
import CoreData

/// A clipping row for SwiftUI surfaces: the keyboard and the map's clipping sheet.
public struct ClippingCell: View
{
    @ObservedObject var pasteboardItem: PasteboardItem
    @ObservedObject private var linkPreviews = LinkPreviewStore.shared

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    @ScaledMetric(relativeTo: .body)
    private var tileSize = 40.0

    private let lineLimit: Int

    public init(pasteboardItem: PasteboardItem, lineLimit: Int = 2)
    {
        self.pasteboardItem = pasteboardItem
        self.lineLimit = lineLimit
    }

    public var body: some View {
        let kind = ClippingKind(self.pasteboardItem)
        let link = self.pasteboardItem.linkURL
        let preview = link.flatMap { self.linkPreviews.preview(for: $0) }
        let title = self.pasteboardItem.customTitle ?? preview?.title ?? link?.absoluteString ?? self.pasteboardItem.listTitle ?? kind.title

        // At accessibility sizes the tile would squeeze the text into a sliver, so the text gets the full width.
        let layout = self.dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))

        layout {
            // No image thumbnails here: decoding full images would push the keyboard extension past its memory limit.
            ClippingTile(kind: kind, icon: preview?.icon, color: self.pasteboardItem.color, category: self.pasteboardItem.shownCategory)
                .frame(width: self.tileSize, height: self.tileSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(kind.isCode ? .body.monospaced() : .body)
                    .foregroundStyle(.primary)
                    .lineLimit(link != nil && preview?.title == nil ? 1 : self.lineLimit)
                    .truncationMode(link != nil && preview?.title == nil ? .middle : .tail)

                HStack(spacing: 4) {
                    if self.pasteboardItem.isPinned
                    {
                        Image(systemName: "pin.fill").foregroundStyle(.orange)
                    }

                    if self.pasteboardItem.isFavorite
                    {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }

                    Text(self.metadataText(kind: kind, link: link))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .font(.footnote)
                .imageScale(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(self.pasteboardItem.accessibilityDescription(kind: kind, title: title))
        .task(id: link) {
            guard let link else { return }
            LinkPreviewStore.shared.fetchPreviewIfNeeded(for: link)
        }
    }

    private func metadataText(kind: ClippingKind, link: URL?) -> String
    {
        let source = link?.host() ?? kind.title
        return source + " · " + self.pasteboardItem.ageText()
    }
}

/// The square that leads a clipping row: a thumbnail, a site icon, or the kind's symbol on its accent color.
public struct ClippingTile: View
{
    var kind: ClippingKind
    var icon: UIImage?
    var thumbnail: UIImage?
    var color: ClippingColor?
    var symbolName: String
    var tint: Color

    @Environment(\.displayScale)
    private var displayScale

    /// - Parameter category: What text is about, which tells it apart better than being text does.
    public init(kind: ClippingKind, icon: UIImage? = nil, thumbnail: UIImage? = nil, color: ClippingColor? = nil, symbolName: String? = nil, category: SmartCategory? = nil)
    {
        self.kind = kind
        self.icon = icon
        self.thumbnail = thumbnail
        self.color = color

        let category = (kind == .text || kind == .richText) ? category : nil
        self.symbolName = category?.symbolName ?? symbolName ?? kind.symbolName
        self.tint = category?.color ?? kind.color
    }

    public var body: some View {
        GeometryReader { proxy in
            let radius = proxy.size.width * 0.25

            ZStack {
                // How much of the tile the icon covers at one image pixel per screen pixel. More would blur it.
                let coverage = self.icon.map { $0.size.width * $0.scale / self.displayScale / max(proxy.size.width, 1) } ?? 0

                if let color = self.color
                {
                    color.color
                }
                else if let thumbnail = self.thumbnail
                {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
                else if let icon = self.icon, coverage >= 0.9
                {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFill()
                }
                else if let icon = self.icon, coverage >= 0.35
                {
                    self.kind.color.opacity(0.16)

                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: proxy.size.width * coverage)
                }
                else
                {
                    self.tint.opacity(0.16)

                    Image(systemName: self.symbolName)
                        .font(.system(size: proxy.size.width * 0.42, weight: .semibold))
                        .foregroundStyle(self.tint)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.separator.opacity(0.5), lineWidth: 0.5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A link's page photo, read from disk when it appears.
public struct LinkPhoto: View
{
    var preview: LinkPreview

    @State private var image: UIImage?

    public init(preview: LinkPreview)
    {
        self.preview = preview
    }

    public var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .overlay {
                if let image = self.image
                {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: self.preview.id) { self.image = await self.preview.loadPhoto() }
            .accessibilityHidden(true)
    }
}

struct ClippingCell_Previews: PreviewProvider
{
    static var previews: some View
    {
        Preview.prepare()

        let context = DatabaseManager.shared.persistentContainer.viewContext
        let date = Date().addingTimeInterval(-1 * 60 * 60)

        let item = PasteboardItem.make(item: "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum." as NSString, date: date, context: context)

        return ClippingCell(pasteboardItem: item)
            .environment(\.managedObjectContext, context)
            .previewLayout(.sizeThatFits)
    }
}
