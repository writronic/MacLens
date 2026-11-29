import CoreGraphics
import Foundation
import MacLensInterface

enum FLIFPicture {
    struct Header {
        let width: Int
        let height: Int
        let frames: Int
        let channels: Int
        let interlaced: Bool
        let depth: UInt8
        let end: Int

        var zooms: Int {
            var zoom = 0
            while 1 << ((zoom + 1) / 2) < height || 1 << (zoom / 2) < width { zoom += 1 }
            return zoom
        }

        func rows(_ zoom: Int) -> Int { 1 + (height - 1) >> ((zoom + 1) / 2) }
        func columns(_ zoom: Int) -> Int { 1 + (width - 1) >> (zoom / 2) }
    }

    private static let headerLength = 21

    static func size(_ data: Data) throws -> CGSize {
        let header = try header(data)
        return CGSize(width: header.width, height: header.height)
    }

    static func decode(_ data: Data, fitting: CGSize?) throws -> (image: CGImage, canvas: CGSize) {
        let header = try header(data)
        let (stop, base) = levels(header, fitting)
        let stored = base > 0
            ? fits(header.rows(base), header.columns(base), header.frames) && fits(header.width) && fits(header.height, header.frames)
            : fits(header.width, header.height, header.frames)
        guard stored else { throw MacLensError.tooLarge }
        let bytes = [UInt8](data)
        let start = try chunksEnd(bytes, from: header.end)
        let probe = try FLIFDecoder<Int32>(bytes, at: start, header: header)
        let picture = try probe.narrow
            ? image(FLIFDecoder<Int16>(bytes, at: start, header: header), stop: stop, base: base)
            : image(probe, stop: stop, base: base)
        return (picture, CGSize(width: header.width, height: header.height))
    }

    static func levels(_ header: Header, _ fitting: CGSize?) -> (stop: Int, base: Int) {
        guard header.interlaced, let fitting, fitting.width > 0, fitting.height > 0 else { return (0, 0) }
        let long = CGFloat(Swift.max(header.width, header.height))
        let fitted = ceil(long * Swift.min(1, fitting.width / CGFloat(header.width), fitting.height / CGFloat(header.height)))
        let side = { (length: Int) in CGFloat(length) == long ? Int(fitted) : Swift.max(1, Int((CGFloat(length) * fitted / long).rounded())) }
        let width = side(header.width)
        let height = side(header.height)
        var stop = 0
        while header.columns(stop + 2) >= 2 * width, header.rows(stop + 2) >= 2 * height { stop += 2 }
        return (stop, Swift.max(0, stop - 4))
    }

    private static func fits(_ factors: Int...) -> Bool {
        var product = 1
        for factor in factors {
            let (next, overflow) = product.multipliedReportingOverflow(by: factor)
            guard !overflow, next <= RasterPicture.maxPixels else { return false }
            product = next
        }
        return true
    }

    static func image<Sample: FLIFSample>(_ decoder: FLIFDecoder<Sample>, stop: Int = 0, base: Int = 0) throws -> CGImage {
        let header = decoder.header
        do {
            try decoder.decode(base: base, stop: stop)
        } catch is FLIFRestart {
            guard fits(header.width, header.height, header.frames) else { throw MacLensError.tooLarge }
            try decoder.decode(base: 0, stop: stop)
        }
        try decoder.finish()
        let planes = decoder.frames[0].planes
        let maximum = decoder.maximum
        let width = header.columns(stop)
        let height = header.rows(stop)
        let count = width * height
        let byte = { (value: Sample) in UInt8((Swift.min(Swift.max(value.int, 0), maximum) * 255 + maximum / 2) / maximum) }
        let color = planes.count >= 3
        var output = Data(count: count * 4)
        output.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self)
            for index in 0..<count {
                out[index * 4] = byte(planes[0][index])
                out[index * 4 + 1] = byte(planes[color ? 1 : 0][index])
                out[index * 4 + 2] = byte(planes[color ? 2 : 0][index])
                out[index * 4 + 3] = planes.count > 3 ? byte(planes[3][index]) : 255
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw MacLensError.cannotOpen }
        return try RasterPicture.image(output, width: width, height: height, space: space, alpha: .last)
    }

    static func header(_ data: Data) throws -> Header {
        let bytes = Array(data.prefix(headerLength))
        guard bytes.starts(with: Array("FLIF".utf8)) else { throw MacLensError.unsupportedFormat }
        guard bytes.count > 5 else { throw MacLensError.damaged }
        let kind = bytes[4] >> 4
        let channels = Int(bytes[4] & 0x0F)
        guard (3...6).contains(kind), [1, 3, 4].contains(channels),
              (UInt8(ascii: "0")...UInt8(ascii: "2")).contains(bytes[5]) else { throw MacLensError.damaged }
        var position = 6
        let width = try varint(bytes, &position) + 1
        let height = try varint(bytes, &position) + 1
        let frames = kind >= 5 ? try varint(bytes, &position) + 2 : 1
        return Header(
            width: width, height: height, frames: frames, channels: channels, interlaced: kind == 4 || kind == 6,
            depth: bytes[5], end: position
        )
    }

    static func chunksEnd(_ bytes: [UInt8], from start: Int) throws -> Int {
        var position = start
        while true {
            guard position < bytes.count else { throw MacLensError.damaged }
            let first = bytes[position]
            if first == 0 { return position + 1 }
            guard first >= 32 else { throw MacLensError.unsupportedFormat }
            guard position + 4 <= bytes.count else { throw MacLensError.damaged }
            let name = String(decoding: bytes[position..<(position + 4)], as: UTF8.self)
            guard ["iCCP", "eXif", "eXmp"].contains(name) || first > UInt8(ascii: "Z") else { throw MacLensError.unsupportedFormat }
            position += 4
            let length = try varint(bytes, &position)
            guard length <= bytes.count - position else { throw MacLensError.damaged }
            position += length
        }
    }

    private static func varint(_ bytes: [UInt8], _ position: inout Int) throws -> Int {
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
