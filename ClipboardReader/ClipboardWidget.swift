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
                var entries = [entry]

                // Show when a pause ends by itself.
                if let pauseEndDate = entry.pauseEndDate, pauseEndDate < .distantFuture
                {
                    entries.append(ClipboardEntry(date: pauseEndDate, count: entry.count, lastSaved: entry.lastSaved))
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
    var lastSaved: Date? = nil
    var pauseEndDate: Date? = nil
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

                HStack(spacing: 8) {
                    self.trashButton
                    self.pauseButton
                    self.saveButton
                }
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
        if let pauseEndDate = self.entry.pauseEndDate
        {
            VStack(alignment: .leading, spacing: 0) {
                Text("Paused")
                    .fontWeight(.semibold)

                if pauseEndDate < .distantFuture
                {
                    Text("Until \(pauseEndDate, format: .dateTime.hour().minute())")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .lineLimit(1)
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
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .foregroundStyle(self.accent)
            .frame(width: 44, height: 44)
            .background(self.accent.opacity(0.16), in: .circle)
    }

    private var saveButton: some View
    {
        Link(destination: Self.appURL) {
            Label("Save", systemImage: "square.and.arrow.down")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(self.accent.opacity(0.22), in: .capsule)
        }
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
        .description("Shows how many clippings you have, and pauses saving. Tap Save to open Clipboard, which saves what you last copied.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// Reads what the widget shows from the shared store.
enum ClipboardStore
{
    /// The size of the history and its newest clipping's date.
    static func makeEntry(completionHandler: @escaping (ClipboardEntry) -> Void)
    {
        UserDefaults.shared.registerAppDefaults()

        DatabaseManager.shared.prepare { (result) in
            guard case .success = result else { return completionHandler(ClipboardEntry(date: Date(), count: 0)) }

            DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
                let items = (try? context.fetch(PasteboardItem.historyFetchRequest())) ?? []
                let lastSaved = items.map(\.date).max()

                DispatchQueue.main.async {
                    completionHandler(ClipboardEntry(date: Date(), count: items.count, lastSaved: lastSaved, pauseEndDate: UserDefaults.shared.isSavingPaused ? UserDefaults.shared.savingPauseEndDate : nil))
                }
            }
        }
    }
}
