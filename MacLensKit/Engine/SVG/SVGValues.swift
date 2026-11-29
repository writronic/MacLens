import CoreGraphics
import Foundation

enum SVGLength: Sendable, Equatable {
    case user(Double)
    case percent(Double)
    case em(Double)
    case ex(Double)

    func resolved(percentOf reference: Double, fontSize: Double) -> Double {
        switch self {
        case .user(let value): value
        case .percent(let value): value / 100 * reference
        case .em(let value): value * fontSize
        case .ex(let value): value * fontSize / 2
        }
    }
}

struct SVGColor: Sendable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double
}

struct SVGAspect: Sendable, Equatable {
    var align: CGPoint?
    var slice: Bool

    static let standard = SVGAspect(align: CGPoint(x: 0.5, y: 0.5), slice: false)
}

struct SVGScanner {
    let bytes: [UInt8]
    var index = 0

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    var atEnd: Bool { index >= bytes.count }

    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func skipSpaces() {
        while let byte = peek, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C { index += 1 }
    }

    mutating func skipSeparator() {
        skipSpaces()
        if peek == UInt8(ascii: ",") { index += 1 }
        skipSpaces()
    }

    mutating func take(_ character: Unicode.Scalar) -> Bool {
        guard peek == UInt8(ascii: character) else { return false }
        index += 1
        return true
    }

    mutating func word() -> String {
        let start = index
        while let byte = peek, (byte | 0x20) >= UInt8(ascii: "a"), (byte | 0x20) <= UInt8(ascii: "z") { index += 1 }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    mutating func unit() -> String {
        take("%") ? "%" : word().lowercased()
    }

    mutating func number() -> Double? {
        let start = index
        if peek == UInt8(ascii: "+") || peek == UInt8(ascii: "-") { index += 1 }
        let whole = digits()
        var fraction = 0
        if peek == UInt8(ascii: "."), index + 1 < bytes.count, Self.isDigit(bytes[index + 1]) {
            index += 1
            fraction = digits()
        } else if whole > 0, peek == UInt8(ascii: ".") {
            index += 1
        }
        guard whole + fraction > 0 else {
            index = start
            return nil
        }
        if peek == UInt8(ascii: "e") || peek == UInt8(ascii: "E") {
            var next = index + 1
            if next < bytes.count, bytes[next] == UInt8(ascii: "+") || bytes[next] == UInt8(ascii: "-") { next += 1 }
            if next < bytes.count, Self.isDigit(bytes[next]) {
                index = next
                _ = digits()
            }
        }
        guard let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)), Self.allowed(value) else { return nil }
        return value
    }

    private mutating func digits() -> Int {
        let start = index
        while let byte = peek, Self.isDigit(byte) { index += 1 }
        return index - start
    }

    static func isDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }

    static func allowed(_ value: Double) -> Bool {
        value.isFinite && abs(value) <= SVGLimits.number
    }
}

enum SVGValues {
    static func number(_ text: String) -> Double? {
        var scanner = SVGScanner(text)
        scanner.skipSpaces()
        guard let value = scanner.number() else { return nil }
        scanner.skipSpaces()
        return scanner.atEnd ? value : nil
    }

    static func numbers(_ text: String) -> [Double]? {
        var scanner = SVGScanner(text)
        var values: [Double] = []
        scanner.skipSpaces()
        while !scanner.atEnd {
            guard let value = scanner.number() else { return nil }
            values.append(value)
            scanner.skipSeparator()
        }
        return values
    }

    static func length(_ text: String) -> SVGLength? {
        var scanner = SVGScanner(text)
        scanner.skipSpaces()
        guard let length = length(&scanner) else { return nil }
        scanner.skipSpaces()
        return scanner.atEnd ? length : nil
    }

    static func lengths(_ text: String) -> [SVGLength]? {
        var scanner = SVGScanner(text)
        var values: [SVGLength] = []
        scanner.skipSpaces()
        while !scanner.atEnd {
            guard let value = length(&scanner) else { return nil }
            values.append(value)
            scanner.skipSeparator()
        }
        return values
    }

    static func angle(_ text: String) -> Double? {
        var scanner = SVGScanner(text)
        scanner.skipSpaces()
        guard let value = scanner.number(), let degrees = degrees(value, scanner.unit()) else { return nil }
        scanner.skipSpaces()
        return scanner.atEnd ? degrees : nil
    }

    static func viewBox(_ text: String) -> CGRect? {
        guard let values = numbers(text), values.count == 4, values[2] >= 0, values[3] >= 0 else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }

