import CoreGraphics
import Foundation
import MacLensInterface

enum WMFPicture {
    struct Layout {
        let records: Int
        let window: CGRect
        let pixels: CGSize
    }

    struct Slots {
        private var used = Set<Int>()
        private var next = 0

        mutating func take() throws -> UInt32 {
            while used.contains(next) { next += 1 }
            guard next < 0x1_0000 else { throw MacLensError.damaged }
            used.insert(next)
            return UInt32(next)
        }

        mutating func release(_ index: UInt16) {
            if used.remove(Int(index)) != nil { next = min(next, Int(index)) }
        }
    }

    private static let placeableKey: UInt32 = 0x9AC6_CDD7
    private static let pixelsPerInch: CGFloat = 96

    static func size(_ data: Data) throws -> CGSize {
        try data.withUnsafeBytes { try layout(MetafileBytes(bytes: $0)).pixels }
    }

    static func render(_ data: Data, width: Int, height: Int, into space: CGColorSpace) throws -> CGImage {
        try RasterPicture.checked(width: width, height: height)
        return try data.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            let layout = try layout(bytes)
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: ImageRoute.alphaInfo.rawValue
            ) else { throw MacLensError.cannotOpen }
            let canvas = MetafileCanvas(
                context: context, frame: CGRect(origin: .zero, size: layout.pixels),
                pixelsPerMillimeter: CGSize(width: pixelsPerInch / 25.4, height: pixelsPerInch / 25.4)
            )
            canvas.state.mapMode = 8
            canvas.state.windowOrigin = layout.window.origin
            canvas.state.windowExtent = layout.window.size
            canvas.state.viewportExtent = layout.pixels
            var slots = Slots()
            try walk(bytes, from: layout.records) { function, record in
                try play(function, record, canvas, &slots)
            }
            guard let image = context.makeImage() else { throw MacLensError.damaged }
            return image
        }
    }

    static func layout(_ bytes: MetafileBytes) throws -> Layout {
        var start = 0
        var placeable: (box: CGRect, inch: CGFloat)?
        if bytes.count >= 4, try bytes.u32(0) == placeableKey {
            let left = CGFloat(try bytes.i16(6))
            let top = CGFloat(try bytes.i16(8))
            let right = CGFloat(try bytes.i16(10))
            let bottom = CGFloat(try bytes.i16(12))
            let inch = try bytes.u16(14)
            placeable = (CGRect(x: left, y: top, width: right - left, height: bottom - top).standardized, inch == 0 ? 1440 : CGFloat(inch))
            start = 22
        }
        guard bytes.count - start >= 18, 1...2 ~= (try bytes.u16(start)), try bytes.u16(start + 2) == 9 else { throw MacLensError.damaged }
        let records = start + 18
        if let placeable {
            guard placeable.box.width > 0, placeable.box.height > 0 else { throw MacLensError.damaged }
            let scale = pixelsPerInch / placeable.inch
            return Layout(records: records, window: placeable.box, pixels: pixels(placeable.box.size.applying(CGAffineTransform(scaleX: scale, y: scale))))
        }
        var origin = CGPoint.zero
        var extent: CGSize?
        var sawOrigin = false
        var drawn: CGRect?
        try walk(bytes, from: records) { function, record in
            switch function & 0xFF {
            case 0x0B where !sawOrigin:
                sawOrigin = true
                origin = try point(record, 6)
            case 0x0C where extent == nil:
                extent = CGSize(width: CGFloat(try record.i16(8)), height: CGFloat(try record.i16(6)))
            default:
                if let rect = try destination(function, record) { drawn = drawn.map { $0.union(rect) } ?? rect }
            }
        }
        let window: CGRect
        if let extent {
            guard extent.width != 0, extent.height != 0 else { throw MacLensError.damaged }
            window = CGRect(origin: origin, size: extent).standardized
        } else if let drawn, drawn.width > 0, drawn.height > 0 {
            window = drawn
        } else {
            throw MacLensError.damaged
        }
        return Layout(records: records, window: window, pixels: pixels(window.size))
    }

    private static func destination(_ function: UInt16, _ r: MetafileBytes) throws -> CGRect? {
        guard let at = destinationOffsets(function, r.count), r.count >= at.x + 2 else { return nil }
        return CGRect(
            x: CGFloat(try r.i16(at.x)), y: CGFloat(try r.i16(at.y)), width: CGFloat(try r.i16(at.width)), height: CGFloat(try r.i16(at.height))
        ).standardized
    }

    private static func destinationOffsets(_ function: UInt16, _ size: Int) -> (x: Int, y: Int, width: Int, height: Int)? {
        switch function & 0xFF {
        case 0x43: (26, 24, 22, 20)
        case 0x41: size <= 28 ? (26, 24, 22, 20) : (24, 22, 20, 18)
        case 0x40: size <= 24 ? (22, 20, 18, 16) : (20, 18, 16, 14)
        case 0x33: (22, 20, 18, 16)
        default: nil
        }
    }

    private static func pixels(_ size: CGSize) -> CGSize {
        CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
    }

    static func walk(_ bytes: MetafileBytes, from start: Int, _ body: (UInt16, MetafileBytes) throws -> Void) throws {
        var offset = start
        while bytes.count - offset >= 6 {
            let words = try bytes.int(offset)
            let function = try bytes.u16(offset + 4)
            let size = words * 2
            guard words >= 3, size <= bytes.count - offset else { throw MacLensError.damaged }
            if function == 0 { return }
            try body(function, MetafileBytes(bytes: try bytes.slice(offset, size)))
            offset += size
        }
    }

    private static func point(_ r: MetafileBytes, _ at: Int) throws -> CGPoint {
        CGPoint(x: CGFloat(try r.i16(at + 2)), y: CGFloat(try r.i16(at)))
    }

    private static func box(_ r: MetafileBytes, _ at: Int) throws -> CGRect {
        let bottom = CGFloat(try r.i16(at))
        let right = CGFloat(try r.i16(at + 2))
        let top = CGFloat(try r.i16(at + 4))
        let left = CGFloat(try r.i16(at + 6))
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func points(_ r: MetafileBytes, _ at: Int, count: Int) throws -> [CGPoint] {
        _ = try r.slice(at, try r.product(count, 4))
        return try (0..<count).map { CGPoint(x: CGFloat(try r.i16(at + $0 * 4)), y: CGFloat(try r.i16(at + $0 * 4 + 2))) }
    }

    private static func play(_ function: UInt16, _ r: MetafileBytes, _ canvas: MetafileCanvas, _ slots: inout Slots) throws {
        switch function & 0xFF {
        case 0x02: canvas.state.opaque = try r.u16(6) == 2
        case 0x03: canvas.state.mapMode = UInt32(try r.u16(6))
        case 0x04: canvas.state.rop2 = UInt32(try r.u16(6))
        case 0x06: canvas.state.fillRule = try r.u16(6) == 2 ? .winding : .evenOdd
        case 0x07: canvas.state.stretchMode = UInt32(try r.u16(6))
        case 0x01: canvas.state.backColor = canvas.color(try r.u32(6))
        case 0x09: canvas.state.textColor = canvas.color(try r.u32(6))
        case 0x2E: canvas.state.textAlign = UInt32(try r.u16(6))
        case 0x1E: try canvas.save()
        case 0x27: canvas.restore(Int(try r.i16(6)))
        case 0x0B: canvas.state.windowOrigin = try point(r, 6)
        case 0x0C: canvas.state.windowExtent = CGSize(width: CGFloat(try r.i16(8)), height: CGFloat(try r.i16(6)))
        case 0x0F:
            let offset = try point(r, 6)
            canvas.state.windowOrigin.x += offset.x
            canvas.state.windowOrigin.y += offset.y
        case 0x10:
            let y = (CGFloat(try r.i16(8)), CGFloat(try r.i16(6)))
            let x = (CGFloat(try r.i16(12)), CGFloat(try r.i16(10)))
            guard x.1 != 0, y.1 != 0 else { return }
            canvas.state.windowExtent.width *= x.0 / x.1
            canvas.state.windowExtent.height *= y.0 / y.1
        case 0x13: canvas.lineTo(try point(r, 6))
        case 0x14: canvas.moveTo(try point(r, 6))
        case 0x15, 0x16: canvas.clipRectangle(try box(r, 6), exclude: function & 0xFF == 0x15)
        case 0x20: canvas.offsetClip(try point(r, 6))
        case 0x17, 0x1A, 0x30:
            let kinds: [UInt16: MetafileCanvas.ArcKind] = [0x17: .arc, 0x1A: .pie, 0x30: .chord]
            canvas.arc(try box(r, 14), from: try point(r, 10), to: try point(r, 6), kind: kinds[function & 0xFF] ?? .arc)
        case 0x18: canvas.ellipse(try box(r, 6))
        case 0x1B: canvas.rectangle(try box(r, 6))
        case 0x1C: canvas.roundRectangle(try box(r, 10), corner: CGSize(width: CGFloat(try r.i16(8)), height: CGFloat(try r.i16(6))))
        case 0x1F: canvas.pixel(CGPoint(x: CGFloat(try r.i16(12)), y: CGFloat(try r.i16(10))), color: canvas.color(try r.u32(6)))
        case 0x24, 0x25: canvas.poly([try points(r, 8, count: Int(try r.u16(6)))], closed: function & 0xFF == 0x24)
        case 0x38:
            let groups = Int(try r.u16(6))
            let counts = try (0..<groups).map { Int(try r.u16(8 + $0 * 2)) }
            var at = 8 + groups * 2
            var split: [[CGPoint]] = []
            for count in counts {
                split.append(try points(r, at, count: count))
                at += count * 4
            }
            canvas.poly(split, closed: true)
        case 0x1D:
            canvas.patternFill(
                CGRect(x: CGFloat(try r.i16(16)), y: CGFloat(try r.i16(14)), width: CGFloat(try r.i16(12)), height: CGFloat(try r.i16(10))),
                operation: try r.u32(6)
            )
        case 0x21: try textOut(r, canvas)
        case 0x32: try extTextOut(r, canvas)
        default: try playObject(function, r, canvas, &slots)
        }
    }

    private static func string(_ r: MetafileBytes, _ at: Int, count: Int) throws -> String {
        String(bytes: try r.slice(at, count), encoding: .windowsCP1252) ?? ""
    }

    private static func textOut(_ r: MetafileBytes, _ canvas: MetafileCanvas) throws {
        let count = Int(try r.u16(6))
        let end = 8 + count + count % 2
        canvas.text(
            try string(r, 8, count: count), at: CGPoint(x: CGFloat(try r.i16(end + 2)), y: CGFloat(try r.i16(end))),
            dx: nil, options: 0, box: nil
        )
    }

    private static func extTextOut(_ r: MetafileBytes, _ canvas: MetafileCanvas) throws {
        let count = Int(try r.u16(10))
        let options = UInt32(try r.u16(12))
        let hasBox = options & 6 != 0
        let at = hasBox ? 22 : 14
        let end = at + count + count % 2
        let stride = options & 0x2000 != 0 ? 4 : 2
        var dx: [CGFloat]?
        if count > 0, count * stride <= r.count - end {
            dx = try (0..<count).map { CGFloat(try r.i16(end + $0 * stride)) }
        }
        let rectangle = hasBox
            ? CGRect(x: CGFloat(try r.i16(14)), y: CGFloat(try r.i16(16)), width: CGFloat(try r.i16(18)) - CGFloat(try r.i16(14)), height: CGFloat(try r.i16(20)) - CGFloat(try r.i16(16)))
            : nil
        canvas.text(
            try string(r, at, count: count), at: CGPoint(x: CGFloat(try r.i16(8)), y: CGFloat(try r.i16(6))),
            dx: dx, options: options, box: rectangle
        )
    }
}

