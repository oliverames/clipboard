//
//  MistakenURLTests.swift
//  ClipboardKitTests
//

import XCTest
@testable import ClipboardKit

final class MistakenURLTests: XCTestCase
{
    func testSentenceWithAColonIsNotALink()
    {
        XCTAssertTrue(PasteboardItem.isMistakenURL(URL(string: "Note: call Sam"), madeFrom: "Note: call Sam"))
    }

    func testRealLinksAreKept()
    {
        let url = URL(string: "https://example.com/a%20b")

        XCTAssertFalse(PasteboardItem.isMistakenURL(url, madeFrom: "https://example.com/a%20b"))
        XCTAssertFalse(PasteboardItem.isMistakenURL(url, madeFrom: "An article worth reading"))
        XCTAssertFalse(PasteboardItem.isMistakenURL(url, madeFrom: nil))
    }
}
