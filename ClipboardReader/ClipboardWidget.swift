//
//  ClipboardWidget.swift
//  ClipboardReader
//
//  Shows the latest clippings, and opens the app to copy one or to save the current copy.
//
//  The widget also tries to save a copy whenever it runs. On an iPhone running iOS 27.4 that read is
//  refused, whether it runs on its own schedule, for the app or for a tap, so the button opens the app instead.
//

import WidgetKit
import SwiftUI
import UIKit
import CoreData

import ClipboardKit

struct ClipboardProvider: TimelineProvider
{
    /// How soon the widget asks to run again by itself. The system allows a widget it shows often about
    /// 40 to 70 of these a day, and decides the actual time.
    private static let refreshInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> ClipboardEntry
    {
        ClipboardEntry(date: Date(), count: 24, clippings: WidgetClipping.samples)
    }

    func getSnapshot(in context: Context, completion: @escaping (ClipboardEntry) -> Void)
    {
        // The widget gallery shows a sample, as a new history has nothing to show yet.
        guard !context.isPreview else { return completion(self.placeholder(in: context)) }

        ClipboardStore.makeEntry(completionHandler: completion)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClipboardEntry>) -> Void)
    {
        // The system may suspend this process as soon as it has the timeline, so hand it
        // over only once the copy is saved.
        PasteboardCapturer.shared.capture(for: .captureExtension) { _ in
            ClipboardStore.makeEntry { (entry) in
                var entries = [entry]

                // Show when a pause ends by itself.
                if let pauseEndDate = entry.pauseEndDate, pauseEndDate < .distantFuture
                {
                    entries.append(ClipboardEntry(date: pauseEndDate, count: entry.count, clippings: entry.clippings))
                }

                completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(Self.refreshInterval))))
            }
        }
    }
}

struct ClipboardEntry: TimelineEntry
{
    let date: Date
    let count: Int
    var clippings = [WidgetClipping]()
    var pauseEndDate: Date? = nil
}

/// One of the newest clippings, as a card.
struct WidgetClipping: Identifiable
{
    var id: URL
    var title: String
    var kind: ClippingKind
    var date: Date
    var image: UIImage?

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
        func sample(_ index: Int, _ title: String, _ kind: ClippingKind, image: UIImage? = nil) -> WidgetClipping
        {
            WidgetClipping(id: URL(string: "sample:\(index)")!, title: title, kind: kind, date: Date().addingTimeInterval(Double(index) * -420), image: image)
        }

