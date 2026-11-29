import CoreGraphics
import Foundation
import MacLensInterface

enum WPGPicture {
    private struct Scan {
        var start: CGSize?
        var bitmaps = 0
        var drawings = 0
        var firstBitmap: CGSize?

        var bitmapOnly: CGSize? { bitmaps == 1 && drawings == 0 ? firstBitmap : nil }
    }

    private struct ColorMap {
        var table = WPGPicture.defaultTable
        var custom = false

        mutating func apply(_ record: MetafileBytes) throws {
            let first = Int(try record.u16(0))
            let count = Int(try record.u16(2))
            guard first + count <= 256 else { throw MacLensError.damaged }
            let triples = try record.slice(4, try record.product(count, 3))
            for index in 0..<count * 3 { table[first * 3 + index] = triples[index] }
            custom = true
        }

        func color(_ index: Int) -> CGColor {
            let at = (index & 0xFF) * 3
            return CGColor(
                srgbRed: CGFloat(table[at]) / 255, green: CGFloat(table[at + 1]) / 255, blue: CGFloat(table[at + 2]) / 255, alpha: 1
            )
        }
    }

    private static let unitsPerPixel: CGFloat = 12.5

    private static let defaultTable: [UInt8] = (0..<256).flatMap { index -> [UInt8] in
        switch index {
        case 0..<16:
            let boost: UInt8 = index & 8 != 0 ? 0x55 : 0
            let channel = { (bit: Int) -> UInt8 in (index & bit != 0 ? 0xAA : 0) + boost }
            return [channel(4), index == 6 ? 0x55 : channel(2), channel(1)]
        case 16..<32:
            return [UInt8](repeating: UInt8((index - 16) * 17), count: 3)
        default:
            return [0, 0, 0]
        }
    }

    private static let lineStyles: [UInt32] = [0, 0, 1, 2, 3, 1, 4, 1]

    static func size(_ data: Data) throws -> CGSize {
        try data.withUnsafeBytes { raw in
            let scan = try survey(MetafileBytes(bytes: raw))
            if let bitmap = scan.bitmapOnly {
                try RasterPicture.checked(width: Int(bitmap.width), height: Int(bitmap.height))
                return bitmap
            }
            let frame = try startFrame(scan)
            return CGSize(width: max(1, (frame.width / unitsPerPixel).rounded()), height: max(1, (frame.height / unitsPerPixel).rounded()))
        }
    }

