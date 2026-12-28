//
//  PasteboardFormats.swift
//  ClipboardKit
//
//  Which of a copy's formats to keep beyond the text, picture, link or document that Clipboard shows.
//

import Foundation
import UniformTypeIdentifiers

public enum PasteboardFormats
{
    /// Formats kept only to paste again can't grow the history much.
    static let maximumAdditionalSize = 1 * .bytesPerMegabyte
    static let maximumAdditionalCount = 12

    private static let plainText: Set<String> = [
        "public.utf8-plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text", "public.plain-text", "public.text",
        "com.apple.traditional-mac-plain-text"
    ]

    static func isPlainText(_ typeIdentifier: String) -> Bool { self.plainText.contains(typeIdentifier) }

    /// Files that are also text or pictures to iOS, but mean little as either.
    private static let structuredTypes: [UTType] = [.vCard, .calendarEvent, .svg]

    /// Marks, and what the pasteboard or Clipboard adds for itself.
    private static func isInternal(_ typeIdentifier: String) -> Bool
    {
        PrivateCopy.markers.contains(typeIdentifier) || ["com.oliverames.clipboard.", "com.apple.pasteboard.", "org.nspasteboard."].contains(where: typeIdentifier.hasPrefix)
    }

    private static func conforms(_ typeIdentifier: String, to types: UTType...) -> Bool
    {
        guard let type = UTType(typeIdentifier) else { return false }
        return types.contains(where: type.conforms)
    }

    static func isPicture(_ typeIdentifier: String) -> Bool
    {
        self.conforms(typeIdentifier, to: .image) && !self.conforms(typeIdentifier, to: .svg)
    }

    /// A contact, an event or a drawing, or a text file that was copied as a file. Nil when there's text or a picture to show instead.
    static func wholeFileType(in typeIdentifiers: some Collection<String>, isNamed: Bool) -> String?
    {
        let types = typeIdentifiers.filter { !self.isInternal($0) }
        guard !types.contains(where: { self.plainText.contains($0) || self.isPicture($0) || (self.conforms($0, to: .url) && !self.conforms($0, to: .fileURL)) }) else { return nil }

        let textTypes = types.filter { self.conforms($0, to: .text, .svg, .calendarEvent, .rtfd, .flatRTFD) }
        if let type = textTypes.first(where: { (type) in self.structuredTypes.contains { self.conforms(type, to: $0) } }),
           !textTypes.contains(where: { self.conforms($0, to: .rtf, .html, .rtfd, .flatRTFD) }) { return type }

        return isNamed && textTypes.count == 1 ? textTypes[0] : nil
    }

    /// The best format of something Clipboard doesn't know: one iOS can name, then an app's own.
    static func unknownFileType(in typeIdentifiers: some Collection<String>) -> String?
    {
        let types = typeIdentifiers.filter { !self.isInternal($0) && !self.plainText.contains($0) && !self.isPicture($0) && !self.conforms($0, to: .url) }

        return types.first { UTType($0)?.isDynamic == false }
            ?? types.first { UTType($0) == nil && !$0.hasPrefix("dyn.") }
            ?? types.first
    }

    /// What to read once the main formats are in. Apps paste their own formats back with nothing lost, such as a table's
    /// formulas, so those come along. If nothing else was readable, it's whatever there is.
    public static func additionalTypes(in typeIdentifiers: [String], loaded: some Collection<String>) -> [String]
    {
        guard loaded.contains(where: { !self.isInternal($0) }) else
        {
            guard PasteboardItemRepresentation.documentType(in: typeIdentifiers) == nil else { return [] } // It was too large.
            return self.unknownFileType(in: typeIdentifiers).map { [$0] } ?? []
        }

        let additional = typeIdentifiers.filter { (type) in
            // Many apps add a PDF or a picture of whatever is copied, which can be slow to make and is no use here.
            !loaded.contains(type) && !self.isInternal(type) && !self.plainText.contains(type) && !type.hasPrefix("dyn.")
                && !self.isPicture(type) && !self.conforms(type, to: .url) && PasteboardItemRepresentation.documentType(in: [type]) == nil
        }
        return Array(additional.prefix(self.maximumAdditionalCount))
    }

    /// Every format worth reading from an item, for when they all have to be asked for at once.
    static func wantedTypes(in typeIdentifiers: [String], isNamed: Bool) -> [String]
    {
        if let type = self.wholeFileType(in: typeIdentifiers, isNamed: isNamed) { return [type] }

        let richText: [UTType] = [.rtf, .html, .flatRTFD, .rtfd]
        func first(_ types: [UTType], where isWanted: (String) -> Bool = { _ in true }) -> String?
        {
            types.compactMap { (type) in typeIdentifiers.first { self.conforms($0, to: type) && isWanted($0) } }.first
        }

        let wanted = [
            first([.utf8PlainText, .plainText, .text]) { (type) in !richText.contains { self.conforms(type, to: $0) } },
            first(richText),
            first([.png, .jpeg, .image], where: self.isPicture),
            first([.fileURL, .url]),
            PasteboardItemRepresentation.documentType(in: typeIdentifiers)
        ].compactMap { $0 }
        return wanted + self.additionalTypes(in: typeIdentifiers, loaded: wanted.filter { !self.conforms($0, to: .fileURL) })
    }
}
