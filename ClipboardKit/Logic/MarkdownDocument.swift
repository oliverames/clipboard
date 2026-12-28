//
//  MarkdownDocument.swift
//  ClipboardKit
//
//  Reads Markdown, and writes it as formatted text, plain text or HTML. Foundation does the parsing.
//

import UIKit

public struct MarkdownDocument
{
    private typealias Kind = PresentationIntent.Kind

    private struct Block
    {
        /// What the block is and what it's in, from the outside in.
        var path: [PresentationIntent.IntentType]
        var runs = [Run]()

        var kind: Kind? { self.path.last?.kind }
        var items: [PresentationIntent.IntentType] { self.path.filter { if case .listItem = $0.kind { return true } else { return false } } }
        var table: PresentationIntent.IntentType? { self.path.first { if case .table = $0.kind { return true } else { return false } } }
        var column: Int? { if case .tableCell(let column) = self.kind { return column } else { return nil } }
    }

    private struct Run
    {
        var text: String
        var intent: InlinePresentationIntent
        var link: URL?
        var image: URL?
    }

    private var blocks = [Block]()

    public init?(_ text: String)
    {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard text.utf8.count <= 500_000, let document = try? AttributedString(markdown: text, options: options) else { return nil }

        for run in document.runs
        {
            let path = Array((run.presentationIntent?.components ?? []).reversed())
            if self.blocks.isEmpty || self.blocks.last?.path != path { self.blocks.append(Block(path: path)) }

            let intent = run.inlinePresentationIntent ?? []
            let text = intent.contains(.softBreak) || intent.contains(.lineBreak) ? "\n" : String(document[run.range].characters)
            self.blocks[self.blocks.count - 1].runs.append(Run(text: text, intent: intent, link: run.link, image: run.imageURL))
        }
    }

    /// Whether the text has any formatting, and isn't only paragraphs.
    public var isFormatted: Bool {
        self.blocks.contains { (block) in
            block.path.contains { $0.kind != .paragraph } || block.runs.contains { (run) in
                !run.intent.isDisjoint(with: [.emphasized, .stronglyEmphasized, .code, .strikethrough]) || run.image != nil || (run.link != nil && run.link?.absoluteString != run.text)
            }
        }
    }

    public var plainText: String { self.attributedString.string }

    // MARK: Formatted text

    public var attributedString: NSAttributedString {
        let result = NSMutableAttributedString()
        var previous: Block?

        for block in self.blocks where block.kind != .thematicBreak
        {
            if let previous { result.append(NSAttributedString(string: self.separator(between: previous, and: block))) }

            // A list item's marker goes before its first block only.
            var prefix = ""
            if let item = block.items.last
            {
                let indentation = String(repeating: "    ", count: block.items.count - 1)
                let isContinued = previous?.items.contains { $0.identity == item.identity } == true
                prefix = indentation + (isContinued ? "    " : Self.marker(for: item, in: block.path))
            }

            let font = Self.font(for: block)
            result.append(NSAttributedString(string: prefix, attributes: [.font: font]))

            for (index, run) in block.runs.enumerated()
            {
                var text = run.text
                if case .codeBlock = block.kind, index == block.runs.count - 1, text.hasSuffix("\n") { text.removeLast() }

                var attributes: [NSAttributedString.Key: Any] = [.font: Self.font(font, with: run.intent)]
                if run.intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let link = run.link { attributes[.link] = link }
                result.append(NSAttributedString(string: text, attributes: attributes))
            }

            previous = block
        }

        return result
    }

    private func separator(between previous: Block, and block: Block) -> String
    {
        if let table = block.table, table.identity == previous.table?.identity
        {
            // Cells with nothing in them aren't in the document at all.
            let column = block.column ?? 0
            let isSameRow = previous.path.dropLast().last?.identity == block.path.dropLast().last?.identity
            return isSameRow ? String(repeating: "\t", count: max(column - (previous.column ?? 0), 1)) : "\n" + String(repeating: "\t", count: column)
        }

        if let list = block.path.first, !block.items.isEmpty, !previous.items.isEmpty, list.identity == previous.path.first?.identity { return "\n" }
        return "\n\n"
    }

