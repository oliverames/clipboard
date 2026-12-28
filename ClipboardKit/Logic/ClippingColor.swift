//
//  ClippingColor.swift
//  ClipboardKit
//
//  A color written as text, such as "#F5A542" or "rgb(245, 165, 66)".
//

import SwiftUI

public struct ClippingColor: Equatable
{
    /// From 0 to 1.
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity = 1.0

    /// Nil unless the text is a color and nothing else.
    public init?(_ text: String)
    {
        guard text.utf8.count <= 40 else { return nil }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if text.hasPrefix("#")
        {
            self.init(hex: String(text.dropFirst()))
        }
        else if let match = text.wholeMatch(of: #/(rgb|hsl)a?\(\s*([\d.]+)(?:deg|%)?[\s,]+([\d.]+)%?[\s,]+([\d.]+)%?(?:[\s,/]+([\d.]+)(%?))?\s*\)/#)
        {
            guard let first = Double(match.2), let second = Double(match.3), let third = Double(match.4) else { return nil }
            let opacity = match.5.flatMap { Double($0) }.map { match.6 == "%" ? $0 / 100 : $0 } ?? 1
            guard (0 ... 1).contains(opacity) else { return nil }

            if match.1 == "rgb"
            {
                // Channels can be percentages too. A percent sign at the end belongs to the opacity.
                let maximum: Double = text.contains(#/%.*[\s,\/]/#) ? 100 : 255
                guard max(first, second, third) <= maximum else { return nil }
                self.init(red: first / maximum, green: second / maximum, blue: third / maximum)
            }
            else
            {
                guard first <= 360, max(second, third) <= 100 else { return nil }
                self.init(hue: first, saturation: second / 100, lightness: third / 100)
            }
            self.opacity = opacity
        }
        else
        {
            return nil
        }
    }

    /// Colors outside the usual range are brought into it.
    init(_ color: UIColor)
    {
        var (red, green, blue, opacity) = (CGFloat(), CGFloat(), CGFloat(), CGFloat())
        color.getRed(&red, green: &green, blue: &blue, alpha: &opacity)
        self.init(red: min(max(red, 0), 1), green: min(max(green, 0), 1), blue: min(max(blue, 0), 1))
        self.opacity = opacity
    }

    private init(red: Double, green: Double, blue: Double)
    {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    private init?(hex: String)
    {
        guard hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }

        var digits = hex
        switch hex.count
        {
        case 6, 8:
            // As is "#104582", unless its digits come in pairs, as in "#112233".
            // The last two of eight are the opacity.
            let characters = Array(hex)
            guard hex.contains(where: \.isLetter) || [0, 2, 4].allSatisfy({ characters[$0] == characters[$0 + 1] }) else { return nil }
        case 3, 4:
            // "#482" is more often a number, such as an issue's.
            guard hex.contains(where: \.isLetter) else { return nil }
            digits = hex.map { "\($0)\($0)" }.joined()
        default: return nil
        }

        var values = [Double]()
        var index = digits.startIndex
        while index < digits.endIndex
        {
            let next = digits.index(index, offsetBy: 2)
            values.append(Double(UInt8(digits[index ..< next], radix: 16) ?? 0) / 255)
            index = next
        }

        (self.red, self.green, self.blue) = (values[0], values[1], values[2])
        self.opacity = values.count == 4 ? values[3] : 1
    }

    private init(hue: Double, saturation: Double, lightness: Double)
    {
        func channel(_ offset: Double) -> Double
        {
            let position = (offset + hue / 30).truncatingRemainder(dividingBy: 12)
            return lightness - saturation * min(lightness, 1 - lightness) * max(-1, min(position - 3, 9 - position, 1))
        }
        (self.red, self.green, self.blue) = (channel(0), channel(8), channel(4))
    }
}

public extension ClippingColor
{
    var color: Color { Color(.sRGB, red: self.red, green: self.green, blue: self.blue, opacity: self.opacity) }

    /// The color in every notation, for the Copy As menu.
    var notations: [(title: String, text: String)] {
        [("Hex", self.hex), ("RGB", self.rgb), ("HSL", self.hsl), ("SwiftUI", self.swiftUI)]
    }

    var hex: String {
        let channels = [self.red, self.green, self.blue] + (self.opacity < 1 ? [self.opacity] : [])
        return "#" + channels.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }

    var rgb: String {
        let channels = [self.red, self.green, self.blue].map { String(Int(($0 * 255).rounded())) }.joined(separator: ", ")
        return self.opacity < 1 ? "rgba(\(channels), \(Self.decimal(self.opacity)))" : "rgb(\(channels))"
    }

    var hsl: String {
        let (highest, lowest) = (max(self.red, self.green, self.blue), min(self.red, self.green, self.blue))
        let (range, lightness) = (highest - lowest, (highest + lowest) / 2)

        var hue = 0.0
        if range > 0
        {
            switch highest
            {
            case self.red: hue = ((self.green - self.blue) / range).truncatingRemainder(dividingBy: 6)
            case self.green: hue = (self.blue - self.red) / range + 2
            default: hue = (self.red - self.green) / range + 4
            }
            hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        }
        let saturation = range == 0 ? 0 : range / (1 - abs(2 * lightness - 1))

        let values = "\(Int(hue.rounded())), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%"
        return self.opacity < 1 ? "hsla(\(values), \(Self.decimal(self.opacity)))" : "hsl(\(values))"
    }

    var swiftUI: String {
        let channels = "red: \(Self.decimal(self.red)), green: \(Self.decimal(self.green)), blue: \(Self.decimal(self.blue))"
        return self.opacity < 1 ? "Color(\(channels), opacity: \(Self.decimal(self.opacity)))" : "Color(\(channels))"
    }

    private static func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0 ... 3)).locale(Locale(identifier: "en_US_POSIX"))) }
}

public extension PasteboardItem
{
    /// The color the clipping's text names, if that's all it is.
    var color: ClippingColor? {
        guard self.preferredRepresentation?.type.isFile == false, let text = self.contentText else { return nil }
        return ClippingColor(text)
    }
}
