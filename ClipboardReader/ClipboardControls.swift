//
//  ClipboardControls.swift
//  ClipboardReader
//
//  Controls for Control Center, the Lock Screen and the Action button.
//

import WidgetKit
import SwiftUI
import AppIntents

import ClipboardKit

/// Pauses saving before copying a password, without opening the app.
struct PauseSavingControl: ControlWidget
{
    var body: some ControlWidgetConfiguration
    {
        StaticControlConfiguration(kind: DatabaseManager.pauseControlKind, provider: Provider()) { (pauseEndDate) in
            ControlWidgetToggle("Pause Saving", isOn: pauseEndDate != nil, action: SetSavingPausedIntent()) { (isPaused) in
                // The control can outlive the pause, so it says when that ends.
                Label(isPaused ? Self.pauseText(until: pauseEndDate) : NSLocalizedString("Saving Copies", comment: ""), systemImage: isPaused ? "pause.fill" : "doc.on.clipboard")
            }
            .tint(.orange)
        }
        .displayName("Pause Saving")
        .description("Stops Clipboard from saving what you copy for 10 minutes.")
    }

    private static func pauseText(until date: Date?) -> String
    {
        // The switch shows its new state before the date is known.
        let date = date ?? Date().addingTimeInterval(UserDefaults.shortPause)
        guard date < .distantFuture else { return NSLocalizedString("Paused", comment: "") }
        return String(format: NSLocalizedString("Until %@", comment: ""), date.formatted(date: .omitted, time: .shortened))
    }

    struct Provider: ControlValueProvider
    {
        var previewValue: Date? { nil }

        func currentValue() async throws -> Date?
        {
            UserDefaults.shared.isSavingPaused ? UserDefaults.shared.savingPauseEndDate : nil
        }
    }
}

/// iOS hides the pasteboard from everything but an open app, so this opens Clipboard.
struct SaveCopyControl: ControlWidget
{
    var body: some ControlWidgetConfiguration
    {
        StaticControlConfiguration(kind: "ClipboardSaveCopy") {
            ControlWidgetButton(action: SaveCurrentCopyIntent()) {
                Label("Save Copy", systemImage: "square.and.arrow.down")
            }
        }
        .displayName("Save Current Copy")
        .description("Opens Clipboard and saves what you last copied.")
    }
}
