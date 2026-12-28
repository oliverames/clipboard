//
//  ClippingTransform.swift
//  ClipboardKit
//
//  Created by Oliver Ames on 10/20/26.
//

import Foundation
import CryptoKit
import UIKit

/// A one-tap text transformation that can be applied to a clipping.
public enum ClippingTransform: String, CaseIterable, Codable
{
    case uppercase
    case lowercase
    case titleCase
    case camelCase
    case snakeCase
    case kebabCase
    case prettyJSON
    case minifiedJSON
    case urlEncode
    case urlDecode
    case base64Encode
    case base64Decode
    case stripMarkdown
    case trimWhitespace
    case sortLines
    case removeDuplicateLines
    case cleanLinks
    case extractLinks
    case extractEmails
    case extractPhoneNumbers
    case unixTimeToDate
    case dateToUnixTime
    case decodeJWT
    case sha256
    case fillPlaceholders
    case singleLine
    case smartPunctuation
    case jsonEscape
    case stripHTML
    case markdownQuote

    /// A localized, human-readable name for menus and buttons.
    public var title: String
    {
        switch self
        {
        case .uppercase: return NSLocalizedString("UPPERCASE", comment: "")
        case .lowercase: return NSLocalizedString("lowercase", comment: "")
        case .titleCase: return NSLocalizedString("Title Case", comment: "")
        case .camelCase: return NSLocalizedString("camelCase", comment: "")
        case .snakeCase: return NSLocalizedString("snake_case", comment: "")
        case .kebabCase: return NSLocalizedString("kebab-case", comment: "")
        case .prettyJSON: return NSLocalizedString("Pretty JSON", comment: "")
        case .minifiedJSON: return NSLocalizedString("Minified JSON", comment: "")
        case .urlEncode: return NSLocalizedString("URL Encode", comment: "")
        case .urlDecode: return NSLocalizedString("URL Decode", comment: "")
        case .base64Encode: return NSLocalizedString("Base64 Encode", comment: "")
        case .base64Decode: return NSLocalizedString("Base64 Decode", comment: "")
        case .stripMarkdown: return NSLocalizedString("Strip Markdown", comment: "")
        case .trimWhitespace: return NSLocalizedString("Trim Whitespace", comment: "")
        case .sortLines: return NSLocalizedString("Sort Lines", comment: "")
        case .removeDuplicateLines: return NSLocalizedString("Remove Duplicate Lines", comment: "")
        case .cleanLinks: return NSLocalizedString("Clean Link", comment: "")
        case .extractLinks: return NSLocalizedString("Links Only", comment: "")
        case .extractEmails: return NSLocalizedString("Email Addresses Only", comment: "")
        case .extractPhoneNumbers: return NSLocalizedString("Phone Numbers Only", comment: "")
        case .unixTimeToDate: return NSLocalizedString("Date from Unix Time", comment: "")
        case .dateToUnixTime: return NSLocalizedString("Unix Time from Date", comment: "")
        case .decodeJWT: return NSLocalizedString("Decoded JWT", comment: "")
        case .sha256: return NSLocalizedString("SHA-256", comment: "")
        case .fillPlaceholders: return NSLocalizedString("Fill In Placeholders", comment: "")
        case .singleLine: return NSLocalizedString("Single Line", comment: "")
        case .smartPunctuation: return NSLocalizedString("Smart Punctuation", comment: "")
        case .jsonEscape: return NSLocalizedString("Escape for JSON", comment: "")
        case .stripHTML: return NSLocalizedString("Strip HTML", comment: "")
        case .markdownQuote: return NSLocalizedString("Markdown Quote", comment: "")
        }
    }

