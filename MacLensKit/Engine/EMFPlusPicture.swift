import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MacLensInterface

final class EMFPlusPicture {
    enum Brush {
        case solid(CGColor)
        case hatch(UInt32, CGColor, CGColor)
        case linear(CGGradient, CGRect, CGAffineTransform)
        case radial(CGGradient, CGPoint, CGFloat, CGAffineTransform)
        case texture(CGImage, CGAffineTransform)
    }

    struct Pen {
        var brush: Brush
        var width: CGFloat
        var unit: UInt32
        var transform = CGAffineTransform.identity
        var cap = CGLineCap.butt
        var join = CGLineJoin.miter
        var miterLimit: CGFloat = 10
        var dashes: [CGFloat] = []
        var dashOffset: CGFloat = 0
        var startCap: LineCap?
        var endCap: LineCap?
    }

    struct LineCap {
        var shape: CGPath
        var filled = true
        var scale: CGFloat = 1
        var pullBack: CGFloat = 0
    }

    private struct Anchor {
        var point: CGPoint
        var out: CGPoint
        var cap: LineCap
    }

    private struct Piece {
        var type: CGPathElementType
        var points: [CGPoint]
    }

    struct Font {
        var family: String
        var size: CGFloat
        var unit: UInt32
        var style: UInt32
    }

    struct Format {
        var flags: UInt32 = 0
        var alignment: UInt32 = 0
        var lineAlignment: UInt32 = 0
    }

    enum Image {
        case bitmap(CGImage)
        case metafile(Data, windows: Bool)
    }

    indirect enum Region {
        case rect(CGRect)
        case path(CGPath)
        case empty
        case infinite
        case combine(UInt32, Region, Region)
    }

    enum Object {
        case brush(Brush)
        case pen(Pen)
        case path(CGPath)
        case region(Region)
        case image(Image)
        case font(Font)
        case format(Format)
        case other
    }

    struct State {
        var world = CGAffineTransform.identity
        var unit: UInt32 = 1
        var scale: CGFloat = 1
        var clip: CGPath?
    }

    private struct Pending {
        let id: UInt8
        let type: UInt8
        let total: Int
        var data: Data
    }

    static let comment: UInt32 = 0x2B46_4D45
    private static let maxSaved = 4096
    private static let maxDepth = 4

    let canvas: MetafileCanvas
    private(set) var playsGDI = false
    private var ended = false
    private var dpi = CGSize(width: 96, height: 96)
    private var display = true
    private var state = State()
    private var saved: [UInt32: State] = [:]
    private var objects: [UInt8: Object] = [:]
    private var pending: Pending?
    private let depth: Int
    private let limit: Int
    private let pixel: CGFloat
    private let universe: CGRect

    private init(canvas: MetafileCanvas, depth: Int, limit: Int) {
        self.canvas = canvas
        self.depth = depth
        self.limit = limit
        let ctm = canvas.context.ctm
        pixel = 1 / max(abs(ctm.a * ctm.d - ctm.b * ctm.c).squareRoot(), .ulpOfOne)
        let bounds = canvas.context.boundingBoxOfClipPath
        universe = bounds.insetBy(dx: -bounds.width, dy: -bounds.height)
    }

    static func start(_ record: MetafileBytes, canvas: MetafileCanvas, depth: Int, limit: Int) throws -> EMFPlusPicture? {
        guard let records = try records(try record.u32(0), record), records.count >= 28,
              try records.u16(0) == 0x4001 else { return nil }
        return EMFPlusPicture(canvas: canvas, depth: depth, limit: limit)
    }

    static func records(_ type: UInt32, _ record: MetafileBytes) throws -> MetafileBytes? {
        guard type == 70, record.count >= 16, try record.u32(12) == comment else { return nil }
        let size = try record.int(8)
        guard size >= 4, size <= record.count - 12 else { throw MacLensError.damaged }
        return MetafileBytes(bytes: try record.slice(16, size - 4))
    }

    func play(_ records: MetafileBytes) throws {
        var offset = 0
        while !ended, records.count - offset >= 12 {
            let type = try records.u16(offset)
            let flags = try records.u16(offset + 2)
            let size = try records.int(offset + 4)
            let dataSize = try records.int(offset + 8)
            guard size >= 12, size % 4 == 0, size <= records.count - offset, dataSize <= size - 12 else { throw MacLensError.damaged }
            playsGDI = type == 0x4004
            try play(type, flags, MetafileBytes(bytes: try records.slice(offset + 12, dataSize)))
            offset += size
        }
    }
}

extension EMFPlusPicture {
    private func play(_ type: UInt16, _ flags: UInt16, _ r: MetafileBytes) throws {
        switch type {
        case 0x4001:
            display = try r.u32(4) & 1 != 0
            let x = CGFloat(try r.u32(8))
            let y = CGFloat(try r.u32(12))
            if x > 0, y > 0 { dpi = CGSize(width: x, height: y) }
        case 0x4002: ended = true
        case 0x4008: try object(flags, r)
        case 0x4009: clear(Self.color(try r.u32(0)))
        case 0x400A, 0x400B:
            let filled = type == 0x400A
            let at = filled ? 4 : 0
            let count = try r.int(at)
            let compressed = flags & 0x4000 != 0
            _ = try r.slice(at + 4, try r.product(count, compressed ? 8 : 16))
            let path = CGMutablePath()
            for index in 0..<count { path.addRect(try Self.rect(r, at + 4 + index * (compressed ? 8 : 16), compressed: compressed)) }
            if filled { try fill(path, flags, try r.u32(0), rule: .winding) } else { stroke(path, flags) }
        default:
            try draw(type, flags, r)
        }
    }

    static func color(_ argb: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat(argb >> 16 & 0xFF) / 255, green: CGFloat(argb >> 8 & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255, alpha: CGFloat(argb >> 24) / 255
        )
    }

    static func rect(_ r: MetafileBytes, _ at: Int, compressed: Bool) throws -> CGRect {
        compressed
            ? CGRect(x: CGFloat(try r.i16(at)), y: CGFloat(try r.i16(at + 2)), width: CGFloat(try r.i16(at + 4)), height: CGFloat(try r.i16(at + 6)))
            : CGRect(x: try r.float(at), y: try r.float(at + 4), width: try r.float(at + 8), height: try r.float(at + 12))
    }