    static func aspect(_ text: String) -> SVGAspect? {
        var scanner = SVGScanner(text)
        scanner.skipSpaces()
        var align = scanner.word()
        if align == "defer" {
            scanner.skipSpaces()
            align = scanner.word()
        }
        let point: CGPoint?
        if align == "none" {
            point = nil
        } else {
            let parts = [("xMin", 0.0), ("xMid", 0.5), ("xMax", 1.0)]
            let rows = [("YMin", 0.0), ("YMid", 0.5), ("YMax", 1.0)]
            guard let x = parts.first(where: { align.hasPrefix($0.0) }),
                  let y = rows.first(where: { align == x.0 + $0.0 }) else { return nil }
            point = CGPoint(x: x.1, y: y.1)
        }
        scanner.skipSpaces()
        let mode = scanner.word()
        scanner.skipSpaces()
        guard scanner.atEnd, mode == "" || mode == "meet" || mode == "slice" else { return nil }
        return SVGAspect(align: point, slice: mode == "slice")
    }

    static func transform(_ text: String) -> CGAffineTransform? {
        var scanner = SVGScanner(text)
        var result = CGAffineTransform.identity
        scanner.skipSpaces()
        if scanner.word() == "none" {
            scanner.skipSpaces()
            return scanner.atEnd ? result : nil
        }
        scanner.index = 0
        scanner.skipSeparator()
        while !scanner.atEnd {
            let name = scanner.word()
            scanner.skipSpaces()
            guard scanner.take("(") else { return nil }
            var values: [Double] = []
            scanner.skipSpaces()
            while !scanner.take(")") {
                guard let value = scanner.number() else { return nil }
                values.append(value)
                scanner.skipSeparator()
            }
            guard let step = step(name, values) else { return nil }
            result = step.concatenating(result)
            scanner.skipSeparator()
        }
        return result
    }

