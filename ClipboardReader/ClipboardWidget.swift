//
//  ClipboardWidget.swift
//  ClipboardReader
//
//  Shows the latest clippings, and opens the app to copy one or to save the current copy.
//
//  The widget also tries to save a copy whenever it runs. On an iPhone running iOS 27.4 that read is
//  refused, whether it runs on its own schedule, for the app or for a tap, so the button opens the app instead.
//

import AppIntents
import WidgetKit
import SwiftUI
import UIKit
import CoreData

import ClipboardKit

struct ClipboardProvider: AppIntentTimelineProvider
{
    /// How soon the widget asks to run again by itself. The system allows a widget it shows often about
    /// 40 to 70 of these a day, and decides the actual time.
    private static let refreshInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> ClipboardEntry
    {
        ClipboardEntry(date: Date(), count: 24, clippings: WidgetClipping.samples)
    }

    func snapshot(for configuration: ChooseClippingsIntent, in context: Context) async -> ClipboardEntry
    {
        // The widget gallery shows a sample, as a new history has nothing to show yet.
        guard !context.isPreview else { return self.placeholder(in: context) }
        return await self.entry(for: configuration)
    }

    func timeline(for configuration: ChooseClippingsIntent, in context: Context) async -> Timeline<ClipboardEntry>
    {
        // The system may suspend this process as soon as it has the timeline, so hand it
        // over only once the copy is saved.
        await withCheckedContinuation { (continuation) in
            PasteboardCapturer.shared.capture(for: .captureExtension) { _ in continuation.resume() }
        }

        let entry = await self.entry(for: configuration)
        var entries = [entry]

        // Show when a pause ends by itself.
        if let pauseEndDate = entry.pauseEndDate, pauseEndDate < .distantFuture
        {
            entries.append(ClipboardEntry(date: pauseEndDate, count: entry.count, clippings: entry.clippings, sourceName: entry.sourceName))
        }

        return Timeline(entries: entries, policy: .after(Date().addingTimeInterval(Self.refreshInterval)))
    }

    private func entry(for configuration: ChooseClippingsIntent) async -> ClipboardEntry
    {
        await withCheckedContinuation { (continuation) in
            ClipboardStore.makeEntry(for: configuration.source ?? .recent) { continuation.resume(returning: $0) }
        }
    }
}

struct ClipboardEntry: TimelineEntry
{
    let date: Date
    let count: Int
    var clippings = [WidgetClipping]()
    var pauseEndDate: Date? = nil

    /// What the widget was set to show. Nil for the newest clippings.
    var sourceName: String? = nil
}

/// One of the newest clippings, as a card.
struct WidgetClipping: Identifiable
{
    var id: URL
    var title: String
    var kind: ClippingKind
    var date: Date
    var image: UIImage?
    var color: ClippingColor?
    var category: SmartCategory?

    var symbolName: String { self.category?.symbolName ?? self.kind.symbolName }
    var tint: Color { self.category?.color ?? self.kind.color }

    /// Opens the app, which copies the clipping. A widget can't write to the pasteboard itself.
    var copyURL: URL {
        var components = URLComponents(string: "clipboard://copy")!
        components.queryItems = [URLQueryItem(name: "id", value: self.id.absoluteString)]
        return components.url!
    }

    /// The time, or the day for an older clipping. An age would be out of date before the widget runs again.
    var dateText: String {
        if Calendar.current.isDateInToday(self.date) { return self.date.formatted(date: .omitted, time: .shortened) }
        return self.date.formatted(.dateTime.month(.abbreviated).day())
    }

    var accessibilityLabel: Text {
        Text([self.kind.title, self.title, self.dateText].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    static let samples: [WidgetClipping] = {
        func sample(_ index: Int, _ title: String, _ kind: ClippingKind, image: UIImage? = nil, color: ClippingColor? = nil, category: SmartCategory? = nil) -> WidgetClipping
        {
            WidgetClipping(id: URL(string: "sample:\(index)")!, title: title, kind: kind, date: Date().addingTimeInterval(Double(index) * -420), image: image, color: color, category: category)
        }

        return [
            sample(1, "128 Church Street, Burlington, VT 05401", .text, category: .place),
            sample(2, "", .image, image: Self.sampleImage),
            sample(3, "Human Interface Guidelines", .link),
            sample(4, "#F5A542", .color, color: ClippingColor("#F5A542")),
            sample(5, "Trip Itinerary.pdf", .document),
            sample(6, "Meeting moved to Thursday at 3 PM. Bring the Q4 numbers.", .text, category: .event)
        ]
    }()

    private static let sampleImage = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { (context) in
        let colors = [UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: nil) else { return }
        context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 120, y: 120), options: [])
        UIColor.white.withAlphaComponent(0.85).setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 72, y: 20, width: 28, height: 28))
    }
}

