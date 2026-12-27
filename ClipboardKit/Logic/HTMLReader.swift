//
//  HTMLReader.swift
//  ClipboardKit
//
//  Reads the text and basic styling of copied HTML. NSAttributedString's own HTML reader uses WebKit and runs the main
//  run loop until it's done, so other work starts in the middle of whatever asked for the text. When that was a list
//  updating its rows, the list updated again inside its own update, and iOS ended the app. This one only reads bytes, so
//  it's safe anywhere, on any thread.
//

import UIKit

struct HTMLReader
{
    struct Style: Equatable
    {
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var isStruck = false
        var isCode = false
        var headingLevel: Int?
        var link: URL?
    }

    struct Run: Equatable
    {
        var text: String
        var style: Style
    }

    private(set) var runs = [Run]()

    var string: String { self.runs.map(\.text).joined() }

    fileprivate struct Element
    {
        var name: String
        var style = Style()
        var keepsWhitespace = false
        var isHidden = false

        /// The number of the next item, in a numbered list.
        var nextNumber: Int?
    }

    private let bytes: [UInt8]
    private var index = 0

    private var elements = [Element(name: "")]
    private var text = [UInt8]()
    private var textStyle = Style()
    private var lastByte: UInt8?

    private var needsSpace = false
    private var needsLineBreak = false
    private var listMarker: String?

    init(data: Data)
    {
        self.init(Self.decode(data))
    }

    init(_ html: String)
    {
        self.bytes = Array(html.utf8)
        self.read()
    }

    var attributedString: NSAttributedString
    {
        let result = NSMutableAttributedString()

        for run in self.runs
        {
            let style = run.style
            var attributes: [NSAttributedString.Key: Any] = [.font: Self.font(for: style)]
            if style.isUnderlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if style.isStruck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = style.link { attributes[.link] = link }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }

        return result
    }

    private static func font(for style: Style) -> UIFont
    {
        let textStyle: UIFont.TextStyle
        switch style.headingLevel
        {
        case 1: textStyle = .title1
        case 2: textStyle = .title2
        case 3: textStyle = .title3
        default: textStyle = .body
        }

        let font = UIFont.preferredFont(forTextStyle: textStyle)
        var traits = UIFontDescriptor.SymbolicTraits()
        if style.isBold || style.headingLevel != nil { traits.insert(.traitBold) }
        if style.isItalic { traits.insert(.traitItalic) }
        if style.isCode { traits.insert(.traitMonoSpace) }

        guard !traits.isEmpty, let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: 0)
    }

    private static func decode(_ data: Data) -> String
    {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let string = String(data: data, encoding: .utf16) { return string }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }
}

// MARK: Reading