    static func matrix(_ r: MetafileBytes, _ at: Int) throws -> CGAffineTransform {
        CGAffineTransform(
            a: try r.float(at), b: try r.float(at + 4), c: try r.float(at + 8),
            d: try r.float(at + 12), tx: try r.float(at + 16), ty: try r.float(at + 20)
        )
    }

    static func points(_ r: MetafileBytes, _ at: Int, count: Int, flags: UInt16) throws -> [CGPoint] {
        if flags & 0x0800 != 0 {
            _ = try r.slice(at, try r.product(count, 2))
            var offset = at
            var last = CGPoint.zero
            return try (0..<count).map { _ in
                last.x += try integer(r, &offset)
                last.y += try integer(r, &offset)
                return last
            }
        }
        let compressed = flags & 0x4000 != 0
        let size = compressed ? 4 : 8
        _ = try r.slice(at, try r.product(count, size))
        return try (0..<count).map { index in
            let offset = at + index * size
            return compressed
                ? CGPoint(x: CGFloat(try r.i16(offset)), y: CGFloat(try r.i16(offset + 2)))
                : CGPoint(x: try r.float(offset), y: try r.float(offset + 4))
        }
    }

    private static func integer(_ r: MetafileBytes, _ offset: inout Int) throws -> CGFloat {
        let first = try r.u8(offset)
        if first & 0x80 == 0 {
            offset += 1
            return CGFloat(Int8(bitPattern: first << 1) >> 1)
        }
        let value = UInt16(first & 0x7F) << 8 | UInt16(try r.u8(offset + 1))
        offset += 2
        return CGFloat(Int16(bitPattern: value << 1) >> 1)
    }
}

extension EMFPlusPicture {
    private var transform: CGAffineTransform {
        let x = unitFactor(state.unit, dpi.width) * state.scale
        let y = unitFactor(state.unit, dpi.height) * state.scale
        return state.world.concatenating(CGAffineTransform(scaleX: x, y: y))
    }

    private func unitFactor(_ unit: UInt32, _ dpi: CGFloat) -> CGFloat {
        switch unit {
        case 1: display ? 1 : dpi / 100
        case 3: dpi / 72
        case 4: dpi
        case 5: dpi / 300
        case 6: dpi / 25.4
        default: 1
        }
    }

    private func worldLength(_ length: CGFloat, unit: UInt32) -> CGFloat {
        guard unit != 0 else { return length }
        let page = unitFactor(state.unit, dpi.width) * state.scale
        return page == 0 ? length : length * unitFactor(unit, dpi.width) / page
    }

    private func device(_ path: CGPath) -> CGPath {
        var t = transform
        return path.copy(using: &t) ?? path
    }

    private func brush(_ flags: UInt16, _ id: UInt32) -> Brush? {
        if flags & 0x8000 != 0 { return .solid(Self.color(id)) }
        guard id <= 63, case .brush(let brush) = objects[UInt8(id)] else { return nil }
        return brush
    }

    private func pen(_ id: UInt32) -> Pen? {
        guard id <= 63, case .pen(let pen) = objects[UInt8(id)] else { return nil }
        return pen
    }

    private func fill(_ path: CGPath, _ flags: UInt16, _ id: UInt32, rule: CGPathFillRule) throws {
        guard let brush = brush(flags, id) else { return }
        paint(device(path), brush, rule: rule)
    }

    private func stroke(_ path: CGPath, _ flags: UInt16) {
        stroke(path, pen: pen(UInt32(flags & 0xFF)))
    }

    private func stroke(_ path: CGPath, pen: Pen?) {
        guard let pen, !path.isEmpty else { return }
        let t = pen.transform.concatenating(transform)
        let scale = abs(t.a * t.d - t.b * t.c).squareRoot()
        let width = max(worldLength(pen.width, unit: pen.unit) * scale, pixel)
        var outline = device(path)
        var anchors: [Anchor] = []
        if pen.startCap != nil || pen.endCap != nil { (outline, anchors) = capped(outline, pen, width: width) }
        if !pen.dashes.isEmpty {
            outline = outline.copy(dashingWithPhase: pen.dashOffset * width, lengths: pen.dashes.map { max($0 * width, pixel) })
        }
        let stroked = outline.copy(strokingWithWidth: width, lineCap: pen.cap, lineJoin: pen.join, miterLimit: pen.miterLimit)
        paint(stroked, pen.brush, rule: .winding)
        for anchor in anchors {
            let size = width * anchor.cap.scale
            var t = CGAffineTransform(a: anchor.out.y * size, b: -anchor.out.x * size, c: anchor.out.x * size, d: anchor.out.y * size, tx: anchor.point.x, ty: anchor.point.y)
            guard let shape = anchor.cap.shape.copy(using: &t) else { continue }
            let drawn = anchor.cap.filled ? shape : shape.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: pen.join, miterLimit: pen.miterLimit)
            paint(drawn, pen.brush, rule: .winding)
        }
    }

    private func capped(_ path: CGPath, _ pen: Pen, width: CGFloat) -> (CGPath, [Anchor]) {
        var subpaths: [[Piece]] = []
        path.applyWithBlock { element in
            let e = element.pointee
            let count = switch e.type {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            if e.type == .moveToPoint || subpaths.isEmpty { subpaths.append([]) }
            subpaths[subpaths.count - 1].append(Piece(type: e.type, points: Array(UnsafeBufferPointer(start: e.points, count: count))))
        }
        let result = CGMutablePath()
        var anchors: [Anchor] = []
        for var sub in subpaths {
            let all = sub.flatMap(\.points)
            if !sub.contains(where: { $0.type == .closeSubpath }), let first = all.first, let last = all.last,
               let after = all.first(where: { $0 != first }), let before = all.last(where: { $0 != last }) {
                for (cap, point, other, atEnd) in [(pen.startCap, first, after, false), (pen.endCap, last, before, true)] {
                    guard let cap else { continue }
                    let length = hypot(point.x - other.x, point.y - other.y)
                    let out = CGPoint(x: (point.x - other.x) / length, y: (point.y - other.y) / length)
                    anchors.append(Anchor(point: point, out: out, cap: cap))
                    let back = min(cap.pullBack * width, length / 2)
                    let moved = { (p: CGPoint) in CGPoint(x: p.x - out.x * back, y: p.y - out.y * back) }
                    if atEnd {
                        let n = sub.count - 1
                        let k = sub[n].points.count
                        for i in max(0, k - 2)..<k { sub[n].points[i] = moved(sub[n].points[i]) }
                    } else {
                        sub[0].points[0] = moved(sub[0].points[0])
                        if sub[1].type == .addCurveToPoint { sub[1].points[0] = moved(sub[1].points[0]) }
                    }
                }
            }
            for piece in sub {
                let p = piece.points
                switch piece.type {
                case .moveToPoint: result.move(to: p[0])
                case .addLineToPoint: result.addLine(to: p[0])
                case .addQuadCurveToPoint: result.addQuadCurve(to: p[1], control: p[0])
                case .addCurveToPoint: result.addCurve(to: p[2], control1: p[0], control2: p[1])
                default: result.closeSubpath()
                }
            }
        }
        return (result, anchors)
    }

    private func clipToState() {
        guard let clip = state.clip else { return }
        canvas.context.addPath(clip)
        canvas.context.clip()
    }

    private func paint(_ path: CGPath, _ brush: Brush, rule: CGPathFillRule) {
        guard !path.isEmpty else { return }
        let context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        clipToState()
        context.addPath(path)
        if case .solid(let color) = brush {
            context.setFillColor(color)
            context.fillPath(using: rule)
            return
        }
        context.clip(using: rule)
        let box = path.boundingBoxOfPath
        switch brush {
        case .solid:
            break
        case .hatch(let style, let fore, let back):
            context.setFillColor(back)
            context.fill(box)
            if style <= 5 {
                canvas.hatch(style, in: box, color: fore)
            } else {
                context.setFillColor(fore.copy(alpha: fore.alpha / 2) ?? fore)
                context.fill(box)
            }
        case .linear(let gradient, let rect, let space):
            context.concatenate(space.concatenating(transform))
            context.drawLinearGradient(
                gradient, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        case .radial(let gradient, let center, let radius, let space):
            context.concatenate(space.concatenating(transform))
            context.drawRadialGradient(
                gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation]
            )
        case .texture(let image, let space):
            context.concatenate(space.concatenating(transform))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: -CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height)), byTiling: true)
        }
    }

    private func clear(_ color: CGColor) {
        let context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        clipToState()
        context.setBlendMode(.copy)
        context.setFillColor(color)
        context.fill(universe)
    }
}

