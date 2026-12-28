//
//  ClipIntents.swift
//  Clipboard
//

import AppIntents
import UIKit
import UniformTypeIdentifiers

import ClipboardKit

extension DatabaseManager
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
    case fileNotRequested
    case fileTooLate
    case pasteStackIsEmpty
    case filterIsMissing
    case filterDoesNotApply(reason: String?)

    var errorDescription: String? {
        switch self
        {
        case .noClippings: return NSLocalizedString("There are no clippings in Clipboard yet.", comment: "")
        case .latestClippingIsNotText: return NSLocalizedString("The latest clipping in Clipboard isn't text.", comment: "")
        case .pasteStackIsEmpty: return NSLocalizedString("The Paste Stack is empty.", comment: "")
        case .filterIsMissing: return NSLocalizedString("This filter isn't in Clipboard any more. Choose another one.", comment: "")
        case .filterDoesNotApply(let reason): return reason ?? NSLocalizedString("This filter can't be used on this text.", comment: "")
        case .shortcutsAccessDisabled: return NSLocalizedString("Shortcuts access is off. In Clipboard's settings, open Spotlight & Shortcuts and turn on Allow Shortcuts Access.", comment: "")
        case .backgroundSavingOff: return NSLocalizedString("Clipboard isn't set to save copies from a shortcut. In Clipboard's settings, open Background Saving and choose Save by Itself.", comment: "")
        case .fileNotRequested: return NSLocalizedString("This shortcut is set up wrong. If you copied a link, Shortcuts has already opened it, which can use up a one-time link. Nothing was saved. Delete this shortcut, then add the one in Clipboard's settings.", comment: "")
        case .fileTooLate: return NSLocalizedString("Shortcuts passed on this copy too late, so nothing was saved. Copy it again, and answer within two minutes if Shortcuts asks a question. If you copied a link, the shortcut is set up wrong and Shortcuts has already opened it: delete the shortcut, then add the one in Clipboard's settings.", comment: "")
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
        catch PasteboardError.blankItem
        {
            return .result(dialog: "There was only empty text on the clipboard, so nothing was saved.")
        }

        // Felt when the Action button runs this.
        await MainActor.run { Haptics.success() }
        return .result(dialog: "Saved the clipboard to Clipboard.")
    }
}

/// What Shortcuts can pass on without opening a link. It downloads the page behind a link for any action that takes files.
@UnionValue
enum CopiedText
{
    case link(URL)
    case text(String)
    case formatted(AttributedString)
}

/// Saves what another action passes in. Unlike the app, the Shortcuts app can read the clipboard in the background,
/// so an automation can get the clipboard and hand it over here.
struct AddClippingIntent: AppIntent
{
    static let title: LocalizedStringResource = "Add Clipping"
    static let description = IntentDescription("Saves text or a link to Clipboard without opening it. Use it after Get Clipboard. Images and documents need Add Image or Formatted Text.")

    static var supportedModes: IntentModes { .background }

    // It only adds to the history and returns nothing from it.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    // Never a file, and optional because an image arrives as nothing. A required one would stop to ask for text.
    @Parameter(title: "Content", inputConnectionBehavior: .connectToPreviousIntentResult)
    var content: CopiedText?

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$content) to Clipboard") }

    // It returns nothing, because Shortcuts can ask before it lets a shortcut end with a value.
    func perform() async throws -> some IntentResult
    {
        guard try ShortcutSaving.isAllowed() else { return .result() }

        let startDate = Date()
        switch self.content
        {
        case .link(let url):
            ShortcutSaving.record("link")
            try await ShortcutSaving.save(PasteboardItemRepresentation.snapshot(of: url), startedAt: startDate)

        case .text(let text):
            ShortcutSaving.record("text")
            try await ShortcutSaving.save([UTType.utf8PlainText.identifier: Data(text.utf8)], startedAt: startDate)

        case .formatted(let text):
            ShortcutSaving.record("formatted text, words only")
            try await ShortcutSaving.save([UTType.utf8PlainText.identifier: Data(String(text.characters).utf8)], startedAt: startDate)

        case nil:
            // Nothing is marked as read, so the app counts the copy as missed.
            ShortcutSaving.record("image or other, not saved")
        }

        return .result()
    }
}