    /// Returns the transformed text, or nil if the transform can't apply to this text
    /// (such as invalid JSON, or text with no links to extract).
    public func apply(to text: String) -> String?
    {
        switch self
        {
        case .uppercase: return text.uppercased()
        case .lowercase: return text.lowercased()
        case .titleCase: return Self.titleCased(text)
        case .camelCase: return Self.camelCased(text)
        case .snakeCase: return Self.words(in: text).map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase: return Self.words(in: text).map { $0.lowercased() }.joined(separator: "-")
        case .prettyJSON: return Self.reserializedJSON(text, options: [.prettyPrinted])
        case .minifiedJSON: return Self.reserializedJSON(text, options: [])
        case .urlEncode: return text.addingPercentEncoding(withAllowedCharacters: Self.urlUnreserved)
        case .urlDecode: return text.removingPercentEncoding
        case .base64Encode: return Data(text.utf8).base64EncodedString()
        case .base64Decode: return Self.base64Decoded(text)
        case .stripMarkdown: return Self.markdownStripped(text)
        case .trimWhitespace: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .sortLines: return Self.mapLines(of: text) { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        case .removeDuplicateLines:
            return Self.mapLines(of: text) { lines in
                var seen = Set<String>()
                return lines.filter { seen.insert($0).inserted }
            }
        case .cleanLinks: return Self.isScannable(text) ? LinkCleaner.clean(text) : nil
        case .extractLinks: return Self.matches(of: .link, in: text) { $0.url?.scheme == "mailto" ? nil : $0.url?.absoluteString }
        case .extractEmails:
            return Self.matches(of: .link, in: text) { (match) in
                guard let url = match.url, url.scheme == "mailto" else { return nil }
                return URLComponents(url: url, resolvingAgainstBaseURL: false)?.path
            }
        case .extractPhoneNumbers: return Self.matches(of: .phoneNumber, in: text) { $0.phoneNumber }
        case .unixTimeToDate: return Self.date(fromUnixTime: text)?.formatted(.iso8601)
        case .dateToUnixTime:
            guard let date = try? Date(text.trimmingCharacters(in: .whitespacesAndNewlines), strategy: .iso8601) else { return nil }
            return String(Int(date.timeIntervalSince1970))
        case .decodeJWT: return Self.jwtDecoded(text)
        case .sha256: return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        case .fillPlaceholders: return Self.placeholdersFilled(in: text)
        case .singleLine: return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        case .smartPunctuation: return Self.punctuated(text)
        case .jsonEscape:
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            return (try? encoder.encode(text)).flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) }
        case .stripHTML: return Self.htmlStripped(text)
        case .markdownQuote: return Self.mapLines(of: text) { $0.map { $0.isEmpty ? ">" : "> " + $0 } }
        }
    }
}

private extension ClippingTransform
{
    /// RFC 3986 unreserved characters. Everything else is percent-encoded, including "/" and "&".
    static let urlUnreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Replaces {{date}}, {{time}}, {{uuid}} and {{clipboard}}. The clipboard is only read if the text asks for it.
    static func placeholdersFilled(in text: String) -> String?
    {
        guard text.contains("{{") else { return nil }

        let filled = text.replacing(#/\{\{\s*(date|time|uuid|clipboard)\s*\}\}/#.ignoresCase()) { (match) -> String in
            switch match.1.lowercased()
            {
            case "date": return Date().formatted(date: .abbreviated, time: .omitted)
            case "time": return Date().formatted(date: .omitted, time: .shortened)
            case "uuid": return UUID().uuidString
            default: return UIPasteboard.general.string ?? ""
            }
        }
        return filled == text ? nil : filled
    }

