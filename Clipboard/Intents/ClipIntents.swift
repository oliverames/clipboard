//
//  ClipIntents.swift
//  Clipboard
//

import AppIntents
import UIKit
import UniformTypeIdentifiers

import ClipboardKit

private extension DatabaseManager
{
    func prepareStore() async throws
    {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.prepare { continuation.resume(with: $0) }
        }
    }
}

enum ClipIntentError: LocalizedError
{
    case noClippings
    case latestClippingIsNotText
    case shortcutsAccessDisabled
    case backgroundSavingOff

    var errorDescription: String? {
        switch self
        {
        case .noClippings: return NSLocalizedString("There are no clippings in Clipboard yet.", comment: "")
        case .latestClippingIsNotText: return NSLocalizedString("The latest clipping in Clipboard isn't text.", comment: "")
        case .shortcutsAccessDisabled: return NSLocalizedString("Shortcuts access is off. Turn on Allow Shortcuts Access in Clipboard's settings.", comment: "")
        case .backgroundSavingOff: return NSLocalizedString("Clipboard isn't set to save copies from a shortcut. Choose Save by Itself in Clipboard's settings.", comment: "")
        }
    }
}

struct SaveClipboardIntent: AppIntent
{
    static let title: LocalizedStringResource = "Save Clipboard"
    static let description = IntentDescription("Saves the current clipboard contents to Clipboard.")

    // Reading the clipboard requires the app to be in the foreground.
    static var supportedModes: IntentModes { .foreground }

    func perform() async throws -> some IntentResult & ProvidesDialog
    {
        try await DatabaseManager.shared.prepareStore()

        do
        {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                UIPasteboard.general.requestReadAccess {
                    DatabaseManager.shared.savePasteboard { continuation.resume(with: $0) }
                }
            }
        }
        catch PasteboardError.duplicateItem
        {
            return .result(dialog: "That clipboard item is already in Clipboard.")
        }

        return .result(dialog: "Saved the clipboard to Clipboard.")
    }
}

/// Saves what another action passes in. Unlike the app, the Shortcuts app can read the clipboard in the background,
/// so an automation can get the clipboard and hand it over here.
struct AddClippingIntent: AppIntent
{
    static let title: LocalizedStringResource = "Add Clipping"
    static let description = IntentDescription("Saves text, a link or an image to Clipboard without opening it. Use it after Get Clipboard.")

    static var supportedModes: IntentModes { .background }

    // It only adds to the history and returns nothing from it.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Content", supportedContentTypes: [.text, .url, .image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var content: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$content) to Clipboard") }

    func perform() async throws -> some IntentResult
    {
        // The copy may be the reason for the pause. With banners chosen, their notifications still start the automation,
        // so it does nothing rather than report an error for each copy.
        guard UserDefaults.shared.allowsSaving(by: .shortcut) else {
            guard UserDefaults.shared.isSavingPaused || UserDefaults.shared.backgroundSavingMethod == .banner else { throw ClipIntentError.backgroundSavingOff }
            return .result()
        }

        let startDate = Date()
        let types = self.content.availableContentTypes

        // Never the content itself, only its formats.
        CaptureLedger.shared.record(.shortcutRan, changeCount: UIPasteboard.general.changeCount, note: types.map(\.identifier).joined(separator: " "))

        try await DatabaseManager.shared.prepareStore()

        // The marks of a private copy have to stay in, so the copy is skipped below.
        var snapshot = types.map(\.identifier).filter(PrivateCopy.markers.contains).reduce(into: [String: Data]()) { $0[$1] = Data() }
        for type in types where [.text, .url, .image].contains(where: type.conforms(to:))
        {
            snapshot[type.identifier] = try? await self.content.data(contentType: type)
        }

        if snapshot.isEmpty
        {
            snapshot[(self.content.type ?? .utf8PlainText).identifier] = self.content.data
        }

        do
        {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                DatabaseManager.shared.savePasteboard(snapshot: [snapshot], isFromShortcut: true) { (result) in
                    CaptureLedger.shared.recordSave(result, changeCount: 0)
                    continuation.resume(with: result)
                }
            }
        }
        catch PasteboardError.duplicateItem
        {
            // Two notifications close together both read the newer copy.
        }
        catch PasteboardError.privateItem
        {
            // Skipped on purpose.
        }

        UserDefaults.shared.markBackgroundRead(startedAt: startDate)
        UserDefaults.shared.lastAutomaticSaveDate = startDate
        await MainActor.run {
            CopyNotifier.shared.settle(readAt: startDate)
            NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        }

        return .result()
    }
}

struct GetLatestClippingIntent: AppIntent
{
    static let title: LocalizedStringResource = "Get Latest Clipping"
    static let description = IntentDescription("Returns the most recent clipping saved in Clipboard.")

    // Clipboard history is sensitive, so this never runs on a locked device, even when an
    // unlocked Apple Watch or another remote device makes the request.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some ReturnsValue<String>
    {
        guard UserDefaults.shared.allowsShortcutsHistory else { throw ClipIntentError.shortcutsAccessDisabled }

        try await DatabaseManager.shared.prepareStore()

        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let text: String = try await context.perform {
            let fetchRequest = PasteboardItem.historyFetchRequest()
            // The history puts pinned clippings first, but the latest one is wanted here whether or not it's pinned.
            fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
            fetchRequest.fetchLimit = 1

            guard let item = try context.fetch(fetchRequest).first else { throw ClipIntentError.noClippings }
            guard let representation = item.preferredRepresentation,
                  let text = representation.stringValue ?? representation.attributedStringValue?.string ?? representation.urlValue?.absoluteString
            else { throw ClipIntentError.latestClippingIsNotText }

            return text
        }

        return .result(value: text)
    }
}

struct ClipShortcuts: AppShortcutsProvider
{
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SaveClipboardIntent(),
            phrases: ["Save my clipboard in \(.applicationName)", "Save to \(.applicationName)"],
            shortTitle: "Save Clipboard",
            systemImageName: "doc.on.clipboard"
        )
        AppShortcut(
            intent: GetLatestClippingIntent(),
            phrases: ["Get my latest clipping from \(.applicationName)"],
            shortTitle: "Latest Clipping",
            systemImageName: "doc.on.clipboard"
        )
    }
}