extension EMFPlusPicture {
    private func object(_ flags: UInt16, _ r: MetafileBytes) throws {
        let id = UInt8(flags & 0xFF)
        let type = UInt8(flags >> 8 & 0x7F)
        guard id <= 63 else { throw MacLensError.damaged }
        let continues = flags & 0x8000 != 0
        if continues || pending != nil {
            var piece = try pending ?? Pending(id: id, type: type, total: r.int(0), data: Data())
            guard piece.id == id, piece.type == type, piece.total <= limit else { throw MacLensError.damaged }
            piece.data.append(contentsOf: try r.slice(continues ? 4 : 0, r.count - (continues ? 4 : 0)))
            guard piece.data.count <= piece.total + 3 else { throw MacLensError.damaged }
            pending = continues ? piece : nil
            if continues { return }
            guard piece.data.count >= piece.total else { throw MacLensError.damaged }
            let whole = piece.data.prefix(piece.total)
            try whole.withUnsafeBytes { objects[id] = try parse(type, MetafileBytes(bytes: $0)) }
        } else {
            objects[id] = try parse(type, r)
        }
    }

    private func parse(_ type: UInt8, _ r: MetafileBytes) throws -> Object {
        switch type {
        case 1: return .brush(try Self.brush(r, 0).0)
        case 2: return .pen(try pen(r))
        case 3: return .path(try Self.path(r, 0).0)
        case 4:
            var offset = 8
            return .region(try Self.region(r, &offset, depth: 0))
        case 5: return .image(try Self.image(r, 0))
        case 6:
            let length = try r.int(20)
            return .font(Font(
                family: try r.utf16(24, count: length), size: try r.float(4), unit: try r.u32(8), style: try r.u32(12)
            ))
        case 7:
            return .format(Format(flags: try r.u32(4), alignment: try r.u32(12), lineAlignment: try r.u32(16)))
        default:
            return .other
        }
    }

    static func path(_ r: MetafileBytes, _ at: Int) throws -> (CGPath, Int) {
        let count = try r.int(at + 4)
        let flags = try r.u32(at + 8)
        let points = try points(r, at + 12, count: count, flags: UInt16(truncatingIfNeeded: flags & 0x4800))
        var offset = at + 12
        if flags & 0x0800 != 0 {
            var probe = offset
            for _ in 0..<count * 2 { _ = try integer(r, &probe) }
            offset = probe
        } else {
            offset += count * (flags & 0x4000 != 0 ? 4 : 8)
        }
        var types: [UInt8] = []
        if flags & 0x0800 != 0 {
            while types.count < count {
                let run = try r.u8(offset)
                let kind = try r.u8(offset + 1)
                let length = Int(run & 0x3F)
                guard length > 0, types.count + length <= count else { throw MacLensError.damaged }
                types += Array(repeating: kind, count: length)
                offset += 2
            }
        } else {
            types = Array(try r.slice(offset, count))
            offset += count
        }
        let path = CGMutablePath()
        var index = 0
        while index < count {
            let kind = types[index] & 0x07
            if kind == 3 {
                guard index + 2 < count, !path.isEmpty else { throw MacLensError.damaged }
                path.addCurve(to: points[index + 2], control1: points[index], control2: points[index + 1])
                index += 2
            } else if kind == 0 || path.isEmpty {
                path.move(to: points[index])
            } else {
                path.addLine(to: points[index])
            }
            if types[index] & 0x80 != 0 { path.closeSubpath() }
            index += 1
        }
        return (path, (offset - at + 3) / 4 * 4)
    }

