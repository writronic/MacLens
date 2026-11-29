import CoreGraphics
import Foundation
import MacLensInterface

enum PCXPicture {
    private struct Header {
        let version: Int
        let width: Int
        let height: Int
        let bitsPerPixel: Int
        let planes: Int
        let bytesPerLine: Int
    }

    private static let headerSize = 128
    private static let vgaPaletteSize = 769
    private static let egaColors: [UInt8] = [
        0x00, 0x00, 0x00, 0x00, 0x00, 0xAA, 0x00, 0xAA, 0x00, 0x00, 0xAA, 0xAA, 0xAA, 0x00, 0x00, 0xAA, 0x00, 0xAA, 0xAA, 0x55, 0x00, 0xAA, 0xAA, 0xAA,
        0x55, 0x55, 0x55, 0x55, 0x55, 0xFF, 0x55, 0xFF, 0x55, 0x55, 0xFF, 0xFF, 0xFF, 0x55, 0x55, 0xFF, 0x55, 0xFF, 0xFF, 0xFF, 0x55, 0xFF, 0xFF, 0xFF,
    ]

    static func size(_ data: Data) throws -> CGSize {
        let info = try header(data)
        return CGSize(width: info.width, height: info.height)
    }

    static func decode(_ data: Data) throws -> CGImage {
        let info = try header(data)
        let direct = info.bitsPerPixel == 8 && info.planes == 3
        guard direct || info.bitsPerPixel * info.planes <= 8 else { throw MacLensError.unsupportedFormat }
        let scan = info.bytesPerLine * info.planes
        let total = scan * info.height
        guard total <= data.count * 32, total <= 4 * RasterPicture.maxPixels else { throw MacLensError.damaged }
        let hasVGAPalette = info.version == 5 && info.bitsPerPixel == 8 && info.planes == 1
            && data.count >= headerSize + vgaPaletteSize && data[data.count - vgaPaletteSize] == 0x0C
        let lines = try expand(data, end: hasVGAPalette ? data.count - vgaPaletteSize : data.count, total: total)
        if direct {
            return try RasterPicture.sRGB(width: info.width, height: info.height) { out in
                for row in 0..<info.height {
                    try Task.checkCancellation()
                    for column in 0..<info.width {
                        let source = row * scan + column
                        let offset = (row * info.width + column) * 4
                        out[offset] = lines[source]
                        out[offset + 1] = lines[source + info.bytesPerLine]
                        out[offset + 2] = lines[source + 2 * info.bytesPerLine]
                        out[offset + 3] = 255
                    }
                }
            }
        }
        let palette: [UInt8]
        if hasVGAPalette {
            palette = Array(data[(data.count - vgaPaletteSize + 1)...])
        } else if info.bitsPerPixel == 8 {
            palette = (0..<256).flatMap { [UInt8($0), UInt8($0), UInt8($0)] }
        } else if info.bitsPerPixel * info.planes == 1 {
            palette = [0, 0, 0, 255, 255, 255]
        } else if info.version == 0 || info.version == 3 {
            palette = egaColors
        } else {
            palette = Array(data[16..<64])
        }
        let mask = (1 << info.bitsPerPixel) - 1
        let perByte = 8 / info.bitsPerPixel
        var indices = [UInt8](repeating: 0, count: info.width * info.height)
        for row in 0..<info.height {
            try Task.checkCancellation()
            for column in 0..<info.width {
                var index = 0
                for plane in 0..<info.planes {
                    let byte = Int(lines[row * scan + plane * info.bytesPerLine + column / perByte])
                    index |= (byte >> (8 - info.bitsPerPixel * (column % perByte + 1)) & mask) << (plane * info.bitsPerPixel)
                }
                indices[row * info.width + column] = UInt8(index)
            }
        }
        return try RasterPicture.indexed(indices, width: info.width, height: info.height, stride: info.width, palette: palette)
    }

    private static func expand(_ data: Data, end: Int, total: Int) throws -> [UInt8] {
        var lines = [UInt8](repeating: 0, count: total)
        var position = headerSize
        var filled = 0
        while filled < total {
            guard position < end else { throw MacLensError.damaged }
            var count = 1
            var value = data[position]
            position += 1
            if value & 0xC0 == 0xC0 {
                count = Int(value & 0x3F)
                guard position < end else { throw MacLensError.damaged }
                value = data[position]
                position += 1
            }
            let stop = min(filled + count, total)
            while filled < stop {
                lines[filled] = value
                filled += 1
            }
        }
        return lines
    }

    private static func header(_ data: Data) throws -> Header {
        guard data.count >= headerSize, data[0] == 0x0A, data[2] == 1 else { throw MacLensError.damaged }
        let word = { (offset: Int) in Int(data[offset]) | Int(data[offset + 1]) << 8 }
        let width = word(8) - word(4) + 1
        let height = word(10) - word(6) + 1
        let bitsPerPixel = Int(data[3])
        let planes = Int(data[65])
        let bytesPerLine = word(66)
        guard [1, 2, 4, 8].contains(bitsPerPixel), planes > 0, planes <= 4 else { throw MacLensError.damaged }
        try RasterPicture.checked(width: width, height: height)
        guard bytesPerLine * 8 >= width * bitsPerPixel else { throw MacLensError.damaged }
        return Header(version: Int(data[1]), width: width, height: height, bitsPerPixel: bitsPerPixel, planes: planes, bytesPerLine: bytesPerLine)
    }
}
