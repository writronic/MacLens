import CoreGraphics
import Foundation
import MacLensInterface

enum CUTPicture {
    private static let headerSize = 6
    private static let paletteHeaderSize = 40
    private static let paletteBlock = 512

    static func size(_ data: Data) throws -> CGSize {
        let (width, height) = try dimensions(data)
        return CGSize(width: width, height: height)
    }

    static func decode(_ data: Data, palette file: Data?) throws -> CGImage {
        let (width, height) = try dimensions(data)
        guard data.count - headerSize >= height * 2, width * height <= data.count * 64 else { throw MacLensError.damaged }
        var indices = [UInt8](repeating: 0, count: width * height)
        var position = headerSize
        for row in 0..<height {
            try Task.checkCancellation()
            guard position + 2 <= data.count else { throw MacLensError.damaged }
            let end = position + 2 + (Int(data[position]) | Int(data[position + 1]) << 8)
            guard end <= data.count else { throw MacLensError.damaged }
            position += 2
            var column = 0
            while position < end {
                let code = data[position]
                position += 1
                let count = Int(code & 0x7F)
                if count == 0 { break }
                if code & 0x80 != 0 {
                    guard position < end else { throw MacLensError.damaged }
                    let value = data[position]
                    position += 1
                    for _ in 0..<count {
                        if column < width { indices[row * width + column] = value }
                        column += 1
                    }
                } else {
                    guard position + count <= end else { throw MacLensError.damaged }
                    for offset in 0..<count {
                        if column < width { indices[row * width + column] = data[position + offset] }
                        column += 1
                    }
                    position += count
                }
            }
            position = end
        }
        return try RasterPicture.indexed(indices, width: width, height: height, stride: width, palette: colors(file))
    }

    private static let grey: [UInt8] = (0..<256).flatMap { [UInt8($0), UInt8($0), UInt8($0)] }

    private static func colors(_ file: Data?) -> [UInt8] {
        guard let file, file.count >= paletteHeaderSize, file[0] == 0x41, file[1] == 0x48, file[6] == 0x0A, file[7] == 0 else { return grey }
        func word(_ at: Int) -> Int { Int(file[at]) | Int(file[at + 1]) << 8 }
        let maxima = (0..<3).map { word(0x0E + $0 * 2) == 0 ? 255 : word(0x0E + $0 * 2) }
        var colors: [UInt8] = []
        var position = paletteHeaderSize
        for _ in 0...min(word(0x0C), 255) {
            if position % paletteBlock > paletteBlock - 6 { position += paletteBlock - position % paletteBlock }
            guard position + 6 <= file.count else { return grey }
            for channel in 0..<3 {
                colors.append(UInt8(min(255, (word(position + channel * 2) * 255 + maxima[channel] / 2) / maxima[channel])))
            }
            position += 6
        }
        return colors
    }

    private static func dimensions(_ data: Data) throws -> (Int, Int) {
        guard data.count >= headerSize, data[4] == 0, data[5] == 0 else { throw MacLensError.damaged }
        let width = Int(data[0]) | Int(data[1]) << 8
        let height = Int(data[2]) | Int(data[3]) << 8
        try RasterPicture.checked(width: width, height: height)
        return (width, height)
    }
}
