//
//  LinkCleanerTests.swift
//  ClipboardKitTests
//

import Foundation
import Testing

@testable import ClipboardKit

struct LinkCleanerTests
{
    @Test(arguments: [
        ("https://example.com/a?utm_source=x&id=5&fbclid=abc#part", "https://example.com/a?id=5#part"),
        ("https://youtu.be/abc?si=XYZ&t=42", "https://youtu.be/abc?t=42"),
        ("https://www.instagram.com/p/abc/?igsh=xyz", "https://www.instagram.com/p/abc/"),
        ("https://www.amazon.co.uk/Some-Thing/dp/B0ABC/ref=sr_1_3?crid=1&qid=2&th=1", "https://www.amazon.co.uk/Some-Thing/dp/B0ABC?th=1"),
        ("https://x.com/a/status/1?s=20&t=abc", "https://x.com/a/status/1")
    ])
    func trackersAreRemoved(_ link: String, _ cleanLink: String) throws
    {
        #expect(LinkCleaner.clean(try #require(URL(string: link))).absoluteString == cleanLink)
    }

    @Test(arguments: [
        (ClippingTransform.stripHTML, "<p>Fish &amp; <b>chips</b></p><script>x()</script><p>&#8364;5</p>", "Fish & chips\n€5"),
        (.smartPunctuation, "\"It's 5--6...\" --- ('ok')", "“It’s 5—6…” --- (‘ok’)"),
        (.singleLine, "a\r\n\n  b ", "a b"),
        (.jsonEscape, "a\"b\n/", "a\\\"b\\n/"),
        (.markdownQuote, "a\n\nb\n", "> a\n>\n> b\n"),
        (.stripMarkdown, "# Hi *you*\n\n- a\n  1. b\n\n| x | y |\n| - | - |\n|  | [z](https://a.com) |", "Hi you\n\n• a\n    1. b\n\nx\ty\n\tz"),
        (.stripMarkdown, "  2 * 3 * 4,\n\n\nsnake_case_name", "  2 * 3 * 4,\n\n\nsnake_case_name"),
        (.markdownToHTML, "1. a **b**\n\n   c\n2. `<d>`", "<ol>\n<li>a <strong>b</strong><p>c</p>\n</li>\n<li><code>&lt;d&gt;</code></li>\n</ol>"),
        (.markdownToHTML, "3. `a`\n4. Vector<String><br>", "<ol start=\"3\">\n<li><code>a</code></li>\n<li>Vector&lt;String><br></li>\n</ol>")
    ])
    func textIsTransformed(_ transform: ClippingTransform, _ text: String, _ result: String)
    {
        #expect(transform.apply(to: text) == result)
    }

    /// The same names mean something on other sites, and a signed link breaks when it changes.
    @Test(arguments: [
        "https://example.com/search?si=1&t=2&s=3&tag=news",
        "https://example.com/a?q=caf%C3%A9+au%20lait",
        "https://notamazon.com/a/ref=b",
        "https://bucket.example.com/a?utm_source=x&X-Amz-Signature=abc",
        "mailto:a@example.com?subject=utm_source"
    ])
    func otherLinksStayAsTheyAre(_ link: String) throws
    {
        #expect(LinkCleaner.clean(try #require(URL(string: link))).absoluteString == link)
    }

    @Test func linksInsideTextAreCleaned()
    {
        #expect(LinkCleaner.clean("See https://a.com/?gclid=1 and https://b.com/x?utm_medium=y&z=1.") == "See https://a.com/ and https://b.com/x?z=1.")
        #expect(LinkCleaner.clean("Nothing here: https://a.com/") == nil)
    }
}

struct ClippingTransformTests
{
    @Test func markdownSurvivesTheWayThereAndBack() throws
    {
        let text = "# Title\n\nSome **bold**, *italic* and ~~old~~ [link](https://example.com/a).\n\n- One\n    1. Two\n- Three\n\n\\# 1 \\<T>\n\n```\nlet a = 1\n\nlet b = 2\n```"
        #expect(try #require(MarkdownDocument(text)).attributedString.markdown == text)
    }

    @Test func contactsAndLinksAreExtractedOnce()
    {
        let text = "Write to ann@example.com or ann@example.com, call (802) 555-0123, see https://example.com/a."
        #expect(ClippingTransform.extractEmails.apply(to: text) == "ann@example.com")
        #expect(ClippingTransform.extractPhoneNumbers.apply(to: text) == "(802) 555-0123")
        #expect(ClippingTransform.extractLinks.apply(to: text) == "https://example.com/a")
        #expect(ClippingTransform.extractLinks.apply(to: "No links") == nil)
    }

    @Test func timesConvertBothWays()
    {
        #expect(ClippingTransform.unixTimeToDate.apply(to: "1700000000") == "2023-11-14T22:13:20Z")
        #expect(ClippingTransform.unixTimeToDate.apply(to: "1700000000000") == "2023-11-14T22:13:20Z")
        #expect(ClippingTransform.dateToUnixTime.apply(to: "2023-11-14T22:13:20Z") == "1700000000")
        #expect(ClippingTransform.unixTimeToDate.apply(to: "8025550123") == nil)
    }

    @Test func tokensAreDecoded() throws
    {
        let result = try #require(ClippingTransform.decodeJWT.apply(to: "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.c2ln"))
        #expect(result.contains("\"alg\" : \"HS256\"") && result.contains("\"sub\" : \"123\""))
        #expect(ClippingTransform.decodeJWT.apply(to: "www.example.com") == nil)
    }
}
