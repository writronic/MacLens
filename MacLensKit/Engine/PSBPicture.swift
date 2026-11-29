import CoreGraphics
import Foundation
import MacLensInterface

enum PSBPicture {
    private static let maxSide = 300_000

    private struct Header {
        let version: Int
        let channels: Int
        let width: Int
        let height: Int
        let depth: Int
        let mode: Int
    }

    private static func number(_ bytes: UnsafeRawBufferPointer, _ offset: Int, _ count: Int) throws -> UInt64 {
        guard offset >= 0, offset <= bytes.count - count else { throw MacLensError.damaged }
        return bytes[offset..<offset + count].reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func header(_ bytes: UnsafeRawBufferPointer) throws -> Header {
        guard bytes.count >= 26, bytes.starts(with: Array("8BPS".utf8)) else { throw MacLensError.damaged }
        let header = Header(
            version: Int(try number(bytes, 4, 2)), channels: Int(try number(bytes, 12, 2)),
            width: Int(try number(bytes, 18, 4)), height: Int(try number(bytes, 14, 4)),
            depth: Int(try number(bytes, 22, 2)), mode: Int(try number(bytes, 24, 2))
        )
        guard header.version == 1 || header.version == 2, (1...56).contains(header.channels),
              (1...maxSide).contains(header.width), (1...maxSide).contains(header.height) else { throw MacLensError.damaged }
        return header
    }

    static func size(_ data: Data) throws -> CGSize {
        let header = try data.withUnsafeBytes { try Self.header($0) }
        return CGSize(width: header.width, height: header.height)
    }

    static func decode(_ data: Data, fitting: CGSize?) throws -> (image: CGImage, canvas: CGSize) {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) throws -> (image: CGImage, canvas: CGSize) in
            let header = try Self.header(bytes)
            let colors = switch header.mode {
            case 1: 1
            case 3: 3
            case 4: 4
            default: 0
            }
            guard colors > 0, header.depth == 8 || header.depth == 16 else { throw MacLensError.unsupportedFormat }
            guard header.channels >= colors else { throw MacLensError.damaged }
            let work = try RasterPicture.workSize(width: header.width, height: header.height, fitting: fitting)
            var offset = try imageData(bytes, header)
            let compression = try number(bytes, offset, 2)
            offset += 2
            let sample = header.depth / 8
            let rowBytes = header.width * sample
            var line = [UInt8](repeating: 0, count: rowBytes)
            let readRow: (Int) throws -> Void
            switch compression {
            case 0:
                guard colors * header.height <= (bytes.count - offset) / rowBytes else { throw MacLensError.damaged }
                let start = offset
                readRow = { index in
                    let from = start + index * rowBytes
                    line.withUnsafeMutableBytes { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: bytes[from..<from + rowBytes])) }
                }
            case 1:
                let starts = try rowStarts(bytes, from: offset, header, rows: colors * header.height)
                readRow = { index in try unpack(bytes[starts[index]..<starts[index + 1]], into: &line) }
            default:
                throw MacLensError.unsupportedFormat
            }
            let xs = (0..<work.width).map { (2 * $0 + 1) * header.width / (2 * work.width) }
            let ys = (0..<work.height).map { (2 * $0 + 1) * header.height / (2 * work.height) }
            let fill = { (out: UnsafeMutableRawBufferPointer, inverted: Bool) throws in
                for channel in 0..<colors {
                    let targets = colors == 1 ? [0, 1, 2] : [channel]
                    for (y, row) in ys.enumerated() {
                        try Task.checkCancellation()
                        try readRow(channel * header.height + row)
                        let base = y * work.width * 4
                        for (x, column) in xs.enumerated() {
                            let value = inverted ? ~line[column * sample] : line[column * sample]
                            for target in targets { out[base + x * 4 + target] = value }
                        }
                    }
                }
            }
            let image: CGImage
            if colors == 4 {
                guard let space = CGColorSpace(name: CGColorSpace.genericCMYK) else { throw MacLensError.cannotOpen }
                var pixels = Data(count: work.width * work.height * 4)
                try pixels.withUnsafeMutableBytes { try fill($0, true) }
                image = try RasterPicture.image(pixels, width: work.width, height: work.height, space: space, alpha: .none)
            } else {
                image = try RasterPicture.sRGB(width: work.width, height: work.height) { out in
                    try fill(out, false)
                    for pixel in 0..<work.width * work.height { out[pixel * 4 + 3] = 255 }
                }
            }
            return (image, CGSize(width: header.width, height: header.height))
        }
    }

    static func isWhole(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let header = try? Self.header(bytes), [1, 8, 16, 32].contains(header.depth) else { return true }
            guard let offset = try? imageData(bytes, header), let compression = try? number(bytes, offset, 2) else { return false }
            let rows = header.channels * header.height
            switch compression {
            case 0: return rows <= (bytes.count - offset - 2) / ((header.width * header.depth + 7) / 8)
            case 1: return (try? rowStarts(bytes, from: offset + 2, header, rows: rows)) != nil
            default: return true
            }
        }
    }

    private static func imageData(_ bytes: UnsafeRawBufferPointer, _ header: Header) throws -> Int {
        var offset = 26
        for lengthSize in [4, 4, header.version == 2 ? 8 : 4] {
            let length = try number(bytes, offset, lengthSize)
            offset += lengthSize
            guard length <= UInt64(bytes.count - offset) else { throw MacLensError.damaged }
            offset += Int(length)
        }
        return offset
    }

    private static func rowStarts(_ bytes: UnsafeRawBufferPointer, from offset: Int, _ header: Header, rows: Int) throws -> [Int] {
        let tableRows = header.channels * header.height
        for countSize in header.version == 2 ? [4, 2] : [2] where tableRows <= (bytes.count - offset) / countSize {
            var start = offset + tableRows * countSize
            var starts = [start]
            starts.reserveCapacity(rows + 1)
            for index in 0..<rows {
                start += Int(try number(bytes, offset + index * countSize, countSize))
                guard start <= bytes.count else { break }
                starts.append(start)
            }
            if starts.count == rows + 1 { return starts }
        }
        throw MacLensError.damaged
    }

    private static func unpack(_ input: Slice<UnsafeRawBufferPointer>, into line: inout [UInt8]) throws {
        var at = input.startIndex
        var filled = 0
        while filled < line.count {
            guard at < input.endIndex else { throw MacLensError.damaged }
            let header = Int(Int8(bitPattern: input[at]))
            at += 1
            if header >= 0 {
                let count = header + 1
                guard count <= line.count - filled, count <= input.endIndex - at else { throw MacLensError.damaged }
                for index in 0..<count { line[filled + index] = input[at + index] }
                at += count
                filled += count
            } else if header > -128 {
                let count = 1 - header
                guard count <= line.count - filled, at < input.endIndex else { throw MacLensError.damaged }
                for index in 0..<count { line[filled + index] = input[at] }
                at += 1
                filled += count
            }
        }
    }
}
