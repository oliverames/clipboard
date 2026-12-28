//
//  CustomFilter.swift
//  ClipboardKit
//
//  Several changes to a text, saved under one name.
//

import Foundation

public struct CustomFilter: Codable, Identifiable, Hashable
{
    public enum Step: Codable, Hashable
    {
        case transform(ClippingTransform)
        case replace(find: String, replacement: String, isPattern: Bool)
        case surround(before: String, after: String)
        /// JavaScript that gets `text` and returns the new text.
        case script(String)
    }

    public var id = UUID()
    public var name: String
    public var steps: [Step]

    public init(name: String = "", steps: [Step] = [])
    {
        self.name = name
        self.steps = steps
    }

    /// Nil if a step can't apply to what the one before it made.
    public func apply(to text: String) -> String?
    {
        self.steps.reduce(text) { (text: String?, step) in text.flatMap(step.apply(to:)) }
    }

    /// Why a script in it doesn't work on the text, if that's what stops the filter.
    public func scriptError(on text: String) -> String?
    {
        var text = text
        for step in self.steps
        {
            if case .script(let script) = step
            {
                do { text = try FilterScript.run(script, on: text) } catch { return error.localizedDescription }
            }
            else if let result = step.apply(to: text) { text = result } else { return nil }
        }
        return nil
    }
}

public extension CustomFilter
{
    private static let key = "CustomFilters"

    static var saved: [CustomFilter] {
        get { UserDefaults.shared.data(forKey: self.key).flatMap { try? JSONDecoder().decode([CustomFilter].self, from: $0) } ?? [] }
        set { UserDefaults.shared.set(try? JSONEncoder().encode(newValue), forKey: self.key) }
    }
}

public extension CustomFilter.Step
{
    /// Whether there's something to find, and a pattern or script can be read. The other steps always work.
    var isValid: Bool {
        if case .script(let script) = self { return !script.allSatisfy(\.isWhitespace) && FilterScript.syntaxError(in: script) == nil }
        guard case .replace(let find, _, let isPattern) = self else { return true }
        return !find.isEmpty && (!isPattern || (try? NSRegularExpression(pattern: find)) != nil)
    }

    func apply(to text: String) -> String?
    {
        switch self
        {
        // With nothing to clean up, the text is already what these make.
        case .transform(let transform) where [.cleanLinks, .fillPlaceholders, .stripHTML].contains(transform): return transform.apply(to: text) ?? text
        case .transform(let transform): return transform.apply(to: text)
        case .surround(let before, let after): return before + text + after
        case .script(let script): return try? FilterScript.run(script, on: text)
        case .replace(let find, _, _) where find.isEmpty: return text
        case .replace(let find, let replacement, false): return text.replacingOccurrences(of: find, with: replacement)
        case .replace(let find, let replacement, true):
            guard let expression = try? NSRegularExpression(pattern: find, options: .anchorsMatchLines) else { return nil }
            return expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
        }
    }
}