    static func region(_ r: MetafileBytes, _ offset: inout Int, depth: Int) throws -> Region {
        guard depth < 256 else { throw MacLensError.damaged }
        let type = try r.u32(offset)
        offset += 4
        switch type {
        case 1...5:
            let left = try region(r, &offset, depth: depth + 1)
            let right = try region(r, &offset, depth: depth + 1)
            return .combine(type, left, right)
        case 0x1000_0000:
            defer { offset += 16 }
            return .rect(try rect(r, offset, compressed: false))
        case 0x1000_0001:
            let length = try r.int(offset)
            let path = try Self.path(MetafileBytes(bytes: try r.slice(offset + 4, length)), 0).0
            offset += 4 + length
            return .path(path)
        case 0x1000_0002: return .empty
        case 0x1000_0003: return .infinite
        default: throw MacLensError.damaged
        }
    }
}

extension EMFPlusPicture {
    static func brush(_ r: MetafileBytes, _ at: Int) throws -> (Brush, Int) {
        switch try r.u32(at + 4) {
        case 0:
            return (.solid(color(try r.u32(at + 8))), 12)
        case 1:
            return (.hatch(try r.u32(at + 8), color(try r.u32(at + 12)), color(try r.u32(at + 16))), 20)
        case 2:
            let flags = try r.u32(at + 8)
            var offset = at + 16
            var space = CGAffineTransform.identity
            if flags & 0x02 != 0 {
                space = try matrix(r, offset)
                offset += 24
            }
            guard case .bitmap(let image) = try image(r, offset) else { return (.solid(color(0)), r.count - at) }
            return (.texture(image, space), r.count - at)
        case 3:
            return try pathGradient(r, at)
        case 4:
            let flags = try r.u32(at + 8)
            let box = try rect(r, at + 16, compressed: false)
            let start = try r.u32(at + 32)
            let end = try r.u32(at + 36)
            var offset = at + 48
            var space = CGAffineTransform.identity
            if flags & 0x02 != 0 {
                space = try matrix(r, offset)
                offset += 24
            }
            let gradient = try blend(r, &offset, flags: flags, start: start, end: end)
            return (.linear(gradient, box, space), offset - at)
        default:
            throw MacLensError.damaged
        }
    }

    private static func pathGradient(_ r: MetafileBytes, _ at: Int) throws -> (Brush, Int) {
        let flags = try r.u32(at + 8)
        let center = try r.u32(at + 16)
        let point = CGPoint(x: try r.float(at + 20), y: try r.float(at + 24))
        let count = try r.int(at + 28)
        _ = try r.slice(at + 32, try r.product(count, 4))
        let surround = count > 0 ? try r.u32(at + 32) : center
        var offset = at + 32 + count * 4
        let bounds: CGRect
        if flags & 0x01 != 0 {
            let size = try r.int(offset)
            bounds = try path(MetafileBytes(bytes: try r.slice(offset + 4, size)), 0).0.boundingBoxOfPath
            offset += 4 + size
        } else {
            let points = try points(r, offset + 4, count: try r.int(offset), flags: 0)
            offset += 4 + points.count * 8
            bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        }
        var space = CGAffineTransform.identity
        if flags & 0x02 != 0 {
            space = try matrix(r, offset)
            offset += 24
        }
        let corners = [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY),
                       CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY)]
        let radius = bounds.isNull ? 0 : corners.map { hypot($0.x - point.x, $0.y - point.y) }.max() ?? 0
        let gradient = try gradient([color(center), color(surround)], [0, 1])
        return (.radial(gradient, point, radius, space), r.count - at)
    }

    private static func blend(_ r: MetafileBytes, _ offset: inout Int, flags: UInt32, start: UInt32, end: UInt32) throws -> CGGradient {
        if flags & 0x04 != 0 {
            let count = try r.int(offset)
            _ = try r.slice(offset + 4, try r.product(count, 8))
            let positions = try (0..<count).map { try r.float(offset + 4 + $0 * 4) }
            let colors = try (0..<count).map { color(try r.u32(offset + 4 + count * 4 + $0 * 4)) }
            offset += 4 + count * 8
            if count >= 2 { return try gradient(colors, positions) }
        } else if flags & 0x08 != 0 {
            let count = try r.int(offset)
            _ = try r.slice(offset + 4, try r.product(count, 8))
            let positions = try (0..<count).map { try r.float(offset + 4 + $0 * 4) }
            let factors = try (0..<count).map { try r.float(offset + 4 + count * 4 + $0 * 4) }
            offset += 4 + count * 8
            if flags & 0x10 != 0 {
                let vertical = try r.int(offset)
                offset += 4 + (try r.product(vertical, 8))
            }
            if count >= 2 { return try gradient(factors.map { mix(start, end, $0) }, positions) }
        }
        return try gradient([color(start), color(end)], [0, 1])
    }

    private static func mix(_ start: UInt32, _ end: UInt32, _ factor: CGFloat) -> CGColor {
        let t = min(max(factor, 0), 1)
        let channel = { (shift: UInt32) in (CGFloat(start >> shift & 0xFF) * (1 - t) + CGFloat(end >> shift & 0xFF) * t) / 255 }
        return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: channel(24))
    }

    private static func gradient(_ colors: [CGColor], _ locations: [CGFloat]) throws -> CGGradient {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else { throw MacLensError.damaged }
        return gradient
    }
}