        return [
            sample(1, "128 Church Street, Burlington, VT 05401", .text),
            sample(2, "", .image, image: Self.sampleImage),
            sample(3, "Human Interface Guidelines", .link),
            sample(4, "Order #48213 ships Tuesday", .text),
            sample(5, "Trip Itinerary.pdf", .document),
            sample(6, "Meeting moved to Thursday at 3 PM. Bring the Q4 numbers.", .text)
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

    private var accent: Color { self.renderingMode == .fullColor ? Self.amber : .primary }

    var body: some View
    {
        VStack(spacing: 8) {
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
            if self.family != .systemSmall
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
        default: return self.dynamicTypeSize.isAccessibilitySize ? 0 : (isLarge ? 2 : 3)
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
            VStack(spacing: 8) {
                self.link(to: newest) { WidgetCard(clipping: newest) }
                    .containerRelativeFrame(.vertical) { (height, _) in height * (self.hasTallCard ? 0.4 : 0.27) }
                self.rows(others)
            }

        default:
            HStack(spacing: 8) {
                self.link(to: newest) { WidgetCard(clipping: newest) }
                if !others.isEmpty { self.rows(others) }
            }
        }
    }

    /// One panel of rows with hairlines between them. Fewer clippings than rows leave the rest of it empty.
    private func rows(_ clippings: [WidgetClipping]) -> some View
    {
        VStack(spacing: 0) {
            ForEach(0 ..< self.rowCount, id: \.self) { (index) in
                if clippings.indices.contains(index)
                {
                    self.link(to: clippings[index]) { WidgetRow(clipping: clippings[index], showsDate: self.family == .systemLarge) }
                        .overlay(alignment: .top) { if index > 0 { Divider().padding(.leading, 36) } }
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

            Text("Nothing Saved Yet")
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
            .frame(width: 32, height: 32)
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

/// A clipping on one line: its kind or picture, and its first words.
struct WidgetRow: View
{
    var clipping: WidgetClipping
    var showsDate = false

    @Environment(\.widgetRenderingMode)
    private var renderingMode

    var body: some View
    {
        HStack(spacing: 8) {
            self.icon
                .frame(width: 20, height: 20)

            Text(self.clipping.title.isEmpty ? self.clipping.kind.title : self.clipping.title)
                .font(self.clipping.kind.isCode ? .caption.monospaced() : .caption.weight(.medium))
                .lineLimit(1)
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
                .frame(width: 20, height: 20)
                .clipShape(.rect(cornerRadius: 5, style: .continuous))
                .privacySensitive()
        }
        else
        {
            Image(systemName: self.clipping.kind.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(self.renderingMode == .fullColor ? AnyShapeStyle(self.clipping.kind.color) : AnyShapeStyle(.primary))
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

    var body: some View
    {
        let hasImage = self.clipping.image != nil

        VStack(alignment: .leading, spacing: 4) {
            if hasImage { Spacer(minLength: 0) }

            if self.showsTitle
            {
                Text(self.clipping.title)
                    .font(self.clipping.kind.isCode ? .caption.monospaced() : .subheadline.weight(.medium))
                    .lineLimit(hasImage ? 2 : nil)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    // Hides what was copied while the phone is locked.
                    .privacySensitive()
            }

            if !hasImage { Spacer(minLength: 0) }

            HStack(spacing: 4) {
                Image(systemName: self.clipping.kind.symbolName)
                    .foregroundStyle(hasImage || self.renderingMode != .fullColor ? AnyShapeStyle(.primary) : AnyShapeStyle(self.clipping.kind.color))

                Text(self.clipping.dateText)
                    .foregroundStyle(hasImage ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.caption2.weight(.medium))
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(hasImage ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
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
    }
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
        StaticConfiguration(kind: Self.kind, provider: ClipboardProvider()) { entry in
            ClipboardWidgetView(entry: entry)
        }
        .configurationDisplayName("Clipboard")
        .description("Shows your latest clippings. Tap one to copy it, or tap Save to save what you last copied. Both open Clipboard.")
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

    /// The size of the history and its newest clippings.
    static func makeEntry(completionHandler: @escaping (ClipboardEntry) -> Void)
    {
        UserDefaults.shared.registerAppDefaults()

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return completionHandler(ClipboardEntry(date: Date(), count: 0)) }

            DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
                let count = (try? PasteboardItem.historyCount(in: context)) ?? 0

                // Widgets get little memory, so only what shows is loaded.
                let fetchRequest = PasteboardItem.historyFetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
                fetchRequest.fetchLimit = maximumClippings
                // A sign-in code would stay on the Home Screen after it's deleted.
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [fetchRequest.predicate!, NSPredicate(format: "deletionDate == nil")])

                let clippings = ((try? context.fetch(fetchRequest)) ?? []).map { (item) -> WidgetClipping in
                    // Pictures are read one at a time, and only the small version stays.
                    autoreleasepool {
                        defer { context.refresh(item, mergeChanges: false) }

                        let kind = ClippingKind(item, detectsCode: false)
                        var text = item.linkURL?.absoluteString ?? item.listTitle ?? kind.title
                        var image: UIImage?

                        if let link = item.linkURL
                        {
                            let preview = LinkPreviewStore.savedPreview(for: link, maximumPixelSize: maximumPixelSize)
                            text = preview.title ?? text
                            image = preview.image
                        }
                        else if kind == .image, let data = item.preferredRepresentation?.dataValue
                        {
                            image = UIImage.thumbnail(of: data, maximumPixelSize: maximumPixelSize)
                        }

                        let title = text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        return WidgetClipping(id: item.objectID.uriRepresentation(), title: title, kind: kind, date: item.date, image: image)
                    }
                }

                DispatchQueue.main.async {
                    completionHandler(ClipboardEntry(date: Date(), count: count, clippings: clippings, pauseEndDate: UserDefaults.shared.isSavingPaused ? UserDefaults.shared.savingPauseEndDate : nil))
                }
            }
        }
    }
}

#Preview("Medium", as: .systemMedium) { ClipboardWidget() } timeline: {
    ClipboardEntry(date: .now, count: 24, clippings: WidgetClipping.samples)
    ClipboardEntry(date: .now, count: 24, clippings: WidgetClipping.samples, pauseEndDate: .now.addingTimeInterval(600))
    ClipboardEntry(date: .now, count: 0)
}

#Preview("Large", as: .systemLarge) { ClipboardWidget() } timeline: {
    ClipboardEntry(date: .now, count: 24, clippings: WidgetClipping.samples)
}

#Preview("Small", as: .systemSmall) { ClipboardWidget() } timeline: {
    ClipboardEntry(date: .now, count: 24, clippings: Array(WidgetClipping.samples.dropFirst()))
}