    private static func marker(for item: PresentationIntent.IntentType, in path: [PresentationIntent.IntentType]) -> String
    {
        guard case .listItem(let ordinal) = item.kind, let index = path.firstIndex(of: item), index > 0, path[index - 1].kind == .orderedList else { return "• " }
        return "\(ordinal). "
    }

    private static func font(for block: Block) -> UIFont
    {
        switch block.kind
        {
        case .header(let level): return .boldSystemFont(ofSize: [28, 22, 18, 16, 15, 14][min(max(level, 1), 6) - 1])
        case .codeBlock: return .monospacedSystemFont(ofSize: 13, weight: .regular)
        default:
            let isInHeader = block.path.contains { $0.kind == .tableHeaderRow }
            return isInHeader ? .boldSystemFont(ofSize: 14) : .systemFont(ofSize: 14)
        }
    }

    private static func font(_ font: UIFont, with intent: InlinePresentationIntent) -> UIFont
    {
        var traits = font.fontDescriptor.symbolicTraits
        if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
        if intent.contains(.emphasized) { traits.insert(.traitItalic) }

        let base = intent.contains(.code) ? UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular) : font
        if intent.contains(.code) { traits.insert(.traitMonoSpace) }
        return base.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: font.pointSize) } ?? base
    }

    // MARK: HTML

    public var html: String {
        var html = ""
        var open = [PresentationIntent.IntentType]()
        var column = 0

        func close(downTo count: Int)
        {
            while open.count > count
            {
                let element = open.removeLast()
                html += Self.tags(for: element.kind, in: open.last?.kind, isFirst: true).close
            }
        }

        for block in self.blocks
        {
            var common = zip(open, block.path).prefix { $0.identity == $1.identity }.count
            if block.kind == .paragraph { common = min(common, block.path.count - 1) }
            // The first paragraph of a list item goes without a tag. Any after it need one to stay apart.
            let isFirst = common < block.path.count - 1
            close(downTo: common)

            for (index, element) in block.path.enumerated().dropFirst(common)
            {
                switch element.kind
                {
                case .tableRow, .tableHeaderRow: column = 0
                case .tableCell(let cellColumn):
                    let tags = Self.tags(for: element.kind, in: open.last?.kind, isFirst: true)
                    while column < cellColumn { html += tags.open + tags.close; column += 1 }
                    column += 1
                default: break
                }

                // A list can go on from an earlier one, with something else in between.
                if element.kind == .orderedList, index + 1 < block.path.count, case .listItem(let ordinal) = block.path[index + 1].kind, ordinal != 1
                {
                    html += "<ol start=\"\(ordinal)\">\n"
                }
                else
                {
                    html += Self.tags(for: element.kind, in: open.last?.kind, isFirst: isFirst).open
                }
                open.append(element)
            }

            guard block.kind != .thematicBreak else { continue }

            let isCode = if case .codeBlock = block.kind { true } else { false }
            html += block.runs.map { isCode ? Self.escaped($0.text) : Self.html(for: $0) }.joined()

            // Only a paragraph that got a tag closes with one.
            if block.kind == .paragraph
            {
                open.removeLast()
                html += Self.tags(for: .paragraph, in: open.last?.kind, isFirst: isFirst).close
            }
        }

        close(downTo: 0)
        return html.trimmingCharacters(in: .newlines)
    }

    private static func tags(for kind: Kind, in parent: Kind?, isFirst: Bool) -> (open: String, close: String)
    {
        switch kind
        {
        case .paragraph:
            if case .listItem = parent, isFirst { return ("", "") }
            return ("<p>", "</p>\n")
        case .header(let level): return ("<h\(level)>", "</h\(level)>\n")
        case .orderedList: return ("<ol>\n", "</ol>\n")
        case .unorderedList: return ("<ul>\n", "</ul>\n")
        case .listItem: return ("<li>", "</li>\n")
        case .codeBlock(let language): return (language.map { "<pre><code class=\"language-\(self.escaped($0))\">" } ?? "<pre><code>", "</code></pre>\n")
        case .blockQuote: return ("<blockquote>\n", "</blockquote>\n")
        case .thematicBreak: return ("<hr>\n", "")
        case .table: return ("<table>\n", "</table>\n")
        case .tableHeaderRow, .tableRow: return ("<tr>", "</tr>\n")
        case .tableCell: return parent == .tableHeaderRow ? ("<th>", "</th>") : ("<td>", "</td>")
        @unknown default: return ("", "")
        }
    }

    private static func html(for run: Run) -> String
    {
        if run.intent.contains(.lineBreak) { return "<br>\n" }
        if run.intent.contains(.inlineHTML) || run.intent.contains(.blockHTML) { return self.escapingUnknownTags(in: run.text) }

        var html = self.escaped(run.text)
        if let image = run.image { html = "<img src=\"\(self.escaped(image.absoluteString))\" alt=\"\(html)\">" }
        if run.intent.contains(.code) { html = "<code>\(html)</code>" }
        if run.intent.contains(.strikethrough) { html = "<del>\(html)</del>" }
        if run.intent.contains(.emphasized) { html = "<em>\(html)</em>" }
        if run.intent.contains(.stronglyEmphasized) { html = "<strong>\(html)</strong>" }
        if let link = run.link { html = "<a href=\"\(self.escaped(link.absoluteString))\">\(html)</a>" }
        return html
    }

    private static let knownTags: Set<String> = ["a", "abbr", "b", "blockquote", "br", "caption", "center", "cite", "code", "dd", "del", "details", "div", "dl", "dt", "em", "figcaption", "figure", "font", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "picture", "pre", "q", "s", "samp", "small", "source", "span", "strike", "strong", "sub", "summary", "sup", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "tt", "u", "ul", "var"]

    /// Markdown takes anything in angle brackets for HTML, such as the type in `Vector<String>`, which would then not show at all.
    private static func escapingUnknownTags(in text: String) -> String
    {
        text.replacing(#/<(\/?)([A-Za-z][A-Za-z0-9\-]*)?/#) { (match) in
            guard let name = match.2 else { return text[match.range.upperBound...].hasPrefix("!--") ? "<" : "&lt;" + match.1 }
            return self.knownTags.contains(name.lowercased()) ? String(match.0) : "&lt;" + match.1 + name
        }
    }

    private static func escaped(_ text: String) -> String
    {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}