extension EMFPlusPicture {
    private func pen(_ r: MetafileBytes) throws -> Pen {
        let flags = try r.u32(8)
        var pen = Pen(brush: .solid(Self.color(0xFF00_0000)), width: try r.float(16), unit: try r.u32(12))
        var offset = 20
        let read = { (bit: UInt32, size: Int) throws -> Int? in
            guard flags & bit != 0 else { return nil }
            defer { offset += size }
            _ = try r.slice(offset, size)
            return offset
        }
        if let at = try read(0x01, 24) { pen.transform = try Self.matrix(r, at) }
        var ends: [Int32] = [0, 0]
        if let at = try read(0x02, 4) { ends[0] = try r.i32(at) }
        if let at = try read(0x04, 4) { ends[1] = try r.i32(at) }
        let joins: [Int32: CGLineJoin] = [0: .miter, 1: .bevel, 2: .round, 3: .miter]
        if let at = try read(0x08, 4) { pen.join = joins[try r.i32(at)] ?? .miter }
        if let at = try read(0x10, 4) { pen.miterLimit = max(try r.float(at), 1) }
        var style: Int32 = 0
        if let at = try read(0x20, 4) { style = try r.i32(at) }
        _ = try read(0x40, 4)
        if let at = try read(0x80, 4) { pen.dashOffset = try r.float(at) }
        var custom: [CGFloat] = []
        var customCaps: [LineCap?] = [nil, nil]
        for bit: UInt32 in [0x100, 0x200, 0x400, 0x800, 0x1000] where flags & bit != 0 {
            let count = bit == 0x200 ? 0 : try r.int(offset)
            let size = bit == 0x200 ? 4 : 4 + (bit == 0x800 || bit == 0x1000 ? count : try r.product(count, 4))
            _ = try r.slice(offset, size)
            if bit == 0x100 { custom = try (0..<count).map { try r.float(offset + 4 + $0 * 4) } }
            if bit == 0x800 || bit == 0x1000 {
                customCaps[bit == 0x800 ? 0 : 1] = try Self.customCap(MetafileBytes(bytes: try r.slice(offset + 4, count)))
            }
            offset += size
        }
        let native: [Int32: CGLineCap] = [0: .butt, 1: .square, 2: .round]
        if ends[0] == ends[1], let cap = native[ends[0]] {
            pen.cap = cap
        } else {
            pen.startCap = Self.lineCap(ends[0], customCaps[0])
            pen.endCap = Self.lineCap(ends[1], customCaps[1])
        }
        if flags & 0x100 != 0 { style = 5 }
        let patterns: [Int32: [CGFloat]] = [1: [3, 1], 2: [1, 1], 3: [3, 1, 1, 1], 4: [3, 1, 1, 1, 1, 1], 5: custom]
        pen.dashes = (patterns[style] ?? []).allSatisfy { $0 > 0 } ? patterns[style] ?? [] : []
        if offset < r.count { pen.brush = try Self.brush(MetafileBytes(bytes: try r.slice(offset, r.count - offset)), 0).0 }
        return pen
    }

    static func lineCap(_ type: Int32, _ custom: LineCap?) -> LineCap? {
        let path = CGMutablePath()
        var pullBack: CGFloat = 0
        switch type {
        case 1, 0x11: path.addRect(CGRect(x: -0.5, y: -0.5, width: 1, height: 1))
        case 2: path.addEllipse(in: CGRect(x: -0.5, y: -0.5, width: 1, height: 1))
        case 3: path.addLines(between: [CGPoint(x: -0.5, y: 0), CGPoint(x: 0.5, y: 0), CGPoint(x: 0, y: 0.5)])
        case 0x12: path.addEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2))
        case 0x13: path.addLines(between: [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: -1), CGPoint(x: -1, y: 0)])
        case 0x14:
            path.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: -1.5, y: -3), CGPoint(x: 1.5, y: -3)])
            pullBack = 1
        case 0xFF: return custom
        default: return nil
        }
        path.closeSubpath()
        return LineCap(shape: path, pullBack: pullBack)
    }

    static func customCap(_ r: MetafileBytes) throws -> LineCap? {
        switch try r.i32(4) {
        case 0:
            let flags = try r.u32(8)
            let scale = try r.float(36)
            var at = 56
            var paths: [CGPath] = []
            for bit: UInt32 in [1, 2] where flags & bit != 0 {
                let size = try r.int(at)
                paths.append(try Self.path(MetafileBytes(bytes: try r.slice(at + 4, size)), 0).0)
                at += 4 + size
            }
            guard let outline = paths.first else { return nil }
            let factor = scale > 0 ? scale : 1
            return LineCap(shape: outline, filled: flags & 1 != 0, scale: factor, pullBack: try r.float(16) * factor)
        case 1:
            let width = try r.float(8)
            let height = try r.float(12)
            guard width > 0, height > 0 else { return nil }
            let inset = try r.float(16)
            let scale = try r.float(40)
            let shape = CGMutablePath()
            shape.addLines(between: [
                CGPoint(x: 0, y: 0), CGPoint(x: -width / 2, y: -height), CGPoint(x: 0, y: inset - height), CGPoint(x: width / 2, y: -height),
            ])
            shape.closeSubpath()
            return LineCap(shape: shape, filled: try r.u32(20) != 0, scale: scale > 0 ? scale : 1, pullBack: height / width)
        default: return nil
        }
    }

    static func image(_ r: MetafileBytes, _ at: Int) throws -> Image {
        switch try r.u32(at + 4) {
        case 1:
            let format = try r.u32(at + 20)
            if try r.u32(at + 24) == 1 {
                let data = Data(try r.slice(at + 28, r.count - at - 28))
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw MacLensError.damaged }
                return .bitmap(image)
            }
            return .bitmap(try pixels(
                r, at + 28, width: Int(try r.i32(at + 8)), height: Int(try r.i32(at + 12)), stride: Int(try r.i32(at + 16)), format: format
            ))
        case 2:
            let size = try r.int(at + 12)
            let data = Data(try r.slice(at + 16, size))
            return .metafile(data, windows: try r.u32(at + 8) < 3)
        default:
            throw MacLensError.damaged
        }
    }
}

extension EMFPlusPicture {
    private static func pixels(_ r: MetafileBytes, _ at: Int, width: Int, height: Int, stride: Int, format: UInt32) throws -> CGImage {
        let index = format & 0xFF
        let sizes: [UInt32: Int] = [1: 1, 2: 4, 3: 8, 4: 16, 5: 16, 6: 16, 7: 16, 8: 24, 9: 32, 10: 32, 11: 32, 12: 48, 13: 64, 14: 64]
        guard let bits = sizes[index] else { throw MacLensError.damaged }
        try RasterPicture.checked(width: width, height: height)
        var offset = at
        var palette: [UInt32] = []
        if format & 0x1_0000 != 0 {
            let count = try r.int(offset + 4)
            _ = try r.slice(offset + 8, try r.product(count, 4))
            palette = try (0..<count).map { try r.u32(offset + 8 + $0 * 4) }
            offset += 8 + count * 4
        }
        let row = (width * bits + 7) / 8
        let step = abs(stride)
        guard step >= row else { throw MacLensError.damaged }
        let rows = try r.slice(offset, try r.product(height, step) - step + row)
        return try RasterPicture.sRGB(width: width, height: height) { out in
            for y in 0..<height {
                let line = (stride < 0 ? height - 1 - y : y) * step
                for x in 0..<width {
                    let argb = pixel(rows, line, x, bits: bits, index: index, palette: palette)
                    let alpha = argb >> 24
                    let o = (y * width + x) * 4
                    let premultiplied = index == 11 || index == 14
                    for (channel, shift) in [(0, 16), (1, 8), (2, 0)] as [(Int, UInt32)] {
                        let value = argb >> shift & 0xFF
                        out[o + channel] = UInt8(premultiplied ? min(value, alpha) : value * alpha / 255)
                    }
                    out[o + 3] = UInt8(alpha)
                }
            }
        }
    }

