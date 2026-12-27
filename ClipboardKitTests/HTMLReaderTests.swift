import Foundation
import Testing

@testable import ClipboardKit

struct HTMLReaderTests
{
    @Test(arguments: [
        ("<p>One</p>\n<p>Two</p>", "One\nTwo"),
        ("<div>One</div><div><br></div><div>Two<br></div>", "One\n\nTwo"),
        ("  Hello,\n   <b>big</b> <i>world</i>  ", "Hello, big world"),
        ("<ul><li>Tea</li><li><p>Milk</p></li></ul><ol start=3><li>Mix<li>Drink</ol>", "• Tea\n• Milk\n3. Mix\n4. Drink"),
        ("<table><tr><th>Day</th><th>High</th></tr>\n<tr><td>Mon</td><td>41&deg;</td></tr></table>", "Day\tHigh\nMon\t41°"),
        ("<pre>\nif a {\n    b()\n}\n</pre>", "if a {\n    b()\n}"),
        ("<div style=\"white-space: pre;\"><div><span>if a {</span></div><div><span>    b()</span></div></div>", "if a {\n    b()"),
        ("<!DOCTYPE html><head><title>Page</title><style>p > a { }</style></head><body><!--StartFragment--><a title='a > b' href=\"x\">Link</a><!--EndFragment--><script>if (a < b) { }</script>", "Link"),
        ("Fish &amp; chips &#8212; &#x1F41F; &unknown; & more", "Fish & chips — 🐟 &unknown; & more"),
        ("Seen<span style='display:none'>Unseen</span>", "Seen"),
        ("1 < 2 and <3", "1 < 2 and <3"),
        ("Cut <b>off <a href=\"https://example.com", "Cut off"),
        ("", "")
    ])
    func readsTheText(_ html: String, _ text: String)
    {
        #expect(HTMLReader(html).string == text)
    }

    @Test func keepsBasicStyling() throws
    {
        // Google Docs wraps everything in a bold tag that isn't bold.
        let runs = HTMLReader("<b style=\"font-weight:normal\">Plain <strong>bold</strong> <a href=\"https://example.com/?a=1&amp;b=2\">link</a></b>").runs

        #expect(runs.map(\.text) == ["Plain ", "bold ", "link"])
        #expect(runs.map(\.style.isBold) == [false, true, false])
        #expect(runs.last?.style.link == URL(string: "https://example.com/?a=1&b=2"))
    }

    @Test func readsOtherEncodings() throws
    {
        #expect(HTMLReader(data: Data([0x43, 0x61, 0x66, 0xE9])).string == "Café")
        #expect(HTMLReader(data: try #require("<p>Café</p>".data(using: .utf16))).string == "Café")
    }
}
