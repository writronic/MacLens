import CoreGraphics
import Foundation
import MacLensInterface

enum XBMPicture {
    static func size(_ data: Data) throws -> CGSize {
        let (width, height) = try dimensions(String(decoding: data, as: UTF8.self))
        return CGSize(width: width, height: height)
    }

    static func decode(_ data: Data) throws -> CGImage {
        let text = String(decoding: data, as: UTF8.self)
        let (width, height) = try dimensions(text)
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else { throw MacLensError.damaged }
        let declaration = text[..<open].replacingOccurrences(of: #"/\*[\s\S]*?\*/|//.*"#, with: " ", options: .regularExpression)
            .split(separator: ";").last ?? ""
        if declaration.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).contains("short") {
            throw MacLensError.unsupportedFormat
        }
        let rowBytes = (width + 7) / 8
        guard rowBytes * height <= data.count else { throw MacLensError.damaged }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(rowBytes * height)
        for token in text[text.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let radix = token.hasPrefix("0x") || token.hasPrefix("0X") ? 16 : 10
            guard let value = UInt8(radix == 16 ? token.dropFirst(2) : token, radix: radix) else { throw MacLensError.damaged }
            bytes.append(value)
        }
        guard bytes.count >= rowBytes * height else { throw MacLensError.damaged }
        var indices = [UInt8](repeating: 0, count: width * height)
        for row in 0..<height {
            try Task.checkCancellation()
            for column in 0..<width {
                indices[row * width + column] = bytes[row * rowBytes + column / 8] >> UInt8(column % 8) & 1
            }
        }
        return try RasterPicture.indexed(indices, width: width, height: height, stride: width, palette: [255, 255, 255, 0, 0, 0])
    }

    private static func dimensions(_ text: String) throws -> (Int, Int) {
        var width: Int?
        var height: Int?
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("#define") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 3, let value = Int(parts[2]) else { continue }
            if parts[1].hasSuffix("_width") { width = value }
            if parts[1].hasSuffix("_height") { height = value }
        }
        guard let width, let height else { throw MacLensError.damaged }
        try RasterPicture.checked(width: width, height: height)
        return (width, height)
    }
}