    private static func pixel(_ rows: UnsafeRawBufferPointer, _ line: Int, _ x: Int, bits: Int, index: UInt32, palette: [UInt32]) -> UInt32 {
        let u8 = { (at: Int) in UInt32(rows[line + at]) }
        let u16 = { (at: Int) in u8(at) | u8(at + 1) << 8 }
        let wide = { (at: Int) in u8(at + 1) }
        switch index {
        case 1, 2, 3:
            let bit = x * bits
            let value = Int(rows[line + bit / 8]) >> (8 - bits - bit % 8) & (1 << bits - 1)
            return value < palette.count ? palette[value] : 0xFF00_0000
        case 4:
            let gray = u16(x * 2) >> 8
            return 0xFF00_0000 | gray << 16 | gray << 8 | gray
        case 5, 6, 7:
            let value = u16(x * 2)
            let green = index == 6 ? (value >> 5 & 0x3F) * 255 / 63 : (value >> 5 & 0x1F) * 255 / 31
            let red = (index == 6 ? value >> 11 : value >> 10) & 0x1F
            let alpha: UInt32 = index == 7 && value & 0x8000 == 0 ? 0 : 0xFF
            return alpha << 24 | (red * 255 / 31) << 16 | green << 8 | (value & 0x1F) * 255 / 31
        case 8:
            return 0xFF00_0000 | u8(x * 3 + 2) << 16 | u8(x * 3 + 1) << 8 | u8(x * 3)
        case 9:
            return 0xFF00_0000 | u8(x * 4 + 2) << 16 | u8(x * 4 + 1) << 8 | u8(x * 4)
        case 10, 11:
            return u8(x * 4 + 3) << 24 | u8(x * 4 + 2) << 16 | u8(x * 4 + 1) << 8 | u8(x * 4)
        case 12:
            return 0xFF00_0000 | wide(x * 6 + 4) << 16 | wide(x * 6 + 2) << 8 | wide(x * 6)
        default:
            return wide(x * 8 + 6) << 24 | wide(x * 8 + 4) << 16 | wide(x * 8 + 2) << 8 | wide(x * 8)
        }
    }
}

extension EMFPlusPicture {
    private func draw(_ type: UInt16, _ flags: UInt16, _ r: MetafileBytes) throws {
        let compressed = flags & 0x4000 != 0
        switch type {
        case 0x400C:
            let path = CGMutablePath()
            path.addLines(between: try Self.points(r, 8, count: try r.int(4), flags: flags))
            path.closeSubpath()
            try fill(path, flags, try r.u32(0), rule: .evenOdd)
        case 0x400D:
            let path = CGMutablePath()
            path.addLines(between: try Self.points(r, 4, count: try r.int(0), flags: flags))
            if flags & 0x2000 != 0 { path.closeSubpath() }
            stroke(path, flags)
        case 0x400E:
            try fill(CGPath(ellipseIn: try Self.rect(r, 4, compressed: compressed), transform: nil), flags, try r.u32(0), rule: .winding)
        case 0x400F:
            stroke(CGPath(ellipseIn: try Self.rect(r, 0, compressed: compressed), transform: nil), flags)
        case 0x4010:
            let box = try Self.rect(r, 12, compressed: compressed)
            try fill(Self.arc(box, start: try r.float(4), sweep: try r.float(8), pie: true), flags, try r.u32(0), rule: .winding)
        case 0x4011, 0x4012:
            let box = try Self.rect(r, 8, compressed: compressed)
            stroke(Self.arc(box, start: try r.float(0), sweep: try r.float(4), pie: type == 0x4011), flags)
        case 0x4013:
            guard case .region(let region) = objects[UInt8(flags & 0xFF)] else { return }
            guard let brush = brush(flags, try r.u32(0)) else { return }
            paint(evaluate(region), brush, rule: .evenOdd)
        case 0x4014:
            guard case .path(let path) = objects[UInt8(flags & 0xFF)] else { return }
            try fill(path, flags, try r.u32(0), rule: .evenOdd)
        case 0x4015:
            guard case .path(let path) = objects[UInt8(flags & 0xFF)] else { return }
            stroke(path, pen: pen(try r.u32(0)))
        case 0x4016:
            let points = try Self.points(r, 12, count: try r.int(8), flags: flags)
            let path = Self.curve(points, tension: try r.float(4), closed: true, range: 0..<points.count)
            try fill(path, flags, try r.u32(0), rule: flags & 0x2000 != 0 ? .winding : .evenOdd)
        case 0x4017:
            let points = try Self.points(r, 8, count: try r.int(4), flags: flags)
            stroke(Self.curve(points, tension: try r.float(0), closed: true, range: 0..<points.count), flags)
        case 0x4018:
            let points = try Self.points(r, 16, count: try r.int(12), flags: flags)
            let first = try r.int(4)
            let segments = try r.int(8)
            guard first < points.count, segments <= points.count - 1 - first else { throw MacLensError.damaged }
            stroke(Self.curve(points, tension: try r.float(0), closed: false, range: first..<first + segments), flags)
        case 0x4019:
            let points = try Self.points(r, 4, count: try r.int(0), flags: flags)
            guard let start = points.first else { return }
            let path = CGMutablePath()
            path.move(to: start)
            var index = 1
            while index + 2 < points.count {
                path.addCurve(to: points[index + 2], control1: points[index], control2: points[index + 1])
                index += 3
            }
            stroke(path, flags)
        case 0x401A:
            let box = try Self.rect(r, 24, compressed: compressed)
            try image(flags, source: try Self.rect(r, 8, compressed: false), corners: [
                box.origin, CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY),
            ])
        case 0x401B:
            guard try r.int(24) == 3 else { throw MacLensError.damaged }
            try image(flags, source: try Self.rect(r, 8, compressed: false), corners: try Self.points(r, 28, count: 3, flags: flags))
        case 0x401C:
            try string(flags, r)
        case 0x4036:
            try driverString(flags, r)
        default:
            try change(type, flags, r)
        }
    }

    static func arc(_ box: CGRect, start: CGFloat, sweep: CGFloat, pie: Bool) -> CGPath {
        let a = box.width / 2
        let b = box.height / 2
        let angle = { (degrees: CGFloat) in atan2(a * sin(degrees * .pi / 180), b * cos(degrees * .pi / 180)) }
        let from = angle(start)
        var to = angle(start + sweep)
        if abs(sweep) >= 360 {
            to = from + (sweep < 0 ? -2 : 2) * .pi
        } else if sweep > 0, to < from {
            to += 2 * .pi
        } else if sweep < 0, to > from {
            to -= 2 * .pi
        }
        let path = CGMutablePath()
        let place = CGAffineTransform(translationX: box.midX, y: box.midY).scaledBy(x: a == 0 ? 1 : a, y: b == 0 ? 1 : b)
        if pie { path.move(to: CGPoint(x: box.midX, y: box.midY)) }
        path.addArc(center: .zero, radius: 1, startAngle: from, endAngle: to, clockwise: sweep < 0, transform: place)
        if pie { path.closeSubpath() }
        return path
    }

    static func curve(_ points: [CGPoint], tension: CGFloat, closed: Bool, range: Range<Int>) -> CGPath {
        let path = CGMutablePath()
        let count = points.count
        guard count >= 2 else { return path }
        let at = { (index: Int) -> CGPoint in
            closed ? points[(index % count + count) % count] : points[min(max(index, 0), count - 1)]
        }
        let factor = tension / 3
        let end = closed ? count : range.upperBound
        path.move(to: at(range.lowerBound))
        for index in range.lowerBound..<end {
            let p0 = at(index - 1), p1 = at(index), p2 = at(index + 1), p3 = at(index + 2)
            path.addCurve(
                to: p2,
                control1: CGPoint(x: p1.x + (p2.x - p0.x) * factor, y: p1.y + (p2.y - p0.y) * factor),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) * factor, y: p2.y - (p3.y - p1.y) * factor)
            )
        }
        if closed { path.closeSubpath() }
        return path
    }
}

