//
//  ClippingColorTests.swift
//  ClipboardKitTests
//

import Foundation
import Testing

@testable import ClipboardKit

struct ClippingColorTests
{
    @Test(arguments: [
        ("#F5A542", "#F5A542"),
        (" #fa0 ", "#FFAA00"),
        ("#11223380", "#11223380"),
        ("rgb(245, 165, 66)", "#F5A542"),
        ("rgb(100%, 0%, 0%)", "#FF0000"),
        ("#112233", "#112233"),
        ("rgb(245 165 66 / 50%)", "#F5A54280"),
        ("hsl(120, 100%, 50%)", "#00FF00")
    ])
    func colorsAreRead(_ text: String, _ hex: String) throws
    {
        #expect(try #require(ClippingColor(text)).hex == hex)
    }

    /// Numbers of issues and orders, and colors with other words around them.
    @Test(arguments: ["#482", "#48213", "#104582", "F5A542", "rgb(300, 0, 0)", "color: #F5A542", "hsl(400, 10%, 10%)"])
    func otherTextIsNotAColor(_ text: String)
    {
        #expect(ClippingColor(text) == nil)
    }

    @Test func aColorIsWrittenInEveryNotation() throws
    {
        let color = try #require(ClippingColor("#F5A542"))
        #expect(color.rgb == "rgb(245, 165, 66)")
        #expect(color.hsl == "hsl(33, 90%, 61%)")
        #expect(color.swiftUI == "Color(red: 0.961, green: 0.647, blue: 0.259)")
    }

    /// One that never ends has to stop, even if it tries not to.
    @Test func scriptsRunAndEnd() throws
    {
        #expect(CustomFilter.Step.script("return text.split(' ').reverse().join(' ') // done").apply(to: "a b") == "b a")
        #expect(CustomFilter.Step.script("try { while (true) {} } catch { return 'x' }").apply(to: "a") == nil)
        #expect(CustomFilter.Step.script("let a = 1").apply(to: "a") == nil)
        #expect(!CustomFilter.Step.script("return (").isValid)
    }

    @Test func filtersRunTheirStepsInOrder() throws
    {
        let filter = CustomFilter(name: "Quote", steps: [.transform(.trimWhitespace), .replace(find: #"(\w+), (\w+)"#, replacement: "$2 $1", isPattern: true), .surround(before: "“", after: "”")])
        let saved = try JSONDecoder().decode(CustomFilter.self, from: JSONEncoder().encode(filter))
        #expect(saved.apply(to: "  Ames, Oliver ") == "“Oliver Ames”")
        #expect(CustomFilter(name: "", steps: [.transform(.prettyJSON), .transform(.uppercase)]).apply(to: "not JSON") == nil)
        #expect(CustomFilter(name: "", steps: [.transform(.stripHTML), .transform(.uppercase)]).apply(to: "plain") == "PLAIN")
        #expect(!CustomFilter.Step.replace(find: "(", replacement: "", isPattern: true).isValid)
    }

    @Test func placeholdersAreFilledIn() throws
    {
        let text = try #require(ClippingTransform.fillPlaceholders.apply(to: "Id {{ UUID }}, {{unknown}}"))
        #expect(text.wholeMatch(of: #/Id [0-9A-F-]{36}, \{\{unknown\}\}/#) != nil)
        #expect(ClippingTransform.fillPlaceholders.apply(to: "{{unknown}}") == nil)
    }
}
