import CoreGraphics
import Foundation
import MacLensInterface

enum EMFPicture {
    struct Header {
        let size: Int
        let frame: CGRect
        let pixelsPerMillimeter: CGSize
    }

    static func size(_ data: Data) throws -> CGSize {
        let frame = try data.withUnsafeBytes { try header(MetafileBytes(bytes: $0)).frame }
        return CGSize(width: max(1, frame.width.rounded()), height: max(1, frame.height.rounded()))
    }

    static func render(_ data: Data, width: Int, height: Int, into space: CGColorSpace, depth: Int = 0) throws -> CGImage {
        try RasterPicture.checked(width: width, height: height)
        return try data.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            let header = try header(bytes)
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: ImageRoute.alphaInfo.rawValue
            ) else { throw MacLensError.cannotOpen }
            let canvas = MetafileCanvas(context: context, frame: header.frame, pixelsPerMillimeter: header.pixelsPerMillimeter)
            var offset = header.size
            var plus: EMFPlusPicture?
            while bytes.count - offset >= 8 {
                let type = try bytes.u32(offset)
                let size = try bytes.int(offset + 4)
                guard size >= 8, size % 4 == 0, size <= bytes.count - offset else { throw MacLensError.damaged }
                if type == 14 { break }
                let record = MetafileBytes(bytes: try bytes.slice(offset, size))
                if offset == header.size { plus = try EMFPlusPicture.start(record, canvas: canvas, depth: depth, limit: bytes.count) }
                if let plus {
                    if let records = try EMFPlusPicture.records(type, record) {
                        try plus.play(records)
                    } else if plus.playsGDI {
                        try play(type, record, canvas)
                    }
                } else {
                    try play(type, record, canvas)
                }
                offset += size
            }
            guard let image = context.makeImage() else { throw MacLensError.damaged }
            return image
        }
    }

    static func header(_ bytes: MetafileBytes) throws -> Header {
        guard bytes.count >= 88, try bytes.u32(0) == 1, try bytes.u32(40) == 0x464D_4520 else { throw MacLensError.damaged }
        let size = try bytes.int(4)
        guard size >= 88, size % 4 == 0, size <= bytes.count else { throw MacLensError.damaged }
        let device = CGSize(width: CGFloat(try bytes.i32(72)), height: CGFloat(try bytes.i32(76)))
        var millimeters = CGSize(width: CGFloat(try bytes.i32(80)), height: CGFloat(try bytes.i32(84)))
        let described = try bytes.int(60) > 0 && (try bytes.int(64)) >= 88
        if (described ? min(size, try bytes.int(64)) : size) >= 108 {
            let micrometers = CGSize(width: CGFloat(try bytes.i32(100)), height: CGFloat(try bytes.i32(104)))
            if micrometers.width > 0, micrometers.height > 0 {
                millimeters = CGSize(width: micrometers.width / 1000, height: micrometers.height / 1000)
            }
        }
        let measured = device.width > 0 && device.height > 0 && millimeters.width > 0 && millimeters.height > 0
        let perMillimeter = measured
            ? CGSize(width: device.width / millimeters.width, height: device.height / millimeters.height)
            : CGSize(width: 96 / 25.4, height: 96 / 25.4)
        let frame = try edges(bytes, 24)
        let rect: CGRect
        if measured, frame.right > frame.left, frame.bottom > frame.top {
            rect = CGRect(
                x: frame.left / 100 * perMillimeter.width, y: frame.top / 100 * perMillimeter.height,
                width: (frame.right - frame.left) / 100 * perMillimeter.width,
                height: (frame.bottom - frame.top) / 100 * perMillimeter.height
            )
        } else {
            let bounds = try edges(bytes, 8)
            guard bounds.right >= bounds.left, bounds.bottom >= bounds.top else { throw MacLensError.damaged }
            rect = CGRect(x: bounds.left, y: bounds.top, width: bounds.right - bounds.left + 1, height: bounds.bottom - bounds.top + 1)
        }
        guard rect.width.isFinite, rect.height.isFinite, rect.width >= 0.5, rect.height >= 0.5 else { throw MacLensError.damaged }
        return Header(size: size, frame: rect, pixelsPerMillimeter: perMillimeter)
    }

    private static func edges(_ r: MetafileBytes, _ at: Int) throws -> (left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat) {
        (CGFloat(try r.i32(at)), CGFloat(try r.i32(at + 4)), CGFloat(try r.i32(at + 8)), CGFloat(try r.i32(at + 12)))
    }

    private static func rect(_ r: MetafileBytes, _ at: Int) throws -> CGRect {
        let edge = try edges(r, at)
        return CGRect(x: edge.left, y: edge.top, width: edge.right - edge.left, height: edge.bottom - edge.top)
    }

    private static func point(_ r: MetafileBytes, _ at: Int) throws -> CGPoint {
        CGPoint(x: CGFloat(try r.i32(at)), y: CGFloat(try r.i32(at + 4)))
    }

    private static func extent(_ r: MetafileBytes, _ at: Int) throws -> CGSize {
        CGSize(width: CGFloat(try r.i32(at)), height: CGFloat(try r.i32(at + 4)))
    }

    private static func points(_ r: MetafileBytes, _ at: Int, count: Int, short: Bool) throws -> [CGPoint] {
        let size = short ? 4 : 8
        _ = try r.slice(at, try r.product(count, size))
        return try (0..<count).map { index in
            let offset = at + index * size
            return short
                ? CGPoint(x: CGFloat(try r.i16(offset)), y: CGFloat(try r.i16(offset + 2)))
                : try point(r, offset)
        }
    }

    private static func transform(_ r: MetafileBytes, _ at: Int) throws -> CGAffineTransform {
        CGAffineTransform(
            a: try r.float(at), b: try r.float(at + 4), c: try r.float(at + 8),
            d: try r.float(at + 12), tx: try r.float(at + 16), ty: try r.float(at + 20)
        )
    }

    private static func region(_ r: MetafileBytes, _ at: Int, size: Int) throws -> [CGRect] {
        let data = MetafileBytes(bytes: try r.slice(at, size))
        guard size >= 32 else { throw MacLensError.damaged }
        let count = try data.int(8)
        _ = try data.slice(32, try data.product(count, 16))
        return try (0..<count).map { try rect(data, 32 + $0 * 16) }
    }
}

