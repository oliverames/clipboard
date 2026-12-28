//
//  CodeHighlighter.swift
//  Clipboard
//
//  Colors the comments, strings, numbers and keywords in copied code. It doesn't parse the code, so one set of rules
//  covers every language that `CodeDetector` knows.
//

import SwiftUI

import ClipboardKit

enum CodeHighlighter
{
    /// Coloring takes longer the longer the code is.
    static let maximumLength = 20_000

    private static let keywords: Set<String> = [
        "abstract", "actor", "and", "as", "async", "await", "boolean", "bool", "break", "case", "catch", "char", "class", "const", "constructor",
        "continue", "def", "default", "defer", "del", "do", "done", "double", "elif", "else", "elsif", "end", "enum", "esac", "except", "export", "extends",
        "extension", "false", "fi", "final", "finally", "float", "fn", "for", "foreach", "from", "func", "function", "guard", "if", "impl",
        "implements", "import", "in", "init", "int", "interface", "is", "lambda", "let", "long", "match", "mod", "module", "mut", "namespace",
        "new", "nil", "none", "not", "null", "or", "override", "package", "pass", "private", "protected", "protocol", "pub", "public", "raise",
        "repeat", "require", "return", "self", "static", "string", "struct", "super", "switch", "then", "this", "throw", "throws", "trait",
        "true", "try", "type", "typealias", "typeof", "undefined", "unless", "until", "use", "using", "var", "void", "when", "where", "while",
        "with", "yield", "select", "insert", "update", "delete", "into", "values", "join", "left", "right", "inner", "outer", "on", "group",
        "order", "by", "having", "limit", "create", "table", "alter", "drop", "set", "echo"
    ]

    static func highlight(_ code: String, language: CodeLanguage) -> AttributedString
    {
        var highlighted = AttributedString(code)
        guard code.count <= self.maximumLength else { return highlighted }

        // "#" starts a comment in some languages, a color in CSS and a directive in C and Swift.
        let usesHashComments = [CodeLanguage.python, .ruby, .shell, .yaml, .perl, .r, .elixir].contains(language)
        let usesDashComments = [CodeLanguage.sql, .haskell, .lua].contains(language)

        // Whichever starts first wins, so a keyword inside a string or comment isn't colored. The first part keeps
        // an address from looking like a comment.
        let pattern = #/\w+://\S*|(?<comment>/\*[\s\S]*?\*/|<!--[\s\S]*?-->|//[^\n]*|\#[^\n]*|--[^\n]*)|(?<string>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)|(?<number>\b(?:0x[0-9A-Fa-f]+|\d[\d_]*(?:\.\d+)?)\b)|(?<word>[A-Za-z_]\w*)/#

        var start = code.startIndex
        while start < code.endIndex, let match = code[start...].firstMatch(of: pattern)
        {
            var range = match.range
            let color: UIColor?

            if let comment = match.comment
            {
                let isOtherSymbol = (comment.hasPrefix("#") && !usesHashComments) || (comment.hasPrefix("--") && !usesDashComments)
                if isOtherSymbol { range = range.lowerBound ..< code.index(after: range.lowerBound) }
                color = isOtherSymbol ? nil : .secondaryLabel
            }
            else if match.string != nil { color = .systemRed }
            else if match.number != nil { color = .systemBlue }
            else if let word = match.word, self.keywords.contains(language == .sql ? word.lowercased() : String(word)) { color = .systemPink }
            else { color = nil }

            if let color, let highlightedRange = Range(range, in: highlighted) { highlighted[highlightedRange].foregroundColor = Color(uiColor: color) }
            start = range.upperBound
        }

        return highlighted
    }
}
