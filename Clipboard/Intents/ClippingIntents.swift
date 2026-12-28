//
//  ClippingIntents.swift
//  Clipboard
//
//  Shortcuts actions that search the history and change text.
//

import AppIntents
import CoreData

import ClipboardKit

struct FindClippingsIntent: AppIntent
{
    static let title: LocalizedStringResource = "Find Clippings"
    static let description = IntentDescription("Returns the text of the clippings that contain every word you give it. Without any words, it returns the first ones.")

    // As with Get Latest Clipping, never on a locked device.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Words")
    var words: String?

    @Parameter(title: "In")
    var source: ClippingSource?

    @Parameter(title: "Limit", default: 10, inclusiveRange: (1, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Find clippings with \(\.$words) in \(\.$source)") { \.$limit }
    }

    func perform() async throws -> some ReturnsValue<[String]>
    {
        guard UserDefaults.shared.allowsShortcutsHistory else { throw ClipIntentError.shortcutsAccessDisabled }

        try await DatabaseManager.shared.prepareStore()

        let (source, words, limit) = (self.source ?? .recent, self.words ?? "", self.limit)
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let texts: [String] = await context.perform {
            var texts = [String]()
            for item in source.items(limit: 2_000, in: context)
            {
                autoreleasepool {
                    if let text = item.linkURL?.absoluteString ?? item.contentText, item.contains(words: words) { texts.append(text) }

                    // Images aren't kept in memory while the rest are searched.
                    item.representations.forEach { context.refresh($0, mergeChanges: false) }
                }
                if texts.count == limit { break }
            }
            return texts
        }
        return .result(value: texts)
    }
}

struct ApplyFilterIntent: AppIntent
{
    static let title: LocalizedStringResource = "Apply Filter"
    static let description = IntentDescription("Changes text with one of Clipboard's Copy As changes or My Filters, and returns the result. It doesn't read or save any clippings.")

    @Parameter(title: "Filter")
    var filter: TextFilter

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true), inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Apply \(\.$filter) to \(\.$text)") }

    func perform() async throws -> some ReturnsValue<String>
    {
        // It may have been changed or deleted since the shortcut was made.
        guard let filter = TextFilter.all.first(where: { $0.id == self.filter.id })?.filter else { throw ClipIntentError.filterIsMissing }
        guard let result = filter.apply(to: self.text) else { throw ClipIntentError.filterDoesNotApply(reason: filter.scriptError(on: self.text)) }
        return .result(value: result)
    }
}

/// One of My Filters, or a change from Copy As.
struct TextFilter: AppEntity
{
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Filter")
    static let defaultQuery = TextFilterQuery()

    let id: String
    let name: String
    let filter: CustomFilter

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(self.name)") }

    static var all: [TextFilter] {
        CustomFilter.saved.map { TextFilter(id: $0.id.uuidString, name: $0.name, filter: $0) }
            + ClippingTransform.allCases.map { TextFilter(id: "transform." + $0.rawValue, name: $0.title, filter: CustomFilter(name: $0.title, steps: [.transform($0)])) }
    }
}

struct TextFilterQuery: EntityStringQuery
{
    func entities(for identifiers: [String]) async throws -> [TextFilter]
    {
        let filters = TextFilter.all
        return identifiers.compactMap { (id) in filters.first { $0.id == id } }
    }

    func entities(matching string: String) async throws -> [TextFilter]
    {
        TextFilter.all.filter { $0.name.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [TextFilter] { TextFilter.all }
}