extension EMFPicture {
    private static func play(_ type: UInt32, _ r: MetafileBytes, _ canvas: MetafileCanvas) throws {
        switch type {
        case 2, 3, 4, 5, 6, 85, 86, 87, 88, 89:
            let points = try points(r, 28, count: try r.int(24), short: type >= 85)
            switch type >= 85 ? type - 83 : type {
            case 2: canvas.polyBezier(points)
            case 3: canvas.poly([points], closed: true)
            case 4: canvas.poly([points], closed: false)
            case 5: canvas.polyTo(points, curves: true)
            default: canvas.polyTo(points, curves: false)
            }
        case 7, 8, 90, 91:
            let groups = try r.int(24)
            let total = try r.int(28)
            let countBytes = try r.product(groups, 4)
            let counts = try (0..<groups).map { try r.int(32 + $0 * 4) }
            guard counts.reduce(0, +) == total else { throw MacLensError.damaged }
            let all = try points(r, 32 + countBytes, count: total, short: type >= 90)
            var start = 0
            let split = counts.map { count in
                defer { start += count }
                return Array(all[start..<start + count])
            }
            canvas.poly(split, closed: type == 8 || type == 91)
        case 56, 92:
            let count = try r.int(24)
            let short = type == 92
            let points = try points(r, 28, count: count, short: short)
            let kinds = try r.slice(28 + count * (short ? 4 : 8), count)
            canvas.polyDraw(points, types: Array(kinds))
        case 9: canvas.state.windowExtent = try extent(r, 8)
        case 10: canvas.state.windowOrigin = try point(r, 8)
        case 11: canvas.state.viewportExtent = try extent(r, 8)
        case 12: canvas.state.viewportOrigin = try point(r, 8)
        case 15: canvas.pixel(try point(r, 8), color: canvas.color(try r.u32(16)))
        case 17: canvas.state.mapMode = try r.u32(8)
        case 18: canvas.state.opaque = try r.u32(8) == 2
        case 19: canvas.state.fillRule = try r.u32(8) == 2 ? .winding : .evenOdd
        case 20: canvas.state.rop2 = try r.u32(8)
        case 21: canvas.state.stretchMode = try r.u32(8)
        case 22: canvas.state.textAlign = try r.u32(8)
        case 24: canvas.state.textColor = canvas.color(try r.u32(8))
        case 25: canvas.state.backColor = canvas.color(try r.u32(8))
        case 26: canvas.offsetClip(try point(r, 8))
        case 27: canvas.moveTo(try point(r, 8))
        case 29, 30: canvas.clipRectangle(try rect(r, 8), exclude: type == 29)
        case 31, 32:
            let x = (CGFloat(try r.i32(8)), CGFloat(try r.i32(12)))
            let y = (CGFloat(try r.i32(16)), CGFloat(try r.i32(20)))
            guard x.1 != 0, y.1 != 0 else { return }
            if type == 31 {
                canvas.state.viewportExtent.width *= x.0 / x.1
                canvas.state.viewportExtent.height *= y.0 / y.1
            } else {
                canvas.state.windowExtent.width *= x.0 / x.1
                canvas.state.windowExtent.height *= y.0 / y.1
            }
        case 33: try canvas.save()
        case 34: canvas.restore(Int(try r.i32(8)))
        case 35: canvas.state.world = try transform(r, 8)
        case 36: canvas.modifyWorld(try transform(r, 8), mode: try r.u32(32))
        case 37: canvas.select(try r.u32(8))
        case 40: canvas.delete(try r.u32(8))
        case 41:
            canvas.angleArc(center: try point(r, 8), radius: CGFloat(try r.u32(16)), start: try r.float(20), sweep: try r.float(24))
        case 42: canvas.ellipse(try rect(r, 8))
        case 43: canvas.rectangle(try rect(r, 8))
        case 44: canvas.roundRectangle(try rect(r, 8), corner: try extent(r, 24))
        case 45, 46, 47, 55:
            let kinds: [UInt32: MetafileCanvas.ArcKind] = [45: .arc, 46: .chord, 47: .pie, 55: .arcTo]
            canvas.arc(try rect(r, 8), from: try point(r, 24), to: try point(r, 32), kind: kinds[type] ?? .arc)
        case 54: canvas.lineTo(try point(r, 8))
        case 57: canvas.state.clockwise = try r.u32(8) == 2
        case 58: canvas.state.miterLimit = CGFloat(try r.u32(8))
        case 59: canvas.beginPath()
        case 60: canvas.endPath()
        case 61: canvas.closeFigure()
        case 62: canvas.paintPath(fill: true, stroke: false)
        case 63: canvas.paintPath(fill: true, stroke: true)
        case 64: canvas.paintPath(fill: false, stroke: true)
        case 66: canvas.widenPath()
        case 67:
            guard let path = canvas.takePath() else { return }
            canvas.clip(path, mode: try r.u32(8), rule: canvas.state.fillRule)
        case 68: canvas.abortPath()
        default:
            try playObject(type, r, canvas)
        }
    }
}