extension EMFPlusPicture {
    private func change(_ type: UInt16, _ flags: UInt16, _ r: MetafileBytes) throws {
        let after = flags & 0x2000 != 0
        let multiply = { (m: CGAffineTransform) in
            self.state.world = after ? self.state.world.concatenating(m) : m.concatenating(self.state.world)
        }
        switch type {
        case 0x4025, 0x4028:
            try save(try r.u32(0))
        case 0x4026, 0x4029:
            let index = try r.u32(0)
            guard let restored = saved[index] else { return }
            state = restored
            saved = saved.filter { $0.key < index }
        case 0x4027:
            let destination = try Self.rect(r, 0, compressed: false)
            let source = try Self.rect(r, 16, compressed: false)
            try save(try r.u32(32))
            let unit = unitFactor(UInt32(flags >> 8), dpi.width) / max(unitFactor(state.unit, dpi.width) * state.scale, .ulpOfOne)
            guard source.width != 0, source.height != 0 else { return }
            let sx = destination.width * unit / source.width
            let sy = destination.height * unit / source.height
            state.world = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: destination.minX * unit - source.minX * sx, ty: destination.minY * unit - source.minY * sy)
                .concatenating(state.world)
        case 0x402A: state.world = try Self.matrix(r, 0)
        case 0x402B: state.world = .identity
        case 0x402C: multiply(try Self.matrix(r, 0))
        case 0x402D: multiply(CGAffineTransform(translationX: try r.float(0), y: try r.float(4)))
        case 0x402E: multiply(CGAffineTransform(scaleX: try r.float(0), y: try r.float(4)))
        case 0x402F: multiply(CGAffineTransform(rotationAngle: try r.float(0) * .pi / 180))
        case 0x4030:
            state.unit = UInt32(flags & 0xFF)
            state.scale = try r.float(0)
        case 0x4031: state.clip = nil
        case 0x4032: clip(device(CGPath(rect: try Self.rect(r, 0, compressed: false), transform: nil)), flags)
        case 0x4033:
            guard case .path(let path) = objects[UInt8(flags & 0xFF)] else { return }
            clip(device(path), flags)
        case 0x4034:
            guard case .region(let region) = objects[UInt8(flags & 0xFF)] else { return }
            clip(evaluate(region), flags)
        case 0x4035:
            guard let clip = state.clip else { return }
            let t = transform
            let dx = try r.float(0)
            let dy = try r.float(4)
            var shift = CGAffineTransform(translationX: dx * t.a + dy * t.c, y: dx * t.b + dy * t.d)
            state.clip = clip.copy(using: &shift)
        default:
            break
        }
    }

    private func save(_ index: UInt32) throws {
        guard saved.count < Self.maxSaved || saved[index] != nil else { throw MacLensError.damaged }
        saved[index] = state
    }

    private func clip(_ region: CGPath, _ flags: UInt16) {
        let current = state.clip ?? CGPath(rect: universe, transform: nil)
        switch flags >> 8 & 0xF {
        case 0: state.clip = region
        case 1: state.clip = current.intersection(region)
        case 2: state.clip = current.union(region)
        case 3: state.clip = current.symmetricDifference(region)
        case 4: state.clip = current.subtracting(region)
        case 5: state.clip = region.subtracting(current)
        default: break
        }
    }

    private func evaluate(_ region: Region) -> CGPath {
        switch region {
        case .rect(let box): return device(CGPath(rect: box.standardized, transform: nil))
        case .path(let path): return device(path).union(CGMutablePath(), using: .evenOdd)
        case .empty: return CGMutablePath()
        case .infinite: return CGPath(rect: universe, transform: nil)
        case .combine(let mode, let left, let right):
            let a = evaluate(left)
            let b = evaluate(right)
            switch mode {
            case 1: return a.intersection(b)
            case 2: return a.union(b)
            case 3: return a.symmetricDifference(b)
            case 4: return a.subtracting(b)
            default: return b.subtracting(a)
            }
        }
    }
}