private extension HTMLReader
{
    static let blocks: Set<String> = ["address", "article", "aside", "blockquote", "body", "caption", "dd", "details", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "html", "li", "main", "nav", "ol", "p", "pre", "section", "summary", "table", "tbody", "tfoot", "thead", "tr", "ul"]
    static let emptyElements: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]

    /// What's inside these is never shown.
    static let unshownElements: Set<String> = ["script", "style", "title", "template"]

    /// Deeper than any real page. It keeps broken HTML from taking forever.
    static let maximumDepth = 256

    mutating func read()
    {
        while self.index < self.bytes.count
        {
            if self.bytes[self.index] == UInt8(ascii: "<"), self.readMarkup() { continue }
            self.readText()
        }

        self.endRun()

        // Line breaks around the outside belong to the page, not the copy.
        while let run = self.runs.first, run.text.first?.isNewline == true
        {
            self.runs[0].text.removeFirst()
            if self.runs[0].text.isEmpty { self.runs.removeFirst() }
        }

        while let run = self.runs.last, run.text.last?.isNewline == true
        {
            self.runs[self.runs.count - 1].text.removeLast()
            if self.runs[self.runs.count - 1].text.isEmpty { self.runs.removeLast() }
        }
    }

    /// Reads a tag or a comment. Returns false for a "<" that is only text.
    mutating func readMarkup() -> Bool
    {
        let start = self.index + 1
        guard start < self.bytes.count else { return false }

        switch self.bytes[start]
        {
        case UInt8(ascii: "!") where self.bytes[start...].starts(with: Array("!--".utf8)):
            self.index = self.end(of: "-->", from: start + 3)
            return true

        case UInt8(ascii: "!"), UInt8(ascii: "?"):
            self.index = self.end(of: ">", from: start)
            return true

        case UInt8(ascii: "/"):
            guard start + 1 < self.bytes.count, Self.isLetter(self.bytes[start + 1]) else { return false }
            self.index = start + 1
            let name = self.readName()
            self.index = self.end(of: ">", from: self.index)
            self.close(name)
            return true

        case let byte where Self.isLetter(byte):
            self.index = start
            let name = self.readName()
            let attributes = self.readAttributes()

            if Self.unshownElements.contains(name) { self.skipContents(of: name) }
            else { self.open(name, attributes: attributes) }
            return true

        default:
            return false
        }
    }

    mutating func readName() -> String
    {
        let start = self.index
        while self.index < self.bytes.count, !Self.isSpace(self.bytes[self.index]), ![UInt8(ascii: ">"), UInt8(ascii: "/"), UInt8(ascii: "=")].contains(self.bytes[self.index]) { self.index += 1 }
        return String(decoding: self.bytes[start..<self.index], as: UTF8.self).lowercased()
    }

    /// Reads up to the end of the tag, where a quoted value can hold a ">".
    mutating func readAttributes() -> [String: String]
    {
        var attributes = [String: String]()

        while self.index < self.bytes.count
        {
            let byte = self.bytes[self.index]
            if byte == UInt8(ascii: ">") { self.index += 1; break }
            if Self.isSpace(byte) || byte == UInt8(ascii: "/") || byte == UInt8(ascii: "=") { self.index += 1; continue }

            let name = self.readName()
            self.skipSpaces()

            var value = ""
            if self.index < self.bytes.count, self.bytes[self.index] == UInt8(ascii: "=")
            {
                self.index += 1
                self.skipSpaces()
                value = self.readAttributeValue()
            }

            if attributes[name] == nil { attributes[name] = value }
        }

        return attributes
    }

    mutating func readAttributeValue() -> String
    {
        guard self.index < self.bytes.count else { return "" }

        let quote = self.bytes[self.index]
        let isQuoted = (quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'"))
        if isQuoted { self.index += 1 }

        let start = self.index
        while self.index < self.bytes.count, isQuoted ? self.bytes[self.index] != quote : (!Self.isSpace(self.bytes[self.index]) && self.bytes[self.index] != UInt8(ascii: ">")) { self.index += 1 }

        let value = Self.decodeEntities(self.bytes[start..<self.index])
        if isQuoted, self.index < self.bytes.count { self.index += 1 }
        return String(decoding: value, as: UTF8.self)
    }

    mutating func skipSpaces()
    {
        while self.index < self.bytes.count, Self.isSpace(self.bytes[self.index]) { self.index += 1 }
    }

    mutating func skipContents(of name: String)
    {
        let closingTag = Array("</\(name)".utf8)

        while self.index < self.bytes.count
        {
            if self.bytes[self.index] == closingTag[0], self.bytes[self.index...].prefix(closingTag.count).elementsEqual(closingTag, by: { Self.lowercase($0) == $1 })
            {
                self.index = self.end(of: ">", from: self.index)
                return
            }
            self.index += 1
        }
    }

    /// Where the bytes after the next `mark` start, or the end of the HTML.
    func end(of mark: String, from start: Int) -> Int
    {
        let mark = Array(mark.utf8)
        var index = start

        while index + mark.count <= self.bytes.count
        {
            if self.bytes[index] == mark[0], self.bytes[index..<(index + mark.count)].elementsEqual(mark) { return index + mark.count }
            index += 1
        }

        return self.bytes.count
    }

    static func isLetter(_ byte: UInt8) -> Bool { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self.lowercase(byte)) }
    static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }
    static func lowercase(_ byte: UInt8) -> UInt8 { (0x41...0x5A).contains(byte) ? byte + 0x20 : byte }
}

// MARK: Elements

private extension HTMLReader
{
    var element: Element { self.elements[self.elements.count - 1] }