    static func bitmap(_ data: Data) throws -> CGImage? {
        try data.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            guard try survey(bytes).bitmapOnly != nil else { return nil }
            var colors = ColorMap()
            var image: CGImage?
            try walk(bytes) { type, record in
                switch type {
                case 0x0E: try colors.apply(record)
                case 0x0B, 0x14: image = try decode(record, type: type, colors)
                default: break
                }
            }
            return image
        }
    }

    static func render(_ data: Data, width: Int, height: Int, into space: CGColorSpace) throws -> CGImage {
        try RasterPicture.checked(width: width, height: height)
        return try data.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            let frame = try startFrame(survey(bytes))
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: ImageRoute.alphaInfo.rawValue
            ) else { throw MacLensError.cannotOpen }
            let canvas = MetafileCanvas(
                context: context, frame: CGRect(origin: .zero, size: frame),
                pixelsPerMillimeter: CGSize(width: 96 / 25.4, height: 96 / 25.4)
            )
            canvas.state.brush = .none
            var colors = ColorMap()
            try walk(bytes) { type, record in
                try draw(type, record, canvas, &colors, frame)
            }
            guard let image = context.makeImage() else { throw MacLensError.damaged }
            return image
        }
    }

    private static func startFrame(_ scan: Scan) throws -> CGSize {
        guard let start = scan.start, start.width > 0, start.height > 0 else { throw MacLensError.damaged }
        return start
    }

    private static func dataOffset(_ bytes: MetafileBytes) throws -> Int {
        guard bytes.count >= 4, try bytes.u32(0) == 0x4350_57FF else { throw MacLensError.unsupportedFormat }
        guard bytes.count >= 16 else { throw MacLensError.damaged }
        guard try bytes.u8(10) == 1, try bytes.u16(12) == 0 else { throw MacLensError.unsupportedFormat }
        let offset = try bytes.int(4)
        guard offset >= 16, offset <= bytes.count else { throw MacLensError.damaged }
        return offset
    }

    private static func walk(_ bytes: MetafileBytes, _ visit: (UInt8, MetafileBytes) throws -> Void) throws {
        var offset = try dataOffset(bytes)
        while offset < bytes.count {
            let type = try bytes.u8(offset)
            var length = Int(try bytes.u8(offset + 1))
            var body = offset + 2
            if length == 0xFF {
                let word = Int(try bytes.u16(offset + 2))
                if word & 0x8000 != 0 {
                    length = (word & 0x7FFF) << 16 | Int(try bytes.u16(offset + 4))
                    body = offset + 6
                } else {
                    length = word
                    body = offset + 4
                }
            }
            let record = try bytes.slice(body, length)
            if type == 0x10 { return }
            try visit(type, MetafileBytes(bytes: record))
            offset = body + length
        }
    }

    private static func survey(_ bytes: MetafileBytes) throws -> Scan {
        var scan = Scan()
        try walk(bytes) { type, record in
            switch type {
            case 0x0F:
                if scan.start == nil { scan.start = CGSize(width: CGFloat(try record.u16(2)), height: CGFloat(try record.u16(4))) }
            case 0x0B, 0x14:
                scan.bitmaps += 1
                let at = type == 0x14 ? 10 : 0
                if scan.firstBitmap == nil { scan.firstBitmap = CGSize(width: CGFloat(try record.u16(at)), height: CGFloat(try record.u16(at + 2))) }
            case 0x05, 0x06, 0x07, 0x08, 0x09, 0x13:
                scan.drawings += 1
            default:
                break
            }
        }
        return scan
    }

    private static func decode(_ record: MetafileBytes, type: UInt8, _ colors: ColorMap) throws -> CGImage {
        let header = type == 0x14 ? 10 : 0
        let width = Int(try record.u16(header))
        let height = Int(try record.u16(header + 2))
        let depth = Int(try record.u16(header + 4))
        try RasterPicture.checked(width: width, height: height)
        guard [1, 2, 4, 8].contains(depth) else { throw MacLensError.unsupportedFormat }
        let data = header + 10
        let rowBytes = (width * depth + 7) / 8
        let packed = try rows(try record.slice(data, record.count - data), rowBytes: rowBytes, height: height)
        var palette = colors.table
        if depth == 1, !colors.custom { palette.replaceSubrange(3..<6, with: [255, 255, 255]) }
        return try RasterPicture.sRGB(width: width, height: height) { out in
            for y in 0..<height {
                try Task.checkCancellation()
                for x in 0..<width {
                    let bit = x * depth
                    let byte = Int(packed[y * rowBytes + bit / 8])
                    let index = (byte >> (8 - depth - bit % 8)) & ((1 << depth) - 1)
                    let at = (y * width + x) * 4
                    out[at] = palette[index * 3]
                    out[at + 1] = palette[index * 3 + 1]
                    out[at + 2] = palette[index * 3 + 2]
                    out[at + 3] = 255
                }
            }
        }
    }

    private static func rows(_ input: UnsafeRawBufferPointer, rowBytes: Int, height: Int) throws -> [UInt8] {
        var output = [UInt8]()
        var position = 0
        var done = 0
        func next() throws -> Int {
            guard position < input.count else { throw MacLensError.damaged }
            defer { position += 1 }
            return Int(input[position])
        }
        rowLoop: while done < height {
            try Task.checkCancellation()
            var filled = 0
            while filled < rowBytes {
                let packet = try next()
                if packet & 0x80 != 0 {
                    var run = packet & 0x7F
                    var value = UInt8(0xFF)
                    if run == 0 { run = try next() } else { value = UInt8(try next()) }
                    guard run <= rowBytes - filled else { throw MacLensError.damaged }
                    output.append(contentsOf: repeatElement(value, count: run))
                    filled += run
                } else if packet != 0 {
                    guard packet <= rowBytes - filled, packet <= input.count - position else { throw MacLensError.damaged }
                    output.append(contentsOf: input[position..<position + packet])
                    position += packet
                    filled += packet
                } else {
                    let repeats = try next()
                    guard filled == 0, done > 0, repeats <= height - done else { throw MacLensError.damaged }
                    let previous = Array(output[(output.count - rowBytes)...])
                    for _ in 0..<repeats { output.append(contentsOf: previous) }
                    done += repeats
                    continue rowLoop
                }
            }
            done += 1
        }
        return output
    }

    private static func draw(
        _ type: UInt8, _ record: MetafileBytes, _ canvas: MetafileCanvas, _ colors: inout ColorMap, _ frame: CGSize
    ) throws {
        func point(_ at: Int) throws -> CGPoint {
            CGPoint(x: CGFloat(try record.i16(at)), y: frame.height - CGFloat(try record.i16(at + 2)))
        }
        func points(_ at: Int) throws -> [CGPoint] {
            let count = Int(try record.u16(at))
            _ = try record.slice(at + 2, try record.product(count, 4))
            return try (0..<count).map { try point(at + 2 + $0 * 4) }
        }
        switch type {
        case 0x0E:
            try colors.apply(record)
        case 0x01:
            canvas.state.brush = try record.u8(0) == 0 ? .none : .solid(colors.color(Int(try record.u8(1))))
        case 0x02:
            let style = Int(try record.u8(0))
            let width = CGFloat(try record.u16(2))
            canvas.state.pen = MetafileCanvas.Pen(
                color: style == 0 ? nil : colors.color(Int(try record.u8(1))), width: width, cosmetic: width == 0,
                style: lineStyles[min(style, 7)]
            )
        case 0x05:
            canvas.poly([[try point(0), try point(4)]], closed: false)
        case 0x06:
            canvas.poly([try points(0)], closed: false)
        case 0x08:
            canvas.poly([try points(0)], closed: true)
        case 0x07:
            let corner = try point(0)
            let extent = CGSize(width: CGFloat(try record.i16(4)), height: CGFloat(try record.i16(6)))
            canvas.rectangle(CGRect(x: corner.x, y: corner.y - extent.height, width: extent.width, height: extent.height))
        case 0x09:
            try ellipse(record, canvas, frame)
        case 0x13:
            let count = Int(try record.u16(4))
            _ = try record.slice(6, try record.product(count, 8))
            let vertices = try (0..<count).map { try point(6 + $0 * 8) }
            let controls = try (0..<count).map { try point(10 + $0 * 8) }
            guard let first = vertices.first else { return }
            var curve = [first]
            for index in 1..<max(count, 1) {
                let from = vertices[index - 1]
                let to = vertices[index]
                let control = controls[index - 1]
                curve.append(CGPoint(x: from.x + (control.x - from.x) * 2 / 3, y: from.y + (control.y - from.y) * 2 / 3))
                curve.append(CGPoint(x: to.x + (control.x - to.x) * 2 / 3, y: to.y + (control.y - to.y) * 2 / 3))
                curve.append(to)
            }
            canvas.polyBezier(curve)
        case 0x0B:
            let image = try decode(record, type: type, colors)
            canvas.blit(image, source: CGRect(x: 0, y: 0, width: image.width, height: image.height), bottomUp: false, to: .zero, size: frame)
        case 0x14:
            let image = try decode(record, type: type, colors)
            let lowerLeft = try point(2)
            let upperRight = try point(6)
            canvas.blit(
                image, source: CGRect(x: 0, y: 0, width: image.width, height: image.height), bottomUp: false,
                to: CGPoint(x: min(lowerLeft.x, upperRight.x), y: min(lowerLeft.y, upperRight.y)),
                size: CGSize(width: abs(upperRight.x - lowerLeft.x), height: abs(lowerLeft.y - upperRight.y))
            )
        default:
            break
        }
    }

    private static func ellipse(_ record: MetafileBytes, _ canvas: MetafileCanvas, _ frame: CGSize) throws {
        let center = CGPoint(x: CGFloat(try record.i16(0)), y: frame.height - CGFloat(try record.i16(2)))
        let radius = CGSize(width: abs(CGFloat(try record.i16(4))), height: abs(CGFloat(try record.i16(6))))
        let rotation = Int(try record.u16(8)) % 360
        let start = Int(try record.u16(10))
        let end = Int(try record.u16(12))
        let flags = try record.u16(14)
        let box = CGRect(x: center.x - radius.width, y: center.y - radius.height, width: radius.width * 2, height: radius.height * 2)
        if rotation != 0 {
            canvas.state.world = CGAffineTransform(translationX: center.x, y: center.y)
                .rotated(by: -CGFloat(rotation) * .pi / 180)
                .translatedBy(x: -center.x, y: -center.y)
        }
        defer { canvas.state.world = .identity }
        if (end - start) % 360 == 0 {
            canvas.ellipse(box)
            return
        }
        let edge = { (degrees: Int) -> CGPoint in
            let angle = CGFloat(degrees) * .pi / 180
            return CGPoint(x: center.x + radius.width * cos(angle), y: center.y - radius.height * sin(angle))
        }
        canvas.arc(box, from: edge(start), to: edge(end), kind: flags & 1 != 0 ? .pie : flags & 2 != 0 ? .chord : .arc)
    }
}