    static func color(_ text: String) -> SVGColor? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return text.hasPrefix("light-dark(") ? light(text) : plain(text)
    }

    private static func plain(_ text: String) -> SVGColor? {
        if text.hasPrefix("#") { return hex(text.dropFirst()) }
        if text == "transparent" { return SVGColor(red: 0, green: 0, blue: 0, alpha: 0) }
        if let value = named[text] {
            return SVGColor(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                            blue: Double(value & 0xFF) / 255, alpha: 1)
        }
        return function(text)
    }

    private static func length(_ scanner: inout SVGScanner) -> SVGLength? {
        guard let value = scanner.number() else { return nil }
        let length: SVGLength
        switch scanner.unit() {
        case "", "px": length = .user(value)
        case "pt": length = .user(value * 4 / 3)
        case "pc": length = .user(value * 16)
        case "in": length = .user(value * 96)
        case "cm": length = .user(value * 96 / 2.54)
        case "mm": length = .user(value * 96 / 25.4)
        case "em": length = .em(value)
        case "ex": length = .ex(value)
        case "%": length = .percent(value)
        default: return nil
        }
        if case .user(let user) = length, !SVGScanner.allowed(user) { return nil }
        return length
    }

    private static func degrees(_ value: Double, _ unit: String) -> Double? {
        switch unit {
        case "", "deg": value
        case "grad": value * 0.9
        case "rad": value * 180 / .pi
        case "turn": value * 360
        default: nil
        }
    }

    private static func step(_ name: String, _ values: [Double]) -> CGAffineTransform? {
        switch (name, values.count) {
        case ("matrix", 6):
            return CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
        case ("translate", 1), ("translate", 2):
            return CGAffineTransform(translationX: values[0], y: values.count == 2 ? values[1] : 0)
        case ("scale", 1), ("scale", 2):
            return CGAffineTransform(scaleX: values[0], y: values.count == 2 ? values[1] : values[0])
        case ("rotate", 1):
            return CGAffineTransform(rotationAngle: values[0] * .pi / 180)
        case ("rotate", 3):
            return CGAffineTransform(translationX: -values[1], y: -values[2])
                .concatenating(CGAffineTransform(rotationAngle: values[0] * .pi / 180))
                .concatenating(CGAffineTransform(translationX: values[1], y: values[2]))
        case ("skewX", 1):
            return CGAffineTransform(a: 1, b: 0, c: tan(values[0] * .pi / 180), d: 1, tx: 0, ty: 0)
        case ("skewY", 1):
            return CGAffineTransform(a: 1, b: tan(values[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
        default:
            return nil
        }
    }

    private static func hex(_ digits: Substring) -> SVGColor? {
        guard [3, 4, 6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        let short = digits.count <= 4
        let channels = short ? digits.count : digits.count / 2
        let width: UInt32 = short ? 4 : 8
        var parts: [Double] = []
        for place in 0..<channels {
            let raw = value >> (UInt32(channels - 1 - place) * width) & (short ? 0xF : 0xFF)
            parts.append(Double(short ? raw * 17 : raw) / 255)
        }
        return SVGColor(red: parts[0], green: parts[1], blue: parts[2], alpha: parts.count == 4 ? parts[3] : 1)
    }

    private static func light(_ text: String) -> SVGColor? {
        guard text.hasSuffix(")") else { return nil }
        let inner = text.dropFirst(11).dropLast()
        var depth = 0
        for index in inner.indices {
            switch inner[index] {
            case "(": depth += 1
            case ")":
                depth -= 1
                guard depth >= 0 else { return nil }
            case "," where depth == 0:
                let first = inner[..<index].trimmingCharacters(in: .whitespacesAndNewlines)
                let second = inner[inner.index(after: index)...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard second == "currentcolor" || plain(second) != nil else { return nil }
                return plain(first)
            default: break
            }
        }
        return nil
    }

    private static func function(_ text: String) -> SVGColor? {
        var scanner = SVGScanner(text)
        let name = scanner.word()
        guard ["rgb", "rgba", "hsl", "hsla"].contains(name), scanner.take("(") else { return nil }
        var parts: [(value: Double, unit: String)] = []
        scanner.skipSpaces()
        while !scanner.take(")") {
            guard parts.count < 4, let value = scanner.number() else { return nil }
            parts.append((value, scanner.unit()))
            scanner.skipSeparator()
            if scanner.take("/") { scanner.skipSpaces() }
        }
        scanner.skipSpaces()
        guard scanner.atEnd, parts.count == 3 || parts.count == 4 else { return nil }
        var alpha = 1.0
        if parts.count == 4 {
            guard parts[3].unit == "" || parts[3].unit == "%" else { return nil }
            alpha = min(max(parts[3].unit == "%" ? parts[3].value / 100 : parts[3].value, 0), 1)
        }
        if name.hasPrefix("rgb") {
            var channels: [Double] = []
            for part in parts.prefix(3) {
                guard part.unit == "" || part.unit == "%" else { return nil }
                channels.append(min(max(part.unit == "%" ? part.value / 100 : part.value / 255, 0), 1))
            }
            return SVGColor(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
        }
        guard let hue = degrees(parts[0].value, parts[0].unit),
              parts[1].unit == "" || parts[1].unit == "%", parts[2].unit == "" || parts[2].unit == "%" else { return nil }
        let saturation = min(max(parts[1].value, 0), 100) / 100
        let lightness = min(max(parts[2].value, 0), 100) / 100
        let turn = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let chroma = saturation * min(lightness, 1 - lightness)
        func channel(_ offset: Double) -> Double {
            let k = (offset + turn / 30).truncatingRemainder(dividingBy: 12)
            return lightness - chroma * max(-1, min(k - 3, 9 - k, 1))
        }
        return SVGColor(red: channel(0), green: channel(8), blue: channel(4), alpha: alpha)
    }

    static let named: [String: UInt32] = [
        "aliceblue": 0xF0F8FF, "antiquewhite": 0xFAEBD7, "aqua": 0x00FFFF, "aquamarine": 0x7FFFD4, "azure": 0xF0FFFF,
        "beige": 0xF5F5DC, "bisque": 0xFFE4C4, "black": 0x000000, "blanchedalmond": 0xFFEBCD, "blue": 0x0000FF,
        "blueviolet": 0x8A2BE2, "brown": 0xA52A2A, "burlywood": 0xDEB887, "cadetblue": 0x5F9EA0,
        "chartreuse": 0x7FFF00, "chocolate": 0xD2691E, "coral": 0xFF7F50, "cornflowerblue": 0x6495ED,
        "cornsilk": 0xFFF8DC, "crimson": 0xDC143C, "cyan": 0x00FFFF, "darkblue": 0x00008B, "darkcyan": 0x008B8B,
        "darkgoldenrod": 0xB8860B, "darkgray": 0xA9A9A9, "darkgreen": 0x006400, "darkgrey": 0xA9A9A9,
        "darkkhaki": 0xBDB76B, "darkmagenta": 0x8B008B, "darkolivegreen": 0x556B2F, "darkorange": 0xFF8C00,
        "darkorchid": 0x9932CC, "darkred": 0x8B0000, "darksalmon": 0xE9967A, "darkseagreen": 0x8FBC8F,
        "darkslateblue": 0x483D8B, "darkslategray": 0x2F4F4F, "darkslategrey": 0x2F4F4F, "darkturquoise": 0x00CED1,
        "darkviolet": 0x9400D3, "deeppink": 0xFF1493, "deepskyblue": 0x00BFFF, "dimgray": 0x696969,
        "dimgrey": 0x696969, "dodgerblue": 0x1E90FF, "firebrick": 0xB22222, "floralwhite": 0xFFFAF0,
        "forestgreen": 0x228B22, "fuchsia": 0xFF00FF, "gainsboro": 0xDCDCDC, "ghostwhite": 0xF8F8FF, "gold": 0xFFD700,
        "goldenrod": 0xDAA520, "gray": 0x808080, "green": 0x008000, "greenyellow": 0xADFF2F, "grey": 0x808080,
        "honeydew": 0xF0FFF0, "hotpink": 0xFF69B4, "indianred": 0xCD5C5C, "indigo": 0x4B0082, "ivory": 0xFFFFF0,
        "khaki": 0xF0E68C, "lavender": 0xE6E6FA, "lavenderblush": 0xFFF0F5, "lawngreen": 0x7CFC00,
        "lemonchiffon": 0xFFFACD, "lightblue": 0xADD8E6, "lightcoral": 0xF08080, "lightcyan": 0xE0FFFF,
        "lightgoldenrodyellow": 0xFAFAD2, "lightgray": 0xD3D3D3, "lightgreen": 0x90EE90, "lightgrey": 0xD3D3D3,
        "lightpink": 0xFFB6C1, "lightsalmon": 0xFFA07A, "lightseagreen": 0x20B2AA, "lightskyblue": 0x87CEFA,
        "lightslategray": 0x778899, "lightslategrey": 0x778899, "lightsteelblue": 0xB0C4DE, "lightyellow": 0xFFFFE0,
        "lime": 0x00FF00, "limegreen": 0x32CD32, "linen": 0xFAF0E6, "magenta": 0xFF00FF, "maroon": 0x800000,
        "mediumaquamarine": 0x66CDAA, "mediumblue": 0x0000CD, "mediumorchid": 0xBA55D3, "mediumpurple": 0x9370DB,
        "mediumseagreen": 0x3CB371, "mediumslateblue": 0x7B68EE, "mediumspringgreen": 0x00FA9A,
        "mediumturquoise": 0x48D1CC, "mediumvioletred": 0xC71585, "midnightblue": 0x191970, "mintcream": 0xF5FFFA,
        "mistyrose": 0xFFE4E1, "moccasin": 0xFFE4B5, "navajowhite": 0xFFDEAD, "navy": 0x000080, "oldlace": 0xFDF5E6,
        "olive": 0x808000, "olivedrab": 0x6B8E23, "orange": 0xFFA500, "orangered": 0xFF4500, "orchid": 0xDA70D6,
        "palegoldenrod": 0xEEE8AA, "palegreen": 0x98FB98, "paleturquoise": 0xAFEEEE, "palevioletred": 0xDB7093,
        "papayawhip": 0xFFEFD5, "peachpuff": 0xFFDAB9, "peru": 0xCD853F, "pink": 0xFFC0CB, "plum": 0xDDA0DD,
        "powderblue": 0xB0E0E6, "purple": 0x800080, "rebeccapurple": 0x663399, "red": 0xFF0000, "rosybrown": 0xBC8F8F,
        "royalblue": 0x4169E1, "saddlebrown": 0x8B4513, "salmon": 0xFA8072, "sandybrown": 0xF4A460,
        "seagreen": 0x2E8B57, "seashell": 0xFFF5EE, "sienna": 0xA0522D, "silver": 0xC0C0C0, "skyblue": 0x87CEEB,
        "slateblue": 0x6A5ACD, "slategray": 0x708090, "slategrey": 0x708090, "snow": 0xFFFAFA, "springgreen": 0x00FF7F,
        "steelblue": 0x4682B4, "tan": 0xD2B48C, "teal": 0x008080, "thistle": 0xD8BFD8, "tomato": 0xFF6347,
        "turquoise": 0x40E0D0, "violet": 0xEE82EE, "wheat": 0xF5DEB3, "white": 0xFFFFFF, "whitesmoke": 0xF5F5F5,
        "yellow": 0xFFFF00, "yellowgreen": 0x9ACD32
    ]
}