extension WMFPicture {
    private static func playObject(_ function: UInt16, _ r: MetafileBytes, _ canvas: MetafileCanvas, _ slots: inout Slots) throws {
        switch function & 0xFF {
        case 0xFA:
            let style = UInt32(try r.u16(6))
            let color = canvas.color(try r.u32(12))
            canvas.create(try slots.take(), .pen(MetafileCanvas.Pen(
                color: style & 0xF == 5 ? nil : color, width: CGFloat(try r.i16(8)), cosmetic: false, style: style
            )))
        case 0xFC:
            let color = canvas.color(try r.u32(8))
            let brush: MetafileCanvas.Brush = switch try r.u16(6) {
            case 1: .none
            case 2: .hatch(UInt32(try r.u16(12)), color)
            default: .solid(color)
            }
            canvas.create(try slots.take(), .brush(brush))
        case 0xFB:
            let available = min(32, r.count - 24)
            guard available >= 0 else { throw MacLensError.damaged }
            let name = Array(try r.slice(24, available).prefix { $0 != 0 })
            canvas.create(try slots.take(), .font(MetafileCanvas.Font(
                face: String(bytes: name, encoding: .windowsCP1252) ?? "", height: CGFloat(try r.i16(6)), weight: Int(try r.i16(14)),
                italic: try r.u8(16) != 0, underline: try r.u8(17) != 0, strikeOut: try r.u8(18) != 0,
                symbol: try r.u8(19) == 2, escapement: CGFloat(try r.i16(10))
            )))
        case 0xF7:
            let count = Int(try r.u16(8))
            _ = try r.slice(10, try r.product(count, 4))
            canvas.create(try slots.take(), .palette(try (0..<count).map { try r.u32(10 + $0 * 4) & 0xFF_FFFF }))
        case 0x42:
            let slot = try slots.take()
            if try r.u16(6) != 3 {
                canvas.create(slot, .brush(.pattern(try MetafileCanvas.packedBitmap(try r.slice(10, r.count - 10)).image)))
            }
        case 0xF9, 0xFF: _ = try slots.take()
        case 0xF0:
            let index = try r.u16(6)
            slots.release(index)
            canvas.delete(UInt32(index))
        case 0x2D: canvas.select(UInt32(try r.u16(6)))
        case 0x34: canvas.selectPalette(UInt32(try r.u16(6)))
        default: try playPicture(function, r, canvas)
        }
    }
}