public extension NSAttributedString
{
    /// The text as Markdown: headings, lists, links, bold, italics, code and struck-out text.
    var markdown: String {
        let string = self.string as NSString
        let bodySize = self.bodySize
        enum Line { case text, listItem, code, blank }
        var lines = [(text: String, kind: Line)]()

        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: [.byParagraphs]) { (substring, range, _, _) in
            guard range.length > 0, let substring, !substring.allSatisfy(\.isWhitespace) else { return lines.append(("", .blank)) }
            guard !self.isMonospaced(in: range) else { return lines.append((substring, .code)) }

            var range = range
            var prefix = ""
            var isListItem = false
            var indentation = 0

            let style = self.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let depth = style?.textLists.count ?? 0

            // The marker is part of the text, between tabs.
            if let match = substring.firstMatch(of: depth > 0 ? #/^[\t ]*([^\t\s]{1,6})\t+/# : #/^[\t ]*([•◦▪‣⁃]|\d{1,3}[.)])[\t ]+/#)
            {
                let marker = match.1
                isListItem = true
                indentation = depth > 0 ? depth - 1 : match.0.prefix { $0 == " " }.count / 4
                prefix = String(repeating: "    ", count: indentation) + (marker.first?.isNumber == true ? marker.prefix { $0.isNumber } + ". " : "- ")

                let length = String(match.0).utf16.count
                range = NSRange(location: range.location + length, length: range.length - length)
            }

            else if depth > 0
            {
                isListItem = true
                prefix = String(repeating: "    ", count: depth - 1) + "- "
            }

            var level = 0
            if !isListItem, range.length < 200
            {
                let size = (self.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)?.pointSize ?? bodySize
                level = size >= bodySize * 1.7 ? 1 : size >= bodySize * 1.4 ? 2 : size >= bodySize * 1.15 ? 3 : 0
            }
            if level > 0 { prefix = String(repeating: "#", count: level) + " " }

            // These only mean something at the start of a line.
            let content = self.inlineMarkdown(in: range, of: string, isHeading: level > 0).replacing(#/^(?=#{1,6}\s|>)/#) { _ in "\\" }
            lines.append((prefix + content, isListItem ? .listItem : .text))
        }

        // Blank lines only count inside code.
        var markdown = ""
        var previous: Line?
        var blankLines = 0

        for line in lines
        {
            guard line.kind != .blank else { blankLines += 1; continue }

            if line.kind == .code, previous == .code
            {
                markdown += String(repeating: "\n", count: blankLines + 1)
            }
            else
            {
                if previous == .code { markdown += "\n```" }
                if previous != nil { markdown += line.kind == .listItem && previous == .listItem ? "\n" : "\n\n" }
                if line.kind == .code { markdown += "```\n" }
            }

            markdown += line.text
            previous = line.kind
            blankLines = 0
        }

        return previous == .code ? markdown + "\n```" : markdown
    }

    private func isMonospaced(in range: NSRange) -> Bool
    {
        var isMonospaced = true
        self.enumerateAttribute(.font, in: range) { (font, _, stop) in
            guard (font as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) != true else { return }
            isMonospaced = false
            stop.pointee = true
        }
        return isMonospaced
    }

    /// The size most of the text has.
    private var bodySize: CGFloat {
        var lengths = [CGFloat: Int]()
        self.enumerateAttribute(.font, in: NSRange(location: 0, length: self.length)) { (font, range, _) in
            lengths[(font as? UIFont)?.pointSize ?? 12, default: 0] += range.length
        }
        return lengths.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 12
    }

    private func inlineMarkdown(in range: NSRange, of string: NSString, isHeading: Bool) -> String
    {
        // Runs that differ only in color or size are one run here, or the marks would pile up between them.
        struct Style: Equatable
        {
            var isBold = false, isItalic = false, isCode = false, isStruck = false
            var link: String?
        }
        var runs = [(style: Style, text: String)]()

        self.enumerateAttributes(in: range) { (attributes, range, _) in
            let traits = (attributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
            let style = Style(isBold: traits.contains(.traitBold) && !isHeading, isItalic: traits.contains(.traitItalic), isCode: traits.contains(.traitMonoSpace),
                              isStruck: (attributes[.strikethroughStyle] as? Int ?? 0) != 0, link: link)
            let text = string.substring(with: range).replacing("\u{2028}", with: "\n").replacing("\u{FFFC}", with: "")

            if runs.last?.style == style { runs[runs.count - 1].text += text } else { runs.append((style, text)) }
        }

        return runs.map { (style, text) in
            // Marks don't work next to a space on their inside.
            let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { return text }
            let leading = text.prefix { $0.isWhitespace }
            let trailing = String(text.reversed().prefix { $0.isWhitespace }.reversed())

            var markdown = content
            if style.isCode { markdown = content.contains("`") ? "`` \(content) ``" : "`\(content)`" }
            else { markdown = content.replacing(#/[\\`*\[\]]|(?:\b_|_\b)|<(?=[A-Za-z\/!?])/#) { "\\" + $0.output } }

            if style.isStruck { markdown = "~~\(markdown)~~" }
            if style.isItalic { markdown = "*\(markdown)*" }
            if style.isBold { markdown = "**\(markdown)**" }
            if let link = style.link { markdown = link == content ? "<\(link)>" : "[\(markdown)](\(link.replacing("(", with: "%28").replacing(")", with: "%29")))" }
            return leading + markdown + trailing
        }.joined()
    }
}