    mutating func open(_ name: String, attributes: [String: String])
    {
        if Self.blocks.contains(name) { self.breakLine() }

        switch name
        {
        case "br": self.addLineBreak()
        case "td", "th": self.addCellSeparator()
        case "li": self.addListMarker()
        default: break
        }

        guard !Self.emptyElements.contains(name), self.elements.count < Self.maximumDepth else { return }

        var element = self.element
        element.name = name
        element.nextNumber = (name == "ol") ? Int(attributes["start"] ?? "") ?? 1 : nil

        switch name
        {
        case "b", "strong", "th": element.style.isBold = true
        case "i", "em", "cite", "var": element.style.isItalic = true
        case "u", "ins": element.style.isUnderlined = true
        case "s", "strike", "del": element.style.isStruck = true
        case "code", "kbd", "samp", "tt": element.style.isCode = true
        case "pre": element.style.isCode = true; element.keepsWhitespace = true
        case "h1", "h2", "h3", "h4", "h5", "h6": element.style.headingLevel = name.last?.wholeNumberValue
        case "a": element.style.link = attributes["href"].flatMap { URL(string: $0) }.flatMap { $0.scheme == nil ? nil : $0 }
        default: break
        }

        if attributes["hidden"] != nil { element.isHidden = true }
        if let css = attributes["style"] { Self.apply(css, to: &element) }

        self.elements.append(element)
    }

    mutating func close(_ name: String)
    {
        if name == "br" { return self.addLineBreak() }
        if let index = self.elements.lastIndex(where: { $0.name == name }), index > 0 { self.elements.removeSubrange(index...) }
        if Self.blocks.contains(name) { self.breakLine() }
    }

    static func apply(_ css: String, to element: inout Element)
    {
        for declaration in css.lowercased().split(separator: ";")
        {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2 else { continue }
            let value = parts[1]

            switch parts[0]
            {
            case "display": if value.hasPrefix("none") { element.isHidden = true }
            case "white-space", "white-space-collapse": element.keepsWhitespace = value.hasPrefix("pre") || value.hasPrefix("break-spaces")
            case "font-weight" where value != "inherit": element.style.isBold = value.hasPrefix("bold") || (Int(value.prefix(while: \.isNumber)) ?? 0) >= 600
            case "font-style": element.style.isItalic = value.hasPrefix("italic") || value.hasPrefix("oblique")
            default: break
            }
        }
    }
}

// MARK: Text