/// Tells a shortcut which of the two saving actions a copy needs, without opening a link.
struct IsImageOrFormattedTextIntent: AppIntent
{
    static let title: LocalizedStringResource = "Is Image or Formatted Text"
    static let description = IntentDescription("Checks whether a copy is an image, a document or formatted text, rather than plain text or a link. It never opens a link.")

    static var supportedModes: IntentModes { .background }
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Content", inputConnectionBehavior: .connectToPreviousIntentResult)
    var content: CopiedText?

    static var parameterSummary: some ParameterSummary { Summary("Is \(\.$content) an image or formatted text") }

    func perform() async throws -> some IntentResult & ReturnsValue<Bool>
    {
        UserDefaults.shared.hidesOldShortcutNote = true

        switch self.content
        {
        case .link, .text: return .result(value: false)
        case .formatted, nil: break
        }

        UserDefaults.shared.updateShortcutFileRequests { $0.add(Date()) }
        return .result(value: true)
    }
}

/// Saves the copies Add Clipping can't. Shortcuts opens a link to make a file of it, so this may only follow a yes from the check above.
struct AddImageOrFormattedTextIntent: AppIntent
{
    static let title: LocalizedStringResource = "Add Image or Formatted Text"
    static let description = IntentDescription("Saves images, documents or formatted text to Clipboard. Use it only inside an If action that checks Is Image or Formatted Text. Anywhere else, Shortcuts opens the links you copy.")

    static var supportedModes: IntentModes { .background }
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    // Optional because a copy replaced while Shortcuts reads it arrives as nothing. A required one would stop to ask for
    // a file, and no later copy is saved until someone answers.
    // Shortcuts passes on the first type here that the copy can become, so rich text and images come first, and any other
    // file, such as a contact or an event, comes last. The app saves those too when it reads the copy itself.
    @Parameter(title: "Content", supportedContentTypes: [.rtf, .image, .pdf, .epub, .compositeContent, .spreadsheet, .presentation, .archive, .audiovisualContent, .font, .threeDContent, .database, .vCard, .calendarEvent, .data], inputConnectionBehavior: .connectToPreviousIntentResult)
    var content: [IntentFile]?

    static var parameterSummary: some ParameterSummary { Summary("Add image or formatted text \(\.$content) to Clipboard") }

    func perform() async throws -> some IntentResult
    {
        guard try ShortcutSaving.isAllowed() else { return .result() }

        // Without a yes, the content could be a page Shortcuts just downloaded. The first time, Shortcuts asks before
        // it passes the content on, so leave time to answer. The yes stays valid until then, because a person can have
        // two copies of the shortcut, and both run for each copy.
        let requestDate: Date
        switch UserDefaults.shared.updateShortcutFileRequests({ $0.take(at: Date()) })
        {
        case .allowed(let date): requestDate = date
        case .late: throw ClipIntentError.fileTooLate
        case .notRequested: throw ClipIntentError.fileNotRequested
        }

        guard let content = self.content, !content.isEmpty else
        {
            // As in Add Clipping, the app counts the copy as missed.
            ShortcutSaving.record("nothing, not saved")
            return .result()
        }

        let snapshots = try content.compactMap(Self.snapshot)
        guard !snapshots.isEmpty else
        {
            ShortcutSaving.record("empty file, not saved · \(Self.typeNames(of: content))")
            return .result()
        }

        ShortcutSaving.record((snapshots.count == 1 ? "file" : "\(snapshots.count) files") + " · " + Self.typeNames(of: content))
        try await ShortcutSaving.save(snapshots, startedAt: requestDate)

        return .result()
    }