struct ClipboardWidgetView: View
{
    var entry: ClipboardEntry

    @Environment(\.widgetFamily)
    private var family

    @Environment(\.widgetRenderingMode)
    private var renderingMode

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    /// Opening the app saves the current copy.
    private static let appURL = URL(string: "clipboard://save")!

    private static let amber = Color(red: 0.95, green: 0.55, blue: 0.15)

    /// As wide as a row's icon.
    @ScaledMetric(relativeTo: .caption)
    private var iconSize = 20

    /// The medium size has the least height to spare.
    private var buttonSize: CGFloat { self.family == .systemMedium ? 28 : 32 }

    private var accent: Color { self.renderingMode == .fullColor ? Self.amber : .primary }

    var body: some View
    {
        VStack(spacing: self.family == .systemMedium ? 6 : 8) {
            self.header

            if self.entry.clippings.isEmpty
            {
                self.emptyMessage
            }
            else
            {
                self.clippings
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
            // A warm wash matching the app icon in full color; the system supplies glass in tinted and clear modes.
            LinearGradient(colors: [Self.amber.opacity(0.22), Self.amber.opacity(0.06)], startPoint: .top, endPoint: .bottom)
        }
    }

    private var header: some View
    {
        HStack(spacing: 8) {
            self.status
                .frame(maxWidth: .infinity, alignment: .leading)

            // Tapping the small widget anywhere but its button opens the app, which saves the current copy.
            // It would trash the newest clipping of all, which another source may not show.
            if self.family != .systemSmall, self.entry.sourceName == nil
            {
                Button(intent: TrashLatestClippingIntent()) {
                    self.circleLabel("Move Latest Clipping to Trash", systemImage: "trash")
                }
                .buttonStyle(.plain)
            }

            self.pauseButton

            if self.family != .systemSmall
            {
                Link(destination: Self.appURL) {
                    self.circleLabel("Save Clipboard", systemImage: "square.and.arrow.down", isProminent: true)
                }
            }
        }
    }

    /// Says when saving is paused, and otherwise how many clippings there are.
    @ViewBuilder private var status: some View
    {
        if let pauseEndDate = self.entry.pauseEndDate
        {
            VStack(alignment: .leading, spacing: 0) {
                Text("Paused")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(self.accent)

                if pauseEndDate < .distantFuture
                {
                    Text("Until \(pauseEndDate.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
        }
        else if let sourceName = self.entry.sourceName
        {
            Text(sourceName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        else
        {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(self.entry.count, format: .number)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .contentTransition(.numericText())

                if self.family != .systemSmall
                {
                    Text(self.entry.count == 1 ? "Clipping" : "Clippings")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(self.entry.count == 1 ? Text("1 Clipping") : Text("\(self.entry.count) Clippings"))
        }
    }

    /// How many clippings go in rows, after the newest one's card. Larger text needs taller rows.
    private var rowCount: Int {
        let isLarge = self.dynamicTypeSize > .xLarge
        switch self.family
        {
        case .systemSmall: return 0
        case .systemLarge: return (self.dynamicTypeSize.isAccessibilitySize ? 2 : (isLarge ? 3 : 4)) + (self.hasTallCard ? 0 : 1)
        default: return self.dynamicTypeSize.isAccessibilitySize ? 0 : (isLarge ? 1 : 3)
        }
    }

    /// Words need less room than a picture, so in the large size another row takes it.
    private var hasTallCard: Bool { self.entry.clippings.first?.image != nil }

    @ViewBuilder private var clippings: some View
    {
        let newest = self.entry.clippings[0]
        let others = Array(self.entry.clippings.dropFirst().prefix(self.rowCount))

        switch self.family
        {
        case .systemSmall:
            // Links don't work in the small size.
            WidgetCard(clipping: newest)

        case .systemLarge:
            // A few clippings share the room as cards. With more, the card takes what the rows don't need.
            VStack(spacing: 8) {
                self.link(to: newest) { WidgetCard(clipping: newest) }
                if others.count < 3
                {
                    ForEach(others) { (clipping) in self.link(to: clipping) { WidgetCard(clipping: clipping) } }
                }
                else
                {
                    self.rows(others, count: others.count)
                        .containerRelativeFrame(.vertical) { (height, _) in height * (self.hasTallCard ? 0.4 : 0.53) * Double(others.count) / Double(self.rowCount) }
                }
            }

        default:
            // Two clippings share the room as cards. More get a tile each, with two lines for their words.
            if others.count < 2
            {
                HStack(spacing: 8) {
                    ForEach([newest] + others) { (clipping) in self.link(to: clipping) { WidgetCard(clipping: clipping) } }
                }
            }
            else
            {
                VStack(spacing: 6) {
                    HStack(spacing: 6) { ForEach([newest] + others.prefix(1)) { self.tile($0) } }
                    HStack(spacing: 6) { ForEach(others.dropFirst().prefix(2)) { self.tile($0) } }
                }
            }
        }
    }

    private func tile(_ clipping: WidgetClipping) -> some View
    {
        self.link(to: clipping) { WidgetRow(clipping: clipping, isTile: true).widgetPanel() }
    }

    /// One panel of rows with hairlines between them. Fewer clippings than rows leave the rest of it empty.
    private func rows(_ clippings: [WidgetClipping], count: Int) -> some View
    {
        VStack(spacing: 0) {
            ForEach(0 ..< count, id: \.self) { (index) in
                if clippings.indices.contains(index)
                {
                    self.link(to: clippings[index]) { WidgetRow(clipping: clippings[index], showsDate: self.family == .systemLarge) }
                        .overlay(alignment: .top) { if index > 0 { Divider().padding(.leading, self.iconSize + 16) } }
                }
                else
                {
                    Color.clear
                }
            }
        }
        .widgetPanel()
    }

    private func link(to clipping: WidgetClipping, @ViewBuilder label: () -> some View) -> some View
    {
        Link(destination: clipping.copyURL) { label() }
            .accessibilityHint(Text("Copies this clipping."))
    }

    private var emptyMessage: some View
    {
        VStack(spacing: 4) {
            Image(systemName: "doc.on.clipboard")
                .font(.title2)
                .foregroundStyle(self.accent)
                .accessibilityHidden(true)

            Text(self.entry.sourceName == nil ? "Nothing Saved Yet" : "Nothing Here Yet")
                .font(.subheadline.weight(.semibold))
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pauseButton: some View
    {
        let isPaused = self.entry.pauseEndDate != nil

        return Button(intent: PauseSavingIntent()) {
            self.circleLabel(isPaused ? "Resume Saving" : "Pause Saving for 10 Minutes", systemImage: isPaused ? "play.fill" : "pause.fill", isProminent: isPaused)
        }
        .buttonStyle(.plain)
    }

    private func circleLabel(_ title: LocalizedStringKey, systemImage: String, isProminent: Bool = false) -> some View
    {
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isProminent ? AnyShapeStyle(self.accent) : AnyShapeStyle(.secondary))
            .frame(width: self.buttonSize, height: self.buttonSize)
            .background(isProminent ? AnyShapeStyle(self.accent.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .circle)
            .contentShape(.circle)
    }
}

private extension View
{
    /// Paper in full color, so clippings stand off the warm wash. Glass comes from the system in the other modes.
    func widgetPanel() -> some View { self.modifier(WidgetPanel()) }
}

private struct WidgetPanel: ViewModifier
{
    @Environment(\.widgetRenderingMode)
    private var renderingMode

    @Environment(\.colorScheme)
    private var colorScheme

    func body(content: Content) -> some View
    {
        let paper = self.colorScheme == .dark ? Color.white.opacity(0.1) : Color.white.opacity(0.8)
        content
            .background(self.renderingMode == .fullColor ? AnyShapeStyle(paper) : AnyShapeStyle(.quaternary.opacity(0.6)))
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
    }
}

/// A clipping's kind or picture beside its first words, on one line or as a tile with two.
struct WidgetRow: View
{
    var clipping: WidgetClipping
    var showsDate = false
    var isTile = false

    @ScaledMetric(relativeTo: .caption)
    private var rowIconSize = 20

    private var iconSize: CGFloat { self.isTile ? self.rowIconSize * 1.4 : self.rowIconSize }

    @Environment(\.widgetRenderingMode)
    private var renderingMode

    var body: some View
    {
        HStack(spacing: 8) {
            self.icon
                .frame(width: self.iconSize, height: self.iconSize)

            Text(self.clipping.title.isEmpty ? self.clipping.kind.title : self.clipping.title)
                .font(self.clipping.kind.isCode ? .caption.monospaced() : .caption.weight(.medium))
                .lineLimit(self.isTile ? 2 : 1)
                .privacySensitive()
                .frame(maxWidth: .infinity, alignment: .leading)

            if self.showsDate
            {
                Text(self.clipping.dateText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(self.clipping.accessibilityLabel)
    }

    @ViewBuilder private var icon: some View
    {
        if let image = self.clipping.image
        {
            Image(uiImage: image)
                .resizable()
                .widgetAccentedRenderingMode(.desaturated)
                .scaledToFill()
                .frame(width: self.iconSize, height: self.iconSize)
                .clipShape(.rect(cornerRadius: 5, style: .continuous))
                .privacySensitive()
        }
        else if let color = self.clipping.color, self.renderingMode == .fullColor
        {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(color.color)
                .strokeBorder(.primary.opacity(0.15), lineWidth: 0.5)
        }
        else
        {
            Image(systemName: self.clipping.symbolName)
                .font(.system(size: self.iconSize * 0.6, weight: .semibold))
                .foregroundStyle(self.renderingMode == .fullColor ? AnyShapeStyle(self.clipping.tint) : AnyShapeStyle(.primary))
        }
    }
}

/// A clipping's picture or first words, with its kind and when it was copied.
struct WidgetCard: View
{
    var clipping: WidgetClipping

    @Environment(\.widgetRenderingMode)
    private var renderingMode

    /// A link's photo has the page's title over it. An image speaks for itself.
    private var showsTitle: Bool { self.clipping.image == nil || self.clipping.kind != .image }

    /// A few words on a card of their own get larger type, unless one is long enough to break.
    private var titleFont: Font {
        if self.clipping.kind.isCode { return .caption.monospaced() }
        let isShort = self.clipping.title.count <= 40 && self.clipping.title.split(separator: " ").allSatisfy { $0.count <= 10 }
        return (isShort && self.clipping.image == nil) ? .headline : .subheadline.weight(.medium)
    }

    /// A color fills its card, except where the system replaces every color with its own.
    private var color: ClippingColor? { self.renderingMode == .fullColor ? self.clipping.color : nil }

    private var foreground: AnyShapeStyle {
        if let color = self.color { return AnyShapeStyle(color.isPale ? .black : .white) }
        return self.clipping.image != nil ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)
    }

    var body: some View
    {
        let hasImage = self.clipping.image != nil
        let isFilled = hasImage || self.color != nil

        VStack(alignment: .leading, spacing: 4) {
            if hasImage { Spacer(minLength: 0) }

            if self.showsTitle
            {
                Text(self.clipping.title)
                    .font(self.titleFont)
                    .lineLimit(hasImage ? 2 : nil)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    // Hides what was copied while the phone is locked.
                    .privacySensitive()
            }

            if !hasImage { Spacer(minLength: 0) }

            HStack(spacing: 4) {
                Image(systemName: self.clipping.symbolName)
                    .foregroundStyle(isFilled || self.renderingMode != .fullColor ? AnyShapeStyle(.primary) : AnyShapeStyle(self.clipping.tint))

                Text(self.clipping.dateText)
                    .foregroundStyle(isFilled ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.caption2.weight(.medium))
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(self.foreground)
        .background { self.background }
        .widgetPanel()
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(self.clipping.accessibilityLabel)
    }

    @ViewBuilder private var background: some View
    {
        if let image = self.clipping.image
        {
            Color.clear
                .overlay {
                    Image(uiImage: image)
                        .resizable()
                        .widgetAccentedRenderingMode(.desaturated)
                        .scaledToFill()
                        .privacySensitive()
                }
                .overlay {
                    // Keeps white text readable on a pale picture.
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: self.showsTitle ? .top : .center, endPoint: .bottom)
                }
        }
        else if let color = self.color
        {
            color.color
        }
    }
}

private extension ClippingColor
{
    /// Whether black text reads better on it than white. A see-through color shows the pale card.
    var isPale: Bool { self.opacity < 0.5 || self.red * 0.299 + self.green * 0.587 + self.blue * 0.114 > 0.6 }
}

@main
struct ClipboardWidgetBundle: WidgetBundle
{
    var body: some Widget
    {
        ClipboardWidget()
        PauseSavingControl()
        SaveCopyControl()
        PasteStackLiveActivity()
    }
}

struct ClipboardWidget: Widget
{
    static let kind = "ClipboardReader"

    var body: some WidgetConfiguration
    {
        AppIntentConfiguration(kind: Self.kind, intent: ChooseClippingsIntent.self, provider: ClipboardProvider()) { entry in
            ClipboardWidgetView(entry: entry)
        }
        .configurationDisplayName("Clipboard")
        .description("Shows your latest clippings, or those in a list. Tap one to copy it, or tap Save to save what you last copied. Both open Clipboard.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Reads what the widget shows from the shared store.
enum ClipboardStore
{
    /// As many as the large size shows.
    private static let maximumClippings = 6

    /// Enough for the widest card.
    private static let maximumPixelSize = 480

    /// The size of the history, and the newest clippings of what the widget is set to show.
    static func makeEntry(for source: ClippingSource, completionHandler: @escaping (ClipboardEntry) -> Void)
    {
        UserDefaults.shared.registerAppDefaults()

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return completionHandler(ClipboardEntry(date: Date(), count: 0, sourceName: source.widgetName)) }

            DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
                let count = (try? PasteboardItem.historyCount(in: context)) ?? 0

                let clippings = source.items(limit: maximumClippings, in: context).map { (item) -> WidgetClipping in
                    // Pictures are read one at a time, and only the small version stays.
                    autoreleasepool {
                        defer { context.refresh(item, mergeChanges: false) }

                        let kind = ClippingKind(item, detectsCode: false)
                        var text = item.linkURL?.absoluteString ?? item.listTitle ?? kind.title
                        var image: UIImage?

                        if let link = item.linkURL
                        {
                            let preview = LinkPreviewStore.savedPreview(for: link, maximumPixelSize: maximumPixelSize)
                            text = item.customTitle ?? preview.title ?? text
                            image = preview.image
                        }
                        else if kind == .image, let data = item.preferredRepresentation?.dataValue
                        {
                            image = UIImage.thumbnail(of: data, maximumPixelSize: maximumPixelSize)
                        }

                        let title = text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        return WidgetClipping(id: item.objectID.uriRepresentation(), title: title, kind: kind, date: item.date, image: image, color: kind == .color ? item.color : nil, category: item.shownCategory(as: kind))
                    }
                }

                DispatchQueue.main.async {
                    completionHandler(ClipboardEntry(date: Date(), count: count, clippings: clippings, pauseEndDate: UserDefaults.shared.isSavingPaused ? UserDefaults.shared.savingPauseEndDate : nil, sourceName: source.widgetName))
                }
            }
        }
    }
}

#Preview("Medium", as: .systemMedium) { ClipboardWidget() } timeline: {
    ClipboardEntry(date: .now, count: 24, clippings: WidgetClipping.samples)
    ClipboardEntry(date: .now, count: 24, clippings: WidgetClipping.samples, pauseEndDate: .now.addingTimeInterval(600))
    ClipboardEntry(date: .now, count: 0)
    ClipboardEntry(date: .now, count: 24, clippings: Array(WidgetClipping.samples.suffix(2)), sourceName: "Travel")
}

#Preview("Large", as: .systemLarge) { ClipboardWidget() } timeline: {
    ClipboardEntry(date: .now, count: 24, clippings: WidgetClipping.samples)
    ClipboardEntry(date: .now, count: 24, clippings: Array(WidgetClipping.samples.dropFirst()))
    ClipboardEntry(date: .now, count: 24, clippings: Array(WidgetClipping.samples.suffix(2)), sourceName: "Travel")
}

#Preview("Small", as: .systemSmall) { ClipboardWidget() } timeline: {
    ClipboardEntry(date: .now, count: 24, clippings: Array(WidgetClipping.samples.dropFirst()))
    ClipboardEntry(date: .now, count: 24, clippings: Array(WidgetClipping.samples.dropFirst(3)), sourceName: "Palette")
}