private extension HTMLReader
{
    mutating func readText()
    {
        // The first byte can be a "<" that didn't start a tag.
        let start = self.index
        self.index += 1
        while self.index < self.bytes.count, self.bytes[self.index] != UInt8(ascii: "<") { self.index += 1 }

        guard !self.element.isHidden else { return }

        // Entities are read first, so "&#10;" collapses like any other space, as in a browser.
        let text = Self.decodeEntities(self.bytes[start..<self.index])

        guard !self.element.keepsWhitespace else {
            let text = text.contains(0x0D) ? Array(String(decoding: text, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").utf8) : text
            return self.add(text[...])
        }

        var wordStart: Int?
        for (index, byte) in text.enumerated()
        {
            if Self.isSpace(byte)
            {
                if let start = wordStart { self.add(text[start..<index]) }
                wordStart = nil
                self.needsSpace = true
            }
            else if wordStart == nil
            {
                wordStart = index
            }
        }
        if let wordStart { self.add(text[wordStart...]) }
    }

    /// Adds text after any space, line break or list marker it's waiting for.
    mutating func add(_ newText: ArraySlice<UInt8>)
    {
        guard !newText.isEmpty else { return }

        if self.needsLineBreak { self.addSeparator(0x0A) }
        self.needsLineBreak = false

        if let listMarker { self.append(ArraySlice(listMarker.utf8)) }
        else if self.needsSpace, let lastByte, !Self.isSpace(lastByte) { self.addSeparator(0x20) }
        self.listMarker = nil
        self.needsSpace = false

        self.append(newText)
    }

    mutating func append(_ newText: ArraySlice<UInt8>)
    {
        let style = self.element.style
        if style != self.textStyle
        {
            self.endRun()
            self.textStyle = style
        }

        self.text.append(contentsOf: newText)
        self.lastByte = newText.last
    }

    /// Keeps the style of the text before it, so a link doesn't start with a space.
    mutating func addSeparator(_ byte: UInt8)
    {
        self.text.append(byte)
        self.lastByte = byte
    }

    mutating func endRun()
    {
        guard !self.text.isEmpty else { return }
        self.runs.append(Run(text: String(decoding: self.text, as: UTF8.self), style: self.textStyle))
        self.text.removeAll(keepingCapacity: true)
    }

    /// Starts a new line before the next text, unless it's already on one.
    mutating func breakLine()
    {
        self.needsSpace = false
        if let lastByte, lastByte != 0x0A { self.needsLineBreak = true }
    }

    mutating func addLineBreak()
    {
        guard !self.element.isHidden else { return }
        self.needsSpace = false

        // The page's first line break is outside the copy, like its last.
        guard self.lastByte != nil else { return }
        if self.needsLineBreak { self.append([0x0A]) }
        self.needsLineBreak = false
        self.append([0x0A])
    }

    mutating func addCellSeparator()
    {
        guard !self.element.isHidden, !self.needsLineBreak, let lastByte, lastByte != 0x0A else { return }
        self.needsSpace = false
        self.append([0x09])
    }

    mutating func addListMarker()
    {
        guard !self.element.isHidden else { return }
        self.listMarker = "• "

        guard let index = self.elements.lastIndex(where: { ["ol", "ul"].contains($0.name) }), let number = self.elements[index].nextNumber else { return }
        self.elements[index].nextNumber = number &+ 1
        self.listMarker = "\(number). "
    }
}

// MARK: Entities

private extension HTMLReader
{
    /// The named characters that are common in text. Any other name stays as it was written.
    static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}",
        "shy": "\u{AD}", "zwj": "\u{200D}", "zwnj": "\u{200C}", "lrm": "\u{200E}", "rlm": "\u{200F}",
        "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•", "middot": "·", "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”",
        "bdquo": "„", "laquo": "«", "raquo": "»", "lsaquo": "‹", "rsaquo": "›", "prime": "′", "Prime": "″",
        "copy": "©", "reg": "®", "trade": "™", "sect": "§", "para": "¶", "dagger": "†", "Dagger": "‡", "deg": "°", "micro": "µ", "ordf": "ª", "ordm": "º",
        "cent": "¢", "pound": "£", "yen": "¥", "euro": "€", "curren": "¤", "iexcl": "¡", "iquest": "¿", "brvbar": "¦", "not": "¬", "macr": "¯",
        "plusmn": "±", "times": "×", "divide": "÷", "minus": "−", "frac12": "½", "frac14": "¼", "frac34": "¾", "sup1": "¹", "sup2": "²", "sup3": "³",
        "ne": "≠", "le": "≤", "ge": "≥", "asymp": "≈", "infin": "∞", "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓", "harr": "↔", "check": "✓",
        "Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä", "Aring": "Å", "AElig": "Æ", "Ccedil": "Ç", "Egrave": "È", "Eacute": "É",
        "Ecirc": "Ê", "Euml": "Ë", "Igrave": "Ì", "Iacute": "Í", "Icirc": "Î", "Iuml": "Ï", "ETH": "Ð", "Ntilde": "Ñ", "Ograve": "Ò", "Oacute": "Ó",
        "Ocirc": "Ô", "Otilde": "Õ", "Ouml": "Ö", "Oslash": "Ø", "Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü", "Yacute": "Ý", "THORN": "Þ",
        "szlig": "ß", "agrave": "à", "aacute": "á", "acirc": "â", "atilde": "ã", "auml": "ä", "aring": "å", "aelig": "æ", "ccedil": "ç", "egrave": "è",
        "eacute": "é", "ecirc": "ê", "euml": "ë", "igrave": "ì", "iacute": "í", "icirc": "î", "iuml": "ï", "eth": "ð", "ntilde": "ñ", "ograve": "ò",
        "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö", "oslash": "ø", "ugrave": "ù", "uacute": "ú", "ucirc": "û", "uuml": "ü", "yacute": "ý",
        "thorn": "þ", "yuml": "ÿ", "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š", "Yuml": "Ÿ"
    ]

    static func decodeEntities(_ bytes: ArraySlice<UInt8>) -> [UInt8]
    {
        guard bytes.contains(UInt8(ascii: "&")) else { return Array(bytes) }

        var result = [UInt8]()
        result.reserveCapacity(bytes.count)
        var index = bytes.startIndex

        while index < bytes.endIndex
        {
            // The longest name here is six letters, and the longest number eight characters with its "#x".
            if bytes[index] == UInt8(ascii: "&"),
               let end = bytes[index...].prefix(12).firstIndex(of: UInt8(ascii: ";")),
               let character = Self.character(forEntity: String(decoding: bytes[(index + 1)..<end], as: UTF8.self))
            {
                result.append(contentsOf: character.utf8)
                index = end + 1
            }
            else
            {
                result.append(bytes[index])
                index += 1
            }
        }

        return result
    }

    static func character(forEntity name: String) -> String?
    {
        guard name.hasPrefix("#") else { return self.entities[name] }

        let number = name.dropFirst()
        let value = number.first?.lowercased() == "x" ? UInt32(number.dropFirst(), radix: 16) : UInt32(number)
        guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
        return String(Character(scalar))
    }
}