    /// The kinds of file for the log, never their names or what's in them.
    private static func typeNames(of files: [IntentFile]) -> String
    {
        files.prefix(5).map { self.type(of: $0).identifier }.joined(separator: ", ")
    }

    private static func type(of file: IntentFile) -> UTType
    {
        file.type ?? UTType(filenameExtension: (file.filename as NSString).pathExtension) ?? .data
    }

    /// The formats to save a file with, or nil if there's nothing in it.
    private static func snapshot(of file: IntentFile) throws -> [String: Data]?
    {
        let type = self.type(of: file)
        guard !file.data.isEmpty else { return nil }

        if type.conforms(to: .rtf)
        {
            let text = try NSAttributedString(data: file.data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
            return [type.identifier: file.data, UTType.utf8PlainText.identifier: Data(text.utf8)]
        }

        // Text and web pages have no file name to show.
        guard !type.conforms(to: .text) || type.conforms(to: .vCard) || type.conforms(to: .calendarEvent) else { return [type.identifier: file.data] }
        return [type.identifier: file.data, UTI.suggestedName: Data(file.filename.utf8)]
    }
}

/// What the saving actions share.
private enum ShortcutSaving
{
    static func isAllowed() throws -> Bool
    {
        if UserDefaults.shared.allowsSaving(by: .shortcut) { return true }

        // The copy may be the reason for the pause. With banners chosen, their notifications still start the automation,
        // so it does nothing rather than report an error for each copy.
        guard UserDefaults.shared.isSavingPaused || UserDefaults.shared.backgroundSavingMethod == .banner else { throw ClipIntentError.backgroundSavingOff }
        return false
    }

    /// Notes what kind of copy arrived, never the copy itself.
    static func record(_ kind: String)
    {
        CaptureLedger.shared.record(.shortcutRan, changeCount: UIPasteboard.general.changeCount, note: kind)
    }

    static func save(_ snapshot: [String: Data], startedAt startDate: Date) async throws
    {
        try await self.save([snapshot], startedAt: startDate)
    }

    /// - Parameter snapshots: The formats of each thing in the copy, which stay one clipping.
    static func save(_ snapshots: [[String: Data]], startedAt startDate: Date) async throws
    {
        try await DatabaseManager.shared.prepareStore()

        do
        {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                DatabaseManager.shared.savePasteboard(snapshot: snapshots, isFromShortcut: true) { (result) in
                    CaptureLedger.shared.recordSave(result, changeCount: 0)
                    continuation.resume(with: result)
                }
            }
        }
        catch let error as PasteboardError where error.isSkippedCopy
        {
            // Left out on purpose. For a duplicate, two notifications close together both read the newer copy.
        }

        UserDefaults.shared.markBackgroundRead(startedAt: startDate)
        UserDefaults.shared.markShortcutRead(startedAt: startDate, isRich: snapshots.contains { $0.keys.contains(where: UTType.isRichFormat) })
        UserDefaults.shared.lastAutomaticSaveDate = max(UserDefaults.shared.lastAutomaticSaveDate ?? .distantPast, startDate)
        await MainActor.run {
            CopyNotifier.shared.settle(readAt: startDate)
            NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil)
        }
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

struct GetNextFromPasteStackIntent: AppIntent
{
    static let title: LocalizedStringResource = "Get Next from Paste Stack"
    static let description = IntentDescription("Takes the next clipping off the Paste Stack and returns its text.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some ReturnsValue<String>
    {
        guard UserDefaults.shared.allowsShortcutsHistory else { throw ClipIntentError.shortcutsAccessDisabled }

        try await DatabaseManager.shared.prepareStore()

        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let text: String = try await context.perform {
            // Looked at first, so an image stays in the stack.
            guard let next = PasteStack.next(in: context) else { throw ClipIntentError.pasteStackIsEmpty }
            guard next.contentText != nil else { throw ClipIntentError.latestClippingIsNotText }
            guard let text = PasteStack.takeNext(in: context)?.contentText else { throw ClipIntentError.pasteStackIsEmpty }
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