extension EMFPicture {
    private static func playObject(_ type: UInt32, _ r: MetafileBytes, _ canvas: MetafileCanvas) throws {
        switch type {
        case 38:
            let style = try r.u32(12)
            let color = canvas.color(try r.u32(24))
            canvas.create(try r.u32(8), .pen(MetafileCanvas.Pen(
                color: style & 0xF == 5 ? nil : color, width: CGFloat(try r.i32(16)), cosmetic: false, style: style
            )))
        case 95:
            let style = try r.u32(28)
            let hollow = try r.u32(36) == 1
            let entries = try r.int(48)
            _ = try r.slice(52, try r.product(entries, 4))
            let caps: [UInt32: CGLineCap] = [0: .round, 0x100: .square, 0x200: .butt]
            let joins: [UInt32: CGLineJoin] = [0: .round, 0x1000: .bevel, 0x2000: .miter]
            canvas.create(try r.u32(8), .pen(MetafileCanvas.Pen(
                color: style & 0xF == 5 || hollow ? nil : canvas.color(try r.u32(40)),
                width: CGFloat(try r.u32(32)), cosmetic: style & 0xF_0000 == 0, style: style,
                userDashes: try (0..<entries).map { CGFloat(try r.u32(52 + $0 * 4)) },
                cap: caps[style & 0xF00] ?? .round, join: joins[style & 0xF000] ?? .round
            )))
        case 39:
            let color = canvas.color(try r.u32(16))
            let brush: MetafileCanvas.Brush = switch try r.u32(12) {
            case 1: .none
            case 2: .hatch(try r.u32(20), color)
            default: .solid(color)
            }
            canvas.create(try r.u32(8), .brush(brush))
        case 93, 94:
            let image = try MetafileCanvas.bitmap(info: try r.slice(try r.int(16), try r.int(20)), bits: try r.slice(try r.int(24), try r.int(28)))
            canvas.create(try r.u32(8), .brush(.pattern(image)))
        case 82:
            let face = try r.utf16(40, count: 32)
            canvas.create(try r.u32(8), .font(MetafileCanvas.Font(
                face: String(face.prefix { $0 != "\0" }), height: CGFloat(try r.i32(12)), weight: Int(try r.i32(28)),
                italic: try r.u8(32) != 0, underline: try r.u8(33) != 0, strikeOut: try r.u8(34) != 0,
                symbol: try r.u8(35) == 2, escapement: CGFloat(try r.i32(20))
            )))
        case 48: canvas.selectPalette(try r.u32(8))
        case 49:
            let count = Int(try r.u16(14))
            _ = try r.slice(16, try r.product(count, 4))
            canvas.create(try r.u32(8), .palette(try (0..<count).map { try r.u32(16 + $0 * 4) & 0xFF_FFFF }))
        case 50:
            let start = try r.int(12)
            let count = try r.int(16)
            _ = try r.slice(20, try r.product(count, 4))
            let values = try (0..<count).map { try r.u32(20 + $0 * 4) & 0xFF_FFFF }
            canvas.palette(try r.u32(8)) { entries in
                for (index, value) in values.enumerated() where start + index < entries.count { entries[start + index] = value }
            }
        case 51:
            let count = try r.int(12)
            guard count <= 0x1_0000 else { throw MacLensError.damaged }
            canvas.palette(try r.u32(8)) { entries in
                entries = Array(entries.prefix(count)) + Array(repeating: 0, count: max(0, count - entries.count))
            }
        case 71:
            let rects = try region(r, 32, size: try r.int(24))
            canvas.fillRegion(canvas.region(rects, logical: true), brush: canvas.brush(try r.u32(28)) ?? MetafileCanvas.Brush.none)
        case 72:
            let rects = try region(r, 40, size: try r.int(24))
            canvas.frameRegion(
                canvas.region(rects, logical: true), brush: canvas.brush(try r.u32(28)) ?? .none,
                width: CGFloat(try r.i32(32)), height: CGFloat(try r.i32(36))
            )
        case 74:
            canvas.fillRegion(canvas.region(try region(r, 28, size: try r.int(24)), logical: true), brush: nil)
        case 75:
            let size = try r.int(8)
            let mode = try r.u32(12)
            canvas.clip(size == 0 ? nil : canvas.region(try region(r, 16, size: size), logical: false), mode: mode)
        default:
            try playPicture(type, r, canvas)
        }
    }
}

