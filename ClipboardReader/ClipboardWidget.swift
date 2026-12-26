//
//  ClipboardWidget.swift
//  ClipboardReader
//
//  Shows the size of the clipboard history, and saves a copy whenever it runs.
//
//  The app normally has the ClipboardCapture extension read each copy. The widget is the
//  backup, because the system can run it without the app: on the widget's own schedule and
//  when its Save button is tapped. The app also asks for it if the extension won't start.
//

import WidgetKit
import SwiftUI
import UIKit
import CoreData
import AppIntents

import ClipboardKit

struct ClipboardProvider: TimelineProvider
{
    /// How soon the widget asks to run again by itself. The system allows a widget it shows often about
    /// 40 to 70 of these a day, and decides the actual time.
    private static let refreshInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> ClipboardEntry
    {
        ClipboardEntry(date: Date(), count: 24, lastSaved: Date())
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
        PasteboardCapturer.shared.capture {
            ClipboardStore.makeEntry { (entry) in
                completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(Self.refreshInterval))))
            }
        }
    }
}

/// The widget's Save button. It runs in the widget's process, so the app doesn't need to be running.
struct CaptureClipboardIntent: AppIntent
{
    static let title: LocalizedStringResource = "Save Clipboard from Widget"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult
    {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            PasteboardCapturer.shared.capture { continuation.resume() }
        }

        return .result()
    }
}

struct ClipboardEntry: TimelineEntry
{
    let date: Date
    let count: Int
    var lastSaved: Date? = nil

    /// There is a copy the widget couldn't read, usually because iOS isn't set to allow it.
    var isBlocked = false
}

struct ClipboardWidgetView: View
{
    var entry: ClipboardEntry

    @Environment(\.widgetFamily)
    private var family

    @Environment(\.widgetRenderingMode)
    private var renderingMode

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

            if self.entry.isBlocked
            {
                self.status
            }
            else
            {
                self.count
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mediumBody: some View
    {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                self.count
                Spacer(minLength: 4)
                self.badge
            }

            Spacer(minLength: 4)

            HStack(alignment: .center, spacing: 12) {
                self.status
                    .frame(maxWidth: .infinity, alignment: .leading)
                self.saveButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    @ViewBuilder
    private var status: some View
    {
        if self.entry.isBlocked
        {
            VStack(alignment: .leading, spacing: 2) {
                Text("Copy Not Saved")
                    .font(.footnote.weight(.semibold))
                Text("Check that Paste from Other Apps is set to Allow.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        }
        else if let lastSaved = self.entry.lastSaved
        {
            VStack(alignment: .leading, spacing: 0) {
                Text("Last saved")
                    .foregroundStyle(.secondary)

                // A fixed time stays correct between timeline reloads; a relative age would tick every second.
                Text(lastSaved, format: Calendar.current.isDateInToday(lastSaved) ? .dateTime.hour().minute() : .dateTime.month().day())
                    .fontWeight(.semibold)
            }
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
        }
    }

    private var compactSaveButton: some View
    {
        Button(intent: CaptureClipboardIntent()) {
            Label("Save Clipboard", systemImage: "square.and.arrow.down")
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(self.accent)
                .frame(width: 44, height: 44)
                .background(self.accent.opacity(0.16), in: .circle)
        }
        .buttonStyle(.plain)
    }

    private var saveButton: some View
    {
        Button(intent: CaptureClipboardIntent()) {
            Label("Save Clipboard", systemImage: "square.and.arrow.down")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(self.accent.opacity(0.22), in: .capsule)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
    }
}

@main
struct ClipboardWidgetBundle: WidgetBundle
{
    var body: some Widget
    {
        ClipboardWidget()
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
        .description("Saves new copies through the day, and saves one right away when you tap its button.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// Reads what the widget shows from the shared store.
enum ClipboardStore
{
    /// The size of the history, its newest clipping's date, and whether a copy is still unsaved.
    static func makeEntry(completionHandler: @escaping (ClipboardEntry) -> Void)
    {
        UserDefaults.shared.registerAppDefaults()

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return completionHandler(ClipboardEntry(date: Date(), count: 0)) }

            DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
                let items = (try? context.fetch(PasteboardItem.historyFetchRequest())) ?? []
                let lastSaved = items.map(\.date).max()

                DispatchQueue.main.async {
                    completionHandler(ClipboardEntry(date: Date(), count: items.count, lastSaved: lastSaved, isBlocked: PasteboardCapturer.shared.didFailToRead))
                }
            }
        }
    }
}
