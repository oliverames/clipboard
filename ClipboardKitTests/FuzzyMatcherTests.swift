//
//  FuzzyMatcherTests.swift
//  ClipboardKitTests
//

import XCTest
@testable import ClipboardKit

final class FuzzyMatcherTests: XCTestCase
{
    func testLettersFromDifferentWordsDoNotMatch()
    {
        XCTAssertNil(FuzzyMatcher.match("brown", in: "Bring the reports on Wednesday now"))
    }

    func testExactRunIsHighlightedOverEarlierLetters() throws
    {
        let text = "The bright, quick brown fox"
        let match = try XCTUnwrap(FuzzyMatcher.match("BROWN", in: text))
        XCTAssertEqual(match.ranges.map { String(text[$0]) }, ["brown"])
    }

    func testWordsMatchInAnyOrderAndWithMissingLetters()
    {
        XCTAssertNotNil(FuzzyMatcher.match("fox quick", in: "The quick brown fox"))
        XCTAssertNotNil(FuzzyMatcher.match("clpbrd", in: "Saved to the clipboard"))
    }
}
