import CoreGraphics
import Foundation
import MacLensInterface

enum PCDPicture {
    private struct Level {
        let offset: Int
        let width: Int
        let height: Int
    }

    private static let signatureOffset = 2048
    private static let signature = Array("PCD_IPI".utf8)
    private static let orientationOffset = 3586
    private static let levels = [
        Level(offset: 0x2000, width: 192, height: 128),
        Level(offset: 0xB800, width: 384, height: 256),
        Level(offset: 0x30000, width: 768, height: 512),
    ]

    static func size(_ data: Data) throws -> CGSize {
        try data.withUnsafeBytes { bytes in
            let turn = try validate(bytes)
            return turn.swaps ? CGSize(width: 512, height: 768) : CGSize(width: 768, height: 512)
        }
    }

    static func decode(_ data: Data, fitting: CGSize?) throws -> (image: CGImage, canvas: CGSize) {
        try data.withUnsafeBytes { bytes in
            let turn = try validate(bytes)
            let level = pick(fitting, swapped: turn.swaps)
            let width = turn.swaps ? level.height : level.width
            let height = turn.swaps ? level.width : level.height
            let image = try RasterPicture.sRGB(width: width, height: height) { out in
                try fill(out, bytes, level, turn.rotation, width)
            }
            return (image, turn.swaps ? CGSize(width: 512, height: 768) : CGSize(width: 768, height: 512))
        }
    }

    private static func validate(_ bytes: UnsafeRawBufferPointer) throws -> (rotation: Int, swaps: Bool) {
        let signatureEnd = signatureOffset + signature.count
        guard bytes.count >= signatureEnd, bytes[signatureOffset..<signatureEnd].elementsEqual(signature) else {
            throw MacLensError.unsupportedFormat
        }
        guard let base = levels.last, try end(of: base) <= bytes.count else { throw MacLensError.damaged }
        let rotation = Int(bytes[orientationOffset] & 3)
        return (rotation, rotation & 1 == 1)
    }

    private static func end(of level: Level) throws -> Int {
        let (rowBytes, rowOverflow) = level.width.multipliedReportingOverflow(by: 3)
        let (planes, planeOverflow) = rowBytes.multipliedReportingOverflow(by: level.height / 2)
        let (end, endOverflow) = level.offset.addingReportingOverflow(planes)
        guard !rowOverflow, !planeOverflow, !endOverflow else { throw MacLensError.damaged }
        return end
    }

    private static func pick(_ fitting: CGSize?, swapped: Bool) -> Level {
        guard let fitting, fitting.width > 0, fitting.height > 0 else { return levels[levels.count - 1] }
        return levels.first {
            CGFloat(swapped ? $0.height : $0.width) >= fitting.width && CGFloat(swapped ? $0.width : $0.height) >= fitting.height
        } ?? levels[levels.count - 1]
    }

    private static func fill(_ out: UnsafeMutableRawBufferPointer, _ bytes: UnsafeRawBufferPointer, _ level: Level, _ rotation: Int, _ outWidth: Int) throws {
        let width = level.width
        let height = level.height
        let half = width / 2
        for pair in 0..<height / 2 {
            try Task.checkCancellation()
            let row = level.offset + pair * width * 3
            let chroma1 = row + width * 2
            let chroma2 = chroma1 + half
            for line in 0..<2 {
                let y = pair * 2 + line
                for x in 0..<width {
                    let luma = 1.3584 * Double(bytes[row + line * width + x])
                    let c1 = 2.2179 * (Double(bytes[chroma1 + x / 2]) - 156)
                    let c2 = 1.8215 * (Double(bytes[chroma2 + x / 2]) - 137)
                    let column: Int
                    let outRow: Int
                    switch rotation {
                    case 1: (column, outRow) = (y, width - 1 - x)
                    case 2: (column, outRow) = (width - 1 - x, height - 1 - y)
                    case 3: (column, outRow) = (height - 1 - y, x)
                    default: (column, outRow) = (x, y)
                    }
                    let offset = (outRow * outWidth + column) * 4
                    out[offset] = channel(luma + c2)
                    out[offset + 1] = channel(luma - 0.194 * c1 - 0.509 * c2)
                    out[offset + 2] = channel(luma + c1)
                    out[offset + 3] = 255
                }
            }
        }
    }

    private static func channel(_ value: Double) -> UInt8 {
        UInt8(min(255, max(0, value.rounded())))
    }
}
