//
//  WidgetIntents.swift
//  ClipboardReader
//
//  The widget's buttons, which also work as Shortcuts actions. The app and the widget both compile this file.
//

import ActivityKit
import AppIntents
import CoreData
import WidgetKit

import ClipboardKit

struct PauseSavingIntent: AppIntent
{
    static let title: LocalizedStringResource = "Pause or Resume Saving"
    static let description = IntentDescription("Stops Clipboard from saving what you copy for 10 minutes, or starts it again.")

    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult
    {
        UserDefaults.shared.setSavingPaused(!UserDefaults.shared.isSavingPaused)
        return .result()
    }
}

/// The switch in Control Center.
struct SetSavingPausedIntent: SetValueIntent
{
    static let title: LocalizedStringResource = "Pause Saving"
    static let isDiscoverable = false

    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Paused")
    var value: Bool

    func perform() async throws -> some IntentResult
    {
        UserDefaults.shared.setSavingPaused(self.value)
        return .result()
    }
}

/// The button in Control Center. The app runs this once iOS has opened it. Shortcuts has Save Clipboard instead.
struct SaveCurrentCopyIntent: AppIntent
{
    static let title: LocalizedStringResource = "Save Current Copy"
    static let isDiscoverable = false

    static var supportedModes: IntentModes { .foreground }

    static let didRequestSave = Notification.Name("SaveCurrentCopyIntentDidRequestSaveNotification")

    @MainActor func perform() async throws -> some IntentResult
    {
        NotificationCenter.default.post(name: Self.didRequestSave, object: nil)
        return .result()
    }
}

private extension UserDefaults
{
    func setSavingPaused(_ isPaused: Bool)
    {
        guard isPaused != self.isSavingPaused else { return }
        if isPaused { self.pauseSaving(until: Date().addingTimeInterval(UserDefaults.shortPause)) } else { self.resumeSaving() }

        // From Control Center this runs in the widget's process, where `reloadWidget()` does nothing.
        WidgetCenter.shared.reloadTimelines(ofKind: "ClipboardReader")
        ControlCenter.shared.reloadControls(ofKind: DatabaseManager.pauseControlKind)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), .didChangeSavingPause, nil, nil, true)
    }
}

struct TrashLatestClippingIntent: AppIntent
{
    static let title: LocalizedStringResource = "Move Latest Clipping to Trash"
    static let description = IntentDescription("Moves the clipping you saved last to Clipboard's Trash.")

    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult
    {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DatabaseManager.shared.prepare { continuation.resume(with: $0) }
        }

        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        try await context.perform {
            let fetchRequest = PasteboardItem.historyFetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
            fetchRequest.fetchLimit = 1
            // The widget leaves sign-in codes out, so this must be the one it shows first.
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [fetchRequest.predicate!, NSPredicate(format: "deletionDate == nil")])

            guard let item = try context.fetch(fetchRequest).first else { return }
            item.trashedDate = Date()
            context.transactionAuthor = Bundle.main.bundleIdentifier
            try context.save()
        }

        DatabaseManager.shared.reloadWidget()
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), .didChangePasteboard, nil, nil, true)
        return .result()
    }
}

/// The button in the Paste Stack's Live Activity. iOS runs this kind of intent in the app, which it starts if it has to.
struct ClearPasteStackIntent: LiveActivityIntent
{
    static let title: LocalizedStringResource = "Clear Paste Stack"
    static let isDiscoverable = false

    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult
    {
        PasteStack.clear()
        for activity in Activity<PasteStackAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
        return .result()
    }
}
