//
//  FuzzyMatcher.swift
//  ClipboardKit
//
//  Created by Oliver Ames on 10/20/26.
//

import Foundation

/// The result of a successful fuzzy match.
public struct FuzzyMatch
{
    /// Higher scores are better matches. Only comparable between matches for the same query.
    public let score: Int

    /// The matched characters of the candidate, merged into contiguous runs.
    /// These use the candidate's own indices, so they can be used to highlight it directly.
    public let ranges: [Range<String.Index>]

    public init(score: Int, ranges: [Range<String.Index>])
    {
        self.score = score
        self.ranges = ranges
    }
}

/// Matches each word of a query against a longer candidate, preferring exact runs of characters.
public enum FuzzyMatcher
{
    private static let exactPoints = 100
    private static let looseCharacterPoints = 5
    private static let wordStartBonus = 50
    private static let earlyStartBonus = 20

    /// Returns a match if every word of `query` is found in `candidate`, ignoring case and diacritics.
    ///
    /// A word is found if it appears as typed. Failing that, one word of the candidate has to start with the same
    /// character and contain the rest in order, so "clpbrd" finds "clipboard". Letters are never gathered from
    /// different words, which would match nearly any long text. An empty query matches everything with a score of 0.
    public static func match(_ query: String, in candidate: String) -> FuzzyMatch?
    {
        var ranges = [Range<String.Index>]()
        var score = 0

        for word in query.split(whereSeparator: \.isWhitespace)
        {
            guard let match = exactMatch(word, in: candidate) ?? looseMatch(word, in: candidate) else { return nil }
            ranges += match.ranges
            score += match.score
        }

        return FuzzyMatch(score: score, ranges: merged(ranges))
    }
}

private extension FuzzyMatcher
{
    static func exactMatch(_ word: Substring, in candidate: String) -> FuzzyMatch?
    {
        var firstRange: Range<String.Index>?
        var searchStart = candidate.startIndex

        while let range = candidate.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart ..< candidate.endIndex), !range.isEmpty
        {
            if startsWord(at: range.lowerBound, in: candidate)
            {
                return FuzzyMatch(score: exactPoints + wordStartBonus + earlyBonus(for: range.lowerBound, in: candidate), ranges: [range])
            }

            firstRange = firstRange ?? range
            searchStart = range.upperBound
        }

        guard let firstRange else { return nil }
        return FuzzyMatch(score: exactPoints + earlyBonus(for: firstRange.lowerBound, in: candidate), ranges: [firstRange])
    }

    static func looseMatch(_ word: Substring, in candidate: String) -> FuzzyMatch?
    {
        let needle = word.map(fold)

        // Two letters in order turn up in too many words to mean anything.
        guard needle.count > 2 else { return nil }

        for candidateWord in candidate.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        {
            guard let first = candidateWord.first, fold(first) == needle[0] else { continue }

            var ranges = [Range<String.Index>]()
            for index in candidateWord.indices where ranges.count < needle.count && fold(candidateWord[index]) == needle[ranges.count]
            {
                ranges.append(index ..< candidateWord.index(after: index))
            }

            guard ranges.count == needle.count else { continue }
            return FuzzyMatch(score: needle.count * looseCharacterPoints, ranges: ranges)
        }

        return nil
    }

    static func earlyBonus(for index: String.Index, in candidate: String) -> Int
    {
        let end = candidate.index(candidate.startIndex, offsetBy: earlyStartBonus, limitedBy: candidate.endIndex) ?? candidate.endIndex
        return index < end ? candidate.distance(from: index, to: end) : 0
    }

    /// Sorts the ranges and joins those that touch or overlap, as when two query words match the same text.
    static func merged(_ ranges: [Range<String.Index>]) -> [Range<String.Index>]
    {
        return ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { (merged, range) in
            if let last = merged.last, range.lowerBound <= last.upperBound
            {
                merged[merged.count - 1] = last.lowerBound ..< max(last.upperBound, range.upperBound)
            }
            else
            {
                merged.append(range)
            }
        }
    }

    static func fold(_ character: Character) -> String
    {
        return String(character).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// True at the start of the candidate, after a space or punctuation, or at a lowercase-to-uppercase transition.
    static func startsWord(at index: String.Index, in candidate: String) -> Bool
    {
        guard index > candidate.startIndex else { return true }

        let character = candidate[index]
        let previous = candidate[candidate.index(before: index)]
        if !previous.isLetter && !previous.isNumber { return true }
        return previous.isLowercase && character.isUppercase
    }
}