extension EMFPicture {
    private static func playPicture(_ type: UInt32, _ r: MetafileBytes, _ canvas: MetafileCanvas) throws {
        switch type {
        case 76, 77, 114, 116:
            let origin = try point(r, 24)
            let size = try extent(r, 32)
            let infoSize = try r.int(88)
            if infoSize == 0 {
                if type == 76 || type == 77 { canvas.patternFill(CGRect(origin: origin, size: size), operation: try r.u32(40)) }
                return
            }
            var image = try MetafileCanvas.bitmap(info: try r.slice(try r.int(84), infoSize), bits: try r.slice(try r.int(92), try r.int(96)))
            let source = type == 76 ? size : try extent(r, 100)
            if type == 116 {
                let key = try r.u32(40)
                let parts = [key & 0xFF, key >> 8 & 0xFF, key >> 16 & 0xFF].flatMap { [CGFloat($0), CGFloat($0)] }
                image = image.copy(maskingColorComponents: parts) ?? image
            }
            canvas.blit(
                image, source: CGRect(origin: try point(r, 44), size: source), bottomUp: false, to: origin, size: size,
                alpha: type == 114 ? CGFloat(try r.u8(42)) / 255 : 1
            )
        case 80, 81:
            let info = try r.slice(try r.int(48), try r.int(52))
            let image = try MetafileCanvas.bitmap(info: info, bits: try r.slice(try r.int(56), try r.int(60)))
            let source = CGRect(origin: try point(r, 32), size: try extent(r, 40))
            let size = type == 81 ? try extent(r, 72) : source.size
            canvas.blit(image, source: source, bottomUp: MetafileCanvas.bottomUp(info), to: try point(r, 24), size: size)
        case 83, 84:
            try text(r, 36, wide: type == 84, canvas)
        case 96, 97:
            let count = try r.int(36)
            _ = try r.slice(40, try r.product(count, 40))
            for index in 0..<count { try text(r, 40 + index * 40, wide: type == 97, canvas) }
        case 108:
            let count = try r.int(16)
            let options = try r.u32(20)
            let hasBox = options & 0x100 == 0
            let at = hasBox ? 52 : 36
            let string = options & 0x200 != 0
                ? String(bytes: try r.slice(at, count), encoding: .windowsCP1252) ?? ""
                : try r.utf16(at, count: count)
            canvas.text(string, at: try point(r, 8), dx: nil, options: options, box: hasBox ? try rect(r, 36) : nil)
        default:
            break
        }
    }

    private static func text(_ r: MetafileBytes, _ at: Int, wide: Bool, _ canvas: MetafileCanvas) throws {
        let count = try r.int(at + 8)
        let start = try r.int(at + 12)
        let options = try r.u32(at + 16)
        let hasBox = options & 0x100 == 0
        let string = wide
            ? try r.utf16(start, count: count)
            : String(bytes: try r.slice(start, count), encoding: .windowsCP1252) ?? ""
        let spacing = try r.int(at + (hasBox ? 36 : 20))
        var dx: [CGFloat]?
        if spacing > 0, count > 0 {
            let stride = options & 0x2000 != 0 ? 8 : 4
            _ = try r.slice(spacing, try r.product(count, stride))
            dx = try (0..<count).map { CGFloat(try r.i32(spacing + $0 * stride)) }
        }
        canvas.text(string, at: try point(r, at), dx: dx, options: options, box: hasBox ? try rect(r, at + 20) : nil)
    }
}
