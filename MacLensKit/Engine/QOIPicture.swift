import CoreGraphics
import Foundation
import MacLensInterface

enum QOIPicture {
    struct Header {
        let width: Int
        let height: Int
        let linear: Bool
    }

    private static let headerSize = 14

    static func header(_ data: Data) throws -> Header {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws -> Header in try header(bytes) }
    }

    static func decode(_ data: Data) throws -> CGImage {
        try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) throws -> CGImage in
            let info = try header(input)
            let pixels = info.width * info.height
            guard (input.count - headerSize) * 62 >= pixels else { throw MacLensError.damaged }
            guard let space = CGColorSpace(name: info.linear ? CGColorSpace.linearSRGB : CGColorSpace.sRGB) else {
                throw MacLensError.cannotOpen
            }
            var output = Data(count: pixels * 4)
            try output.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) throws in
                var position = headerSize
                var run = 0
                var red: UInt8 = 0, green: UInt8 = 0, blue: UInt8 = 0, alpha: UInt8 = 255
                var seen = [UInt32](repeating: 0, count: 64)
                for row in 0..<info.height {
                    try Task.checkCancellation()
                    for pixel in row * info.width..<(row + 1) * info.width {
                        if run > 0 {
                            run -= 1
                        } else {
                            guard position < input.count else { throw MacLensError.damaged }
                            let tag = input[position]
                            position += 1
                            let operands = tag == 0xFE ? 3 : tag == 0xFF ? 4 : tag >> 6 == 2 ? 1 : 0
                            guard position + operands <= input.count else { throw MacLensError.damaged }
                            switch tag {
                            case 0xFE:
                                (red, green, blue) = (input[position], input[position + 1], input[position + 2])
                            case 0xFF:
                                (red, green, blue, alpha) = (input[position], input[position + 1], input[position + 2], input[position + 3])
                            default:
                                switch tag >> 6 {
                                case 0:
                                    let kept = seen[Int(tag)]
                                    (red, green, blue, alpha) = (UInt8(kept >> 24), UInt8(truncatingIfNeeded: kept >> 16), UInt8(truncatingIfNeeded: kept >> 8), UInt8(truncatingIfNeeded: kept))
                                case 1:
                                    red = red &+ ((tag >> 4) & 3) &- 2
                                    green = green &+ ((tag >> 2) & 3) &- 2
                                    blue = blue &+ (tag & 3) &- 2
                                case 2:
                                    let step = input[position]
                                    let delta = (tag & 0x3F) &- 32
                                    red = red &+ delta &- 8 &+ (step >> 4)
                                    green = green &+ delta
                                    blue = blue &+ delta &- 8 &+ (step & 0x0F)
                                default:
                                    run = Int(tag & 0x3F)
                                }
                            }
                            position += operands
                            if tag >> 6 != 3 || tag >= 0xFE {
                                let slot = (Int(red) * 3 + Int(green) * 5 + Int(blue) * 7 + Int(alpha) * 11) % 64
                                seen[slot] = UInt32(red) << 24 | UInt32(green) << 16 | UInt32(blue) << 8 | UInt32(alpha)
                            }
                        }
                        let offset = pixel * 4
                        out[offset] = red
                        out[offset + 1] = green
                        out[offset + 2] = blue
                        out[offset + 3] = alpha
                    }
                }
            }
            return try RasterPicture.image(output, width: info.width, height: info.height, space: space, alpha: .last)
        }
    }

    private static func header(_ bytes: UnsafeRawBufferPointer) throws -> Header {
        guard bytes.count >= headerSize, bytes[0] == 0x71, bytes[1] == 0x6F, bytes[2] == 0x69, bytes[3] == 0x66 else {
            throw MacLensError.damaged
        }
        let word = { (offset: Int) in bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        let (width, height) = (word(4), word(8))
        guard bytes[12] == 3 || bytes[12] == 4, bytes[13] <= 1 else { throw MacLensError.damaged }
        try RasterPicture.checked(width: width, height: height)
        return Header(width: width, height: height, linear: bytes[13] == 1)
    }
}
