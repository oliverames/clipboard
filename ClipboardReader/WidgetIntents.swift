//
//  WidgetIntents.swift
//  ClipboardReader
//
//  The widget's buttons, which also work as Shortcuts actions. The app and the widget both compile this file.
//

import AppIntents
import CoreData

import ClipboardKit

struct PauseSavingIntent: AppIntent
{
    static let title: LocalizedStringResource = "Pause or Resume Saving"
    static let description = IntentDescription("Stops Clipboard from saving what you copy for 10 minutes, or starts it again.")

    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult
    {
        if UserDefaults.shared.isSavingPaused
        {
            UserDefaults.shared.resumeSaving()
        }
        else
        {
            UserDefaults.shared.pauseSaving(until: Date().addingTimeInterval(UserDefaults.shortPause))
        }

        DatabaseManager.shared.reloadWidget()
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), .didChangeSavingPause, nil, nil, true)
        return .result()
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
