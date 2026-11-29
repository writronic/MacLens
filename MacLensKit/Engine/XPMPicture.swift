import CoreGraphics
import Foundation
import MacLensInterface

enum XPMPicture {
    private struct Values {
        let width: Int
        let height: Int
        let colors: Int
        let charsPerPixel: Int
    }

    private static let signature = Array("/* XPM */".utf8)
    private static let maxColors = 1 << 20
    private static let keys: Set<String> = ["m", "s", "g4", "g", "c"]
    private static let preference = ["c", "g", "g4", "m", "s"]
    private static let names: [String: UInt32] = [
        "black": 0x000000, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x00FF00, "blue": 0x0000FF, "yellow": 0xFFFF00,
        "cyan": 0x00FFFF, "magenta": 0xFF00FF, "gray": 0xBEBEBE, "grey": 0xBEBEBE, "orange": 0xFFA500, "purple": 0xA020F0,
        "brown": 0xA52A2A, "pink": 0xFFC0CB,
    ]

    static func size(_ data: Data) throws -> CGSize {
        let values = try values(try literals(data, limit: 1))
        return CGSize(width: values.width, height: values.height)
    }

    static func decode(_ data: Data) throws -> CGImage {
        let strings = try literals(data, limit: Int.max)
        let info = try values(strings)
        guard strings.count >= 1 + info.colors + info.height else { throw MacLensError.damaged }
        var table: [UInt64: UInt32] = [:]
        for line in strings[1...info.colors] {
            guard line.count >= info.charsPerPixel else { throw MacLensError.damaged }
            table[symbol(line.prefix(info.charsPerPixel))] = try color(line.dropFirst(info.charsPerPixel))
        }
        return try RasterPicture.sRGB(width: info.width, height: info.height) { out in
            for row in 0..<info.height {
                try Task.checkCancellation()
                let line = strings[1 + info.colors + row]
                guard line.count >= info.width * info.charsPerPixel else { throw MacLensError.damaged }
                var start = line.startIndex
                for column in 0..<info.width {
                    let end = start + info.charsPerPixel
                    guard let rgba = table[symbol(line[start..<end])] else { throw MacLensError.damaged }
                    let offset = (row * info.width + column) * 4
                    out[offset] = UInt8(rgba >> 24)
                    out[offset + 1] = UInt8(truncatingIfNeeded: rgba >> 16)
                    out[offset + 2] = UInt8(truncatingIfNeeded: rgba >> 8)
                    out[offset + 3] = UInt8(truncatingIfNeeded: rgba)
                    start = end
                }
            }
        }
    }

    private static func values(_ strings: [ArraySlice<UInt8>]) throws -> Values {
        guard let first = strings.first else { throw MacLensError.damaged }
        let numbers = String(decoding: first, as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard numbers.count >= 4 else { throw MacLensError.damaged }
        let info = Values(width: numbers[0], height: numbers[1], colors: numbers[2], charsPerPixel: numbers[3])
        try RasterPicture.checked(width: info.width, height: info.height)
        guard info.colors > 0, info.colors <= maxColors, info.charsPerPixel > 0, info.charsPerPixel <= 8 else { throw MacLensError.damaged }
        return info
    }

    private static func literals(_ data: Data, limit: Int) throws -> [ArraySlice<UInt8>] {
        let bytes = Array(data)
        guard let start = bytes.firstIndex(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }),
              bytes[start...].starts(with: signature) else { throw MacLensError.damaged }
        var strings: [ArraySlice<UInt8>] = []
        var position = start + signature.count
        while position < bytes.count, strings.count < limit {
            if bytes[position] == 0x2F, position + 1 < bytes.count, bytes[position + 1] == 0x2A {
                position += 2
                while position + 1 < bytes.count, !(bytes[position] == 0x2A && bytes[position + 1] == 0x2F) { position += 1 }
                position += 2
            } else if bytes[position] == 0x22 {
                let begin = position + 1
                position = begin
                while position < bytes.count, bytes[position] != 0x22 { position += bytes[position] == 0x5C ? 2 : 1 }
                guard position < bytes.count else { throw MacLensError.damaged }
                strings.append(bytes[begin..<position])
                position += 1
            } else {
                position += 1
            }
        }
        return strings
    }

    private static func symbol(_ characters: ArraySlice<UInt8>) -> UInt64 {
        characters.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func color(_ definition: ArraySlice<UInt8>) throws -> UInt32 {
        let words = String(decoding: definition, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init)
        var values: [String: String] = [:]
        var key: String?
        for word in words {
            if keys.contains(word) {
                key = word
                values[word] = ""
            } else if let key {
                values[key] = values[key].map { $0.isEmpty ? word : $0 + " " + word }
            }
        }
        guard let chosen = preference.compactMap({ values[$0] }).first(where: { !$0.isEmpty }) else { throw MacLensError.damaged }
        let name = chosen.lowercased()
        if name == "none" { return 0 }
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            guard digits.count % 3 == 0, (1...4).contains(digits.count / 3) else { throw MacLensError.damaged }
            let width = digits.count / 3
            let channels = (0..<3).map { channel -> UInt32? in
                let start = digits.index(digits.startIndex, offsetBy: channel * width)
                guard let value = UInt32(digits[start..<digits.index(start, offsetBy: width)], radix: 16) else { return nil }
                let top = UInt32(1 << (width * 4)) - 1
                return (value * 255 + top / 2) / top
            }
            guard let red = channels[0], let green = channels[1], let blue = channels[2] else { throw MacLensError.damaged }
            return red << 24 | green << 16 | blue << 8 | 0xFF
        }
        if let level = ["gray", "grey"].compactMap({ name.hasPrefix($0) ? Int(name.dropFirst($0.count)) : nil }).first, (0...100).contains(level) {
            let grey = UInt32((level * 255 + 50) / 100)
            return grey << 24 | grey << 16 | grey << 8 | 0xFF
        }
        let rgb = names[name] ?? 0x808080
        return rgb << 8 | 0xFF
    }
}
