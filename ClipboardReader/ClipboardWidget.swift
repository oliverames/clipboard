//
//  ClipboardWidget.swift
//  ClipboardReader
//
//  Shows the size of the clipboard history, and opens the app to save the current copy.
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

/// One of the newest clippings, as the medium widget lists it.
struct WidgetClipping: Identifiable
{
    var id: URL
    var title: String
    var kind: ClippingKind

    /// Opens the app, which copies the clipping. A widget can't write to the pasteboard itself.
    var copyURL: URL {
        var components = URLComponents(string: "clipboard://copy")!
        components.queryItems = [URLQueryItem(name: "id", value: self.id.absoluteString)]
        return components.url!
    }

    static let samples = [
        WidgetClipping(id: URL(string: "sample:1")!, title: "128 Church Street, Burlington", kind: .text),
        WidgetClipping(id: URL(string: "sample:2")!, title: "developer.apple.com/design", kind: .link),
        WidgetClipping(id: URL(string: "sample:3")!, title: "Order #48213 ships Tuesday", kind: .text)
    ]
}

struct ClipboardWidgetView: View
{
    var entry: ClipboardEntry

    @Environment(\.widgetFamily)
    private var family

    @Environment(\.widgetRenderingMode)
    private var renderingMode

    /// Opening the app saves the current copy.
    private static let appURL = URL(string: "clipboard://save")!

    private static let amber = Color(red: 0.95, green: 0.55, blue: 0.15)

    private var accent: Color { self.renderingMode == .fullColor ? Self.amber : .primary }

    var body: some View
    {
        Group {
            switch self.family
            {
            case .systemMedium: self.mediumBody
            default: self.smallBody
            }
        }
        .containerBackground(for: .widget) {
            // A warm wash matching the app icon in full color; the system supplies glass in tinted and clear modes.
            LinearGradient(colors: [Self.amber.opacity(0.22), Self.amber.opacity(0.06)], startPoint: .top, endPoint: .bottom)
        }
    }

    private var smallBody: some View
    {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                self.badge
                Spacer(minLength: 4)
                self.compactSaveButton
            }

            Spacer(minLength: 4)

            HStack(alignment: .bottom) {
                self.count
                Spacer(minLength: 4)
                self.pauseButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mediumBody: some View
    {
        HStack(spacing: 12) {
            Group {
                if self.entry.clippings.isEmpty
                {
                    VStack(alignment: .leading, spacing: 0) {
                        self.badge
                        Spacer(minLength: 4)
                        self.count
                    }
                }
                else
                {
                    // Larger text leaves room for fewer.
                    ViewThatFits(in: .vertical) {
                        self.latestClippings(limit: 3)
                        self.latestClippings(limit: 2)
                        self.latestClippings(limit: 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(spacing: 6) {
                self.saveButton
                self.pauseButton
                self.trashButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func latestClippings(limit: Int) -> some View
    {
        VStack(alignment: .leading, spacing: 0) {
            if let pauseText = self.pauseText
            {
                Text(pauseText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(self.accent)
                    .lineLimit(1)
                    .padding(.bottom, 2)
            }

            ForEach(self.entry.clippings.prefix(self.pauseText == nil ? limit : min(limit, 2))) { clipping in
                Link(destination: clipping.copyURL) {
                    HStack(spacing: 8) {
                        Image(systemName: clipping.kind.symbolName)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(self.renderingMode == .fullColor ? clipping.kind.color : .primary)
                            .frame(width: 20)
                            .accessibilityHidden(true)

                        Text(clipping.title)
                            .font(.subheadline)
                            .lineLimit(1)
                            // Hides what was copied while the phone is locked.
                            .privacySensitive()
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .accessibilityHint(Text("Copies this clipping."))
            }
        }
    }

    private var pauseText: String?
    {
        guard let pauseEndDate = self.entry.pauseEndDate else { return nil }
        guard pauseEndDate < .distantFuture else { return NSLocalizedString("Saving Is Paused", comment: "") }
        return String(format: NSLocalizedString("Paused Until %@", comment: ""), pauseEndDate.formatted(date: .omitted, time: .shortened))
    }

    private var badge: some View
    {
        Image(systemName: "doc.on.clipboard.fill")
            .font(.title3.weight(.semibold))
            .foregroundStyle(self.accent)
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    private var count: some View
    {
        VStack(alignment: .leading, spacing: 0) {
            Text(self.entry.count, format: .number)
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .contentTransition(.numericText())
                .minimumScaleFactor(0.5)
                .lineLimit(1)

            Text(self.entry.count == 1 ? "Clipping" : "Clippings")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// Tapping the small widget anywhere but its pause button opens the app, so this only shows what that does.
    private var compactSaveButton: some View
    {
        self.circleLabel("Save Clipboard", systemImage: "square.and.arrow.down")
    }

    private var pauseButton: some View
    {
        let isPaused = self.entry.pauseEndDate != nil

        return Button(intent: PauseSavingIntent()) {
            self.circleLabel(isPaused ? "Resume Saving" : "Pause Saving for 10 Minutes", systemImage: isPaused ? "play.fill" : "pause.fill")
        }
        .buttonStyle(.plain)
    }

    private var trashButton: some View
    {
        Button(intent: TrashLatestClippingIntent()) {
            self.circleLabel("Move Latest Clipping to Trash", systemImage: "trash")
        }
        .buttonStyle(.plain)
    }

    private func circleLabel(_ title: LocalizedStringKey, systemImage: String) -> some View
    {
        // Three of these fit beside the medium widget's clippings.
        let size: CGFloat = (self.family == .systemMedium) ? 38 : 44

        return Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .font(self.family == .systemMedium ? .subheadline.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(self.accent)
            .frame(width: size, height: size)
            .background(self.accent.opacity(0.16), in: .circle)
    }

    private var saveButton: some View
    {
        Link(destination: Self.appURL) {
            self.circleLabel("Save Clipboard", systemImage: "square.and.arrow.down")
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
        .description("The medium size lists your latest clippings. Tap one to copy it, or tap Save to save what you last copied. Both open Clipboard.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// Reads what the widget shows from the shared store.
enum ClipboardStore
{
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
                fetchRequest.fetchLimit = 3
                // A sign-in code would stay on the Home Screen after it's deleted.
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [fetchRequest.predicate!, NSPredicate(format: "deletionDate == nil")])

                let clippings = ((try? context.fetch(fetchRequest)) ?? []).map { (item) in
                    let kind = ClippingKind(item, detectsCode: false)
                    let text = item.linkURL?.absoluteString ?? item.contentText ?? item.filesTitle ?? kind.title
                    let title = text.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    return WidgetClipping(id: item.objectID.uriRepresentation(), title: title, kind: kind)
                }

                DispatchQueue.main.async {
                    completionHandler(ClipboardEntry(date: Date(), count: count, clippings: clippings, pauseEndDate: UserDefaults.shared.isSavingPaused ? UserDefaults.shared.savingPauseEndDate : nil))
                }
            }
        }
    }
}
