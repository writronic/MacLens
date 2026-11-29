import CoreGraphics
import Foundation
import MacLensInterface

enum WBMPPicture {
    struct Header {
        let width: Int
        let height: Int
        let dataOffset: Int
    }

    static func header(_ data: Data) throws -> Header {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws -> Header in
            var position = 0
            let type = try integer(bytes, &position)
            guard position < bytes.count else { throw MacLensError.damaged }
            let fixed = bytes[position]
            position += 1
            guard type == 0 else { throw MacLensError.unsupportedFormat }
            guard fixed & 0x80 == 0 else { throw MacLensError.damaged }
            let width = try integer(bytes, &position)
            let height = try integer(bytes, &position)
            try RasterPicture.checked(width: width, height: height)
            return Header(width: width, height: height, dataOffset: position)
        }
    }

    static func decode(_ data: Data) throws -> CGImage {
        let info = try header(data)
        let rowBytes = (info.width + 7) / 8
        guard data.count - info.dataOffset >= rowBytes * info.height else { throw MacLensError.damaged }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw MacLensError.cannotOpen }
        var output = Data(count: info.width * info.height * 4)
        try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) throws in
            try output.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) throws in
                for row in 0..<info.height {
                    try Task.checkCancellation()
                    for column in 0..<info.width {
                        let white = input[info.dataOffset + row * rowBytes + column / 8] >> (7 - UInt8(column % 8)) & 1
                        let value: UInt8 = white == 1 ? 255 : 0
                        let offset = (row * info.width + column) * 4
                        out[offset] = value
                        out[offset + 1] = value
                        out[offset + 2] = value
                        out[offset + 3] = 255
                    }
                }
            }
        }
        return try RasterPicture.image(output, width: info.width, height: info.height, space: space, alpha: ImageRoute.alphaInfo)
    }

    private static func integer(_ bytes: UnsafeRawBufferPointer, _ position: inout Int) throws -> Int {
        var value = 0
        for _ in 0..<5 {
            guard position < bytes.count else { throw MacLensError.damaged }
            let byte = bytes[position]
            position += 1
            value = value << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 { return value }
        }
        throw MacLensError.damaged
    }
}