extension EMFPlusPicture {
    private func image(_ flags: UInt16, source: CGRect, corners: [CGPoint]) throws {
        guard case .image(let image) = objects[UInt8(flags & 0xFF)] else { return }
        let t = transform
        let p = corners.map { $0.applying(t) }
        let place = CGAffineTransform(
            a: p[1].x - p[0].x, b: p[1].y - p[0].y, c: p[0].x - p[2].x, d: p[0].y - p[2].y, tx: p[2].x, ty: p[2].y
        )
        let picture: CGImage
        switch image {
        case .bitmap(let bitmap):
            let bounds = CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
            let crop = source.standardized.intersection(bounds)
            guard !crop.isNull, crop.width >= 1, crop.height >= 1 else { return }
            picture = crop == bounds ? bitmap : bitmap.cropping(to: crop) ?? bitmap
        case .metafile(let data, let windows):
            guard depth < Self.maxDepth else { return }
            let ctm = canvas.context.ctm
            let width = hypot(place.a * ctm.a + place.b * ctm.c, place.a * ctm.b + place.b * ctm.d)
            let height = hypot(place.c * ctm.a + place.d * ctm.c, place.c * ctm.b + place.d * ctm.d)
            let most = CGFloat(max(canvas.context.width, canvas.context.height))
            guard width.isFinite, height.isFinite, let space = canvas.context.colorSpace else { return }
            let size = (width: Int(min(max(width.rounded(), 1), most)), height: Int(min(max(height.rounded(), 1), most)))
            picture = windows
                ? try WMFPicture.render(data, width: size.width, height: size.height, into: space)
                : try EMFPicture.render(data, width: size.width, height: size.height, into: space, depth: depth + 1)
        }
        let context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        clipToState()
        context.concatenate(place)
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}

extension EMFPlusPicture {
    private func ctFont(_ font: Font) -> CTFont? {
        let size = worldLength(font.size, unit: font.unit)
        guard size.isFinite, size > 0 else { return nil }
        return MetafileCanvas.font(MetafileCanvas.font(named: font.family), size: size, bold: font.style & 1 != 0, italic: font.style & 2 != 0)
    }

    private func string(_ flags: UInt16, _ r: MetafileBytes) throws {
        let length = try r.int(8)
        let text = try r.utf16(28, count: length)
        let box = try Self.rect(r, 12, compressed: false)
        guard case .font(let spec) = objects[UInt8(flags & 0xFF)], let brush = brush(flags, try r.u32(0)) else { return }
        let formatID = try r.u32(4)
        var format = Format()
        if formatID <= 63, case .format(let found) = objects[UInt8(formatID)] { format = found }
        guard let font = ctFont(spec), let attributed = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary) else { return }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let advance = ascent + descent + CTFontGetLeading(font)
        let wraps = box.width > 0 && format.flags & 0x1000 == 0
        var lines: [CTLine] = []
        var start = 0
        let total = CFAttributedStringGetLength(attributed)
        while start < total, lines.count < 10_000 {
            let count = wraps ? max(CTTypesetterSuggestLineBreak(typesetter, start, Double(box.width)), 1) : total - start
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
            start += count
        }
        let share: [UInt32: CGFloat] = [1: 0.5, 2: 1]
        let height = CGFloat(lines.count) * advance
        var y = box.minY + ascent + (box.height > 0 ? (box.height - height) * (share[format.lineAlignment] ?? 0) : 0)
        let path = CGMutablePath()
        for line in lines {
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let x = box.minX + (box.width > 0 ? (box.width - width) * (share[format.alignment] ?? 0) : 0)
            outline(line, at: CGPoint(x: x, y: y), into: path)
            decorate(spec, font, from: x, width: width, baseline: y, into: path)
            y += advance
        }
        paint(device(path), brush, rule: .winding)
    }

    private func driverString(_ flags: UInt16, _ r: MetafileBytes) throws {
        let options = try r.u32(4)
        let count = try r.int(12)
        _ = try r.slice(16, try r.product(count, 10))
        guard options & 1 != 0, case .font(let spec) = objects[UInt8(flags & 0xFF)], let brush = brush(flags, try r.u32(0)) else { return }
        let characters = try (0..<count).map { try r.u16(16 + $0 * 2) }
        let positions = try Self.points(r, 16 + count * 2, count: count, flags: 0)
        guard let font = ctFont(spec) else { return }
        var glyphs = [CGGlyph](repeating: 0, count: count)
        _ = CTFontGetGlyphsForCharacters(font, characters, &glyphs, count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, count)
        let path = CGMutablePath()
        var pen = positions.first ?? .zero
        for index in 0..<count {
            let origin = options & 4 != 0 ? pen : positions[index]
            var place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: origin.x, ty: origin.y)
            if let glyph = CTFontCreatePathForGlyph(font, glyphs[index], &place) { path.addPath(glyph) }
            pen.x += advances[index].width
        }
        var matrix = CGAffineTransform.identity
        if try r.u32(8) != 0 { matrix = try Self.matrix(r, 16 + count * 10) }
        paint(device(path.copy(using: &matrix) ?? path), brush, rule: .winding)
    }

    private func outline(_ line: CTLine, at origin: CGPoint, into path: CGMutablePath) {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return }
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            guard let value = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName],
                  CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { continue }
            let font = value as! CTFont
            for (glyph, position) in zip(glyphs, positions) {
                var place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: origin.x + position.x, ty: origin.y - position.y)
                if let shape = CTFontCreatePathForGlyph(font, glyph, &place) { path.addPath(shape) }
            }
        }
    }

    private func decorate(_ spec: Font, _ font: CTFont, from x: CGFloat, width: CGFloat, baseline: CGFloat, into path: CGMutablePath) {
        let thickness = max(CTFontGetUnderlineThickness(font), pixel)
        if spec.style & 4 != 0 {
            path.addRect(CGRect(x: x, y: baseline - CTFontGetUnderlinePosition(font), width: width, height: thickness))
        }
        if spec.style & 8 != 0 {
            path.addRect(CGRect(x: x, y: baseline - CTFontGetXHeight(font) / 2, width: width, height: thickness))
        }
    }
}