    /// Curls quotes, and joins dots and hyphens into an ellipsis and dashes.
    static func punctuated(_ text: String) -> String
    {
        // Three hyphens in a row are more likely a rule or Markdown than a dash.
        let text = text.replacing(#/\.{3,}|-{2,}/#) { $0.output == "..." ? "…" : $0.output == "--" ? "—" : String($0.output) }

        var result = ""
        for character in text
        {
            guard character == "\"" || character == "'" else { result.append(character); continue }

            let isOpening = result.last.map { $0.isWhitespace || "([{“‘—–-/".contains($0) } ?? true
            result.append(character == "\"" ? (isOpening ? "“" : "”") : (isOpening ? "‘" : "’"))
        }
        return result
    }

    /// The text between the tags. Nil if there are none.
    static func htmlStripped(_ text: String) -> String?
    {
        guard self.isScannable(text), text.contains(#/<\/?[a-zA-Z][^<>]*>/#) else { return nil }

        var result = text
            .replacing(#/<(script|style)\b[^>]*>.*?<\/\1\s*>/#.ignoresCase().dotMatchesNewlines(), with: "")
            .replacing(#/<!--.*?-->/#.dotMatchesNewlines(), with: "")
            .replacing(#/<br\b[^<>]*>|<\/(p|div|li|tr|h[1-6])\s*>/#.ignoresCase(), with: "\n")
            .replacing(#/<\/?[a-zA-Z][^<>]*>/#, with: "")
            .replacing(#/&#(x?)([0-9a-fA-F]{1,6});/#) { (match) in
                UInt32(match.2, radix: match.1.isEmpty ? 10 : 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.output.0)
            }

        // The ampersand goes last, so "&amp;lt;" becomes "&lt;".
        for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")]
        {
            result = result.replacing(entity, with: character)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Looking for links takes seconds in a very long text.
    static func isScannable(_ text: String) -> Bool { text.utf16.count <= 200_000 }

    /// What a data detector finds, each on its own line and only once.
    static func matches(of type: NSTextCheckingResult.CheckingType, in text: String, _ value: (NSTextCheckingResult) -> String?) -> String?
    {
        guard self.isScannable(text), let detector = try? NSDataDetector(types: type.rawValue) else { return nil }

        var seen = Set<String>()
        let values = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(value).filter { seen.insert($0).inserted }
        return values.isEmpty ? nil : values.joined(separator: "\n")
    }

    /// Takes seconds or milliseconds between 2001 and 2100. Outside that, a number is more likely something else.
    static func date(fromUnixTime text: String) -> Date?
    {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 10 || text.count == 13, text.allSatisfy(\.isASCII), let number = Double(text) else { return nil }

        let time = (text.count == 13) ? number / 1_000 : number
        return (1_000_000_000 ..< 4_102_444_800).contains(time) ? Date(timeIntervalSince1970: time) : nil
    }

    /// The header and payload. The signature isn't checked.
    static func jwtDecoded(_ text: String) -> String?
    {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }

        let objects = parts.prefix(2).compactMap { (part) -> [String: Any]? in
            let base64 = part.replacing("-", with: "+").replacing("_", with: "/")
            let padding = String(repeating: "=", count: (4 - base64.count % 4) % 4)
            return Data(base64Encoded: base64 + padding).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        guard objects.count == 2,
              let output = try? JSONSerialization.data(withJSONObject: ["header": objects[0], "payload": objects[1]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        return String(data: output, encoding: .utf8)
    }

    static func titleCased(_ text: String) -> String
    {
        var result = ""
        var startsWord = true

        for character in text
        {
            if character.isWhitespace
            {
                result.append(character)
                startsWord = true
            }
            else
            {
                result += startsWord ? character.uppercased() : character.lowercased()
                startsWord = false
            }
        }

        return result
    }

    /// Splits on anything that isn't a letter or number, and on lowercase-to-uppercase transitions ("fooBar" is two words).
    static func words(in text: String) -> [String]
    {
        var words = [String]()
        var current = ""
        var previous: Character?

        for character in text
        {
            guard character.isLetter || character.isNumber else
            {
                if !current.isEmpty { words.append(current) }
                current = ""
                previous = nil
                continue
            }

            if let previous, previous.isLowercase, character.isUppercase
            {
                words.append(current)
                current = ""
            }

            current.append(character)
            previous = character
        }

        if !current.isEmpty { words.append(current) }
        return words
    }

    static func camelCased(_ text: String) -> String
    {
        let lowered = words(in: text).map { $0.lowercased() }
        guard let first = lowered.first else { return "" }
        return first + lowered.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// Object keys come out sorted, since JSONSerialization doesn't preserve their order.
    static func reserializedJSON(_ text: String, options: JSONSerialization.WritingOptions) -> String?
    {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let output = try? JSONSerialization.data(withJSONObject: object, options: options.union([.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]))
        else { return nil }

        return String(data: output, encoding: .utf8)
    }

    /// Ignores whitespace, so Base64 wrapped across several lines still decodes. Returns nil if the result isn't UTF-8 text.
    static func base64Decoded(_ text: String) -> String?
    {
        let compact = text.filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: compact) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Strips common Markdown syntax with regular expressions: heading hashes, code fences, backticks,
    /// `*`/`_`/`~~` emphasis, and `[text](url)` links and images (keeping the text).
    /// It does not parse Markdown. Lists, blockquotes, tables, HTML, reference-style links, and emphasis spanning lines are left as written.
    static func markdownStripped(_ text: String) -> String
    {
        let rules: [(pattern: String, template: String)] = [
            ("(?m)^[ \\t]*(```|~~~)[^\\n]*\\n?", ""),
            ("!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
            ("(?m)^[ \\t]{0,3}#{1,6}[ \\t]+", ""),
            ("(`+)(.+?)\\1", "$2"),
            ("(\\*{1,3})(?=\\S)(.+?)(?<=\\S)\\1", "$2"),
            ("(?<!\\w)(_{1,3})(?=\\S)(.+?)(?<=\\S)\\1(?!\\w)", "$2"),
            ("~~(?=\\S)(.+?)(?<=\\S)~~", "$1"),
        ]

        return rules.reduce(text) { result, rule in
            result.replacingOccurrences(of: rule.pattern, with: rule.template, options: .regularExpression)
        }
    }

    /// Applies `transform` to the lines of `text`, joining them with the text's first line ending
    /// and keeping a trailing line ending only if the text had one.
    static func mapLines(of text: String, _ transform: ([String]) -> [String]) -> String
    {
        let ending = text.first(where: \.isNewline) ?? "\n"
        var lines = text.split(separator: ending, omittingEmptySubsequences: false).map(String.init)

        let hasTrailingEnding = text.last == ending
        if hasTrailingEnding { lines.removeLast() }

        return transform(lines).joined(separator: String(ending)) + (hasTrailingEnding ? String(ending) : "")
    }
}