extension WMFPicture {
    private static func playPicture(_ function: UInt16, _ r: MetafileBytes, _ canvas: MetafileCanvas) throws {
        guard let at = destinationOffsets(function, r.count) else { return }
        switch function & 0xFF {
        case 0x43:
            guard r.count > 28 else { return }
            try draw(r, dib: 28, source: (x: 18, y: 16, width: 14, height: 12), destination: at, canvas)
        case 0x41:
            if r.count > 28 {
                try draw(r, dib: 26, source: (x: 16, y: 14, width: 12, height: 10), destination: at, canvas)
            } else {
                try fill(r, at, canvas)
            }
        case 0x40:
            if r.count > 24 {
                try draw(r, dib: 22, source: (x: 12, y: 10, width: 16, height: 14), destination: at, canvas)
            } else {
                try fill(r, at, canvas)
            }
        case 0x33:
            guard r.count > 24 else { return }
            try draw(r, dib: 24, source: (x: 14, y: 12, width: 18, height: 16), destination: at, canvas)
        default:
            break
        }
    }

    private static func draw(
        _ r: MetafileBytes, dib: Int, source: (x: Int, y: Int, width: Int, height: Int),
        destination: (x: Int, y: Int, width: Int, height: Int), _ canvas: MetafileCanvas
    ) throws {
        let (image, bottomUp) = try MetafileCanvas.packedBitmap(try r.slice(dib, r.count - dib))
        let from = CGRect(
            x: CGFloat(try r.i16(source.x)), y: CGFloat(try r.i16(source.y)),
            width: CGFloat(try r.i16(source.width)), height: CGFloat(try r.i16(source.height))
        )
        canvas.blit(
            image, source: from, bottomUp: bottomUp,
            to: CGPoint(x: CGFloat(try r.i16(destination.x)), y: CGFloat(try r.i16(destination.y))),
            size: CGSize(width: CGFloat(try r.i16(destination.width)), height: CGFloat(try r.i16(destination.height)))
        )
    }

    private static func fill(_ r: MetafileBytes, _ at: (x: Int, y: Int, width: Int, height: Int), _ canvas: MetafileCanvas) throws {
        canvas.patternFill(
            CGRect(x: CGFloat(try r.i16(at.x)), y: CGFloat(try r.i16(at.y)), width: CGFloat(try r.i16(at.width)), height: CGFloat(try r.i16(at.height))),
            operation: try r.u32(6)
        )
    }
}
