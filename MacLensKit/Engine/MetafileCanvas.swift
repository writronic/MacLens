import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MacLensInterface

struct MetafileBytes {
    let bytes: UnsafeRawBufferPointer

    var count: Int { bytes.count }

    func u8(_ at: Int) throws -> UInt8 {
        try check(at, 1)
        return bytes[at]
    }

    func u16(_ at: Int) throws -> UInt16 {
        try check(at, 2)
        return UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
    }

    func u32(_ at: Int) throws -> UInt32 {
        try check(at, 4)
        return bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian
    }

    func i16(_ at: Int) throws -> Int16 { Int16(bitPattern: try u16(at)) }

    func i32(_ at: Int) throws -> Int32 { Int32(bitPattern: try u32(at)) }

    func int(_ at: Int) throws -> Int { Int(try u32(at)) }

    func float(_ at: Int) throws -> CGFloat {
        let value = Float(bitPattern: try u32(at))
        guard value.isFinite else { throw MacLensError.damaged }
        return CGFloat(value)
    }

    func slice(_ at: Int, _ length: Int) throws -> UnsafeRawBufferPointer {
        try check(at, length)
        return UnsafeRawBufferPointer(rebasing: bytes[at..<at + length])
    }

    func utf16(_ at: Int, count: Int) throws -> String {
        let raw = try slice(at, try product(count, 2))
        let units = (0..<count).map { UInt16(raw[$0 * 2]) | UInt16(raw[$0 * 2 + 1]) << 8 }
        return String(decoding: units, as: UTF16.self)
    }

    func product(_ count: Int, _ size: Int) throws -> Int {
        let (total, overflow) = count.multipliedReportingOverflow(by: size)
        guard count >= 0, !overflow, total <= bytes.count else { throw MacLensError.damaged }
        return total
    }

    private func check(_ at: Int, _ length: Int) throws {
        guard at >= 0, length >= 0, at <= bytes.count, length <= bytes.count - at else { throw MacLensError.damaged }
    }
}

final class MetafileCanvas {
    struct Pen {
        var color: CGColor?
        var width: CGFloat = 0
        var cosmetic = true
        var style: UInt32 = 0
        var userDashes: [CGFloat] = []
        var cap: CGLineCap = .round
        var join: CGLineJoin = .round
    }

    enum Brush {
        case none
        case solid(CGColor)
        case hatch(UInt32, CGColor)
        case pattern(CGImage)
    }

    struct Font {
        var face = ""
        var height: CGFloat = 0
        var weight = 400
        var italic = false
        var underline = false
        var strikeOut = false
        var symbol = false
        var escapement: CGFloat = 0
    }

    enum Object {
        case pen(Pen)
        case brush(Brush)
        case font(Font)
        case palette([UInt32])
    }

    struct State {
        var pen = Pen(color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        var brush = Brush.solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        var font = Font()
        var palette: UInt32?
        var textColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        var backColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        var opaque = true
        var fillRule = CGPathFillRule.evenOdd
        var textAlign: UInt32 = 0
        var rop2: UInt32 = 13
        var stretchMode: UInt32 = 1
        var mapMode: UInt32 = 1
        var windowOrigin = CGPoint.zero
        var windowExtent = CGSize(width: 1, height: 1)
        var viewportOrigin = CGPoint.zero
        var viewportExtent = CGSize(width: 1, height: 1)
        var world = CGAffineTransform.identity
        var clip: CGPath?
        var position = CGPoint.zero
        var clockwise = false
        var miterLimit: CGFloat = 10
    }

    enum ArcKind {
        case arc
        case arcTo
        case chord
        case pie
    }

    let context: CGContext
    var state = State()
    private let pixelsPerMillimeter: CGSize
    private let scale: CGFloat
    private let universe: CGRect
    private var saved: [State] = []
    private var objects: [UInt32: Object] = [:]
    private var bracket: CGMutablePath?
    private var finished: CGPath?
    private static let maxSaved = 4096

    init(context: CGContext, frame: CGRect, pixelsPerMillimeter: CGSize) {
        self.context = context
        self.pixelsPerMillimeter = pixelsPerMillimeter
        let width = CGFloat(context.width)
        let height = CGFloat(context.height)
        scale = min(width / frame.width, height / frame.height)
        universe = frame.insetBy(dx: -frame.width, dy: -frame.height)
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: width / frame.width, y: -height / frame.height)
        context.translateBy(x: -frame.minX, y: -frame.minY)
    }

    func color(_ reference: UInt32) -> CGColor {
        var value = reference
        if reference >> 24 == 1, let handle = state.palette, case .palette(let entries) = objects[handle] {
            let index = Int(reference & 0xFFFF)
            value = index < entries.count ? entries[index] : 0
        }
        return CGColor(
            srgbRed: CGFloat(value & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value >> 16 & 0xFF) / 255, alpha: 1
        )
    }

    func create(_ index: UInt32, _ object: Object) {
        objects[index] = object
    }

    func delete(_ index: UInt32) {
        objects[index] = nil
    }

    func select(_ index: UInt32) {
        if index & 0x8000_0000 != 0 {
            selectStock(index & 0x7FFF_FFFF)
            return
        }
        switch objects[index] {
        case .pen(let pen): state.pen = pen
        case .brush(let brush): state.brush = brush
        case .font(let font): state.font = font
        case .palette: state.palette = index
        case nil: break
        }
    }

    func brush(_ index: UInt32) -> Brush? {
        if index & 0x8000_0000 != 0 {
            let current = state
            selectStock(index & 0x7FFF_FFFF)
            defer { state = current }
            return state.brush
        }
        guard case .brush(let brush) = objects[index] else { return nil }
        return brush
    }

    func selectPalette(_ index: UInt32) {
        state.palette = index & 0x8000_0000 != 0 ? nil : index
    }

    func palette(_ index: UInt32, _ update: (inout [UInt32]) -> Void) {
        guard case .palette(var entries) = objects[index] else { return }
        update(&entries)
        objects[index] = .palette(entries)
    }

    private func selectStock(_ stock: UInt32) {
        let gray = { (level: CGFloat) in Brush.solid(CGColor(srgbRed: level, green: level, blue: level, alpha: 1)) }
        switch stock {
        case 0, 18: state.brush = gray(1)
        case 1: state.brush = gray(0xC0 / 255)
        case 2: state.brush = gray(0x80 / 255)
        case 3: state.brush = gray(0x40 / 255)
        case 4: state.brush = gray(0)
        case 5: state.brush = .none
        case 6: state.pen = Pen(color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        case 7, 19: state.pen = Pen(color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        case 8: state.pen = Pen(color: nil, style: 5)
        case 10, 11, 12, 13, 14, 16, 17: state.font = Font()
        case 15: state.palette = nil
        default: break
        }
    }

    func save() throws {
        guard saved.count < Self.maxSaved else { throw MacLensError.damaged }
        saved.append(state)
    }

    func restore(_ instance: Int) {
        let index = instance < 0 ? saved.count + instance : instance - 1
        guard index >= 0, index < saved.count else { return }
        state = saved[index]
        saved.removeSubrange(index...)
    }

    func modifyWorld(_ transform: CGAffineTransform, mode: UInt32) {
        switch mode {
        case 1: state.world = .identity
        case 2: state.world = transform.concatenating(state.world)
        case 3: state.world = state.world.concatenating(transform)
        case 4: state.world = transform
        default: break
        }
    }
}

extension MetafileCanvas {
    var transform: CGAffineTransform { state.world.concatenating(page) }

    private var page: CGAffineTransform {
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        switch state.mapMode {
        case 7, 8:
            let window = state.windowExtent
            let viewport = state.viewportExtent
            if window.width != 0, window.height != 0 {
                sx = viewport.width / window.width
                sy = viewport.height / window.height
            }
            if state.mapMode == 7 {
                let both = min(abs(sx), abs(sy))
                sx = sx < 0 ? -both : both
                sy = sy < 0 ? -both : both
            }
        case 2, 3, 4, 5, 6:
            let millimeters: [UInt32: CGFloat] = [2: 0.1, 3: 0.01, 4: 0.254, 5: 0.0254, 6: 25.4 / 1440]
            let unit = millimeters[state.mapMode] ?? 1
            sx = unit * pixelsPerMillimeter.width
            sy = -unit * pixelsPerMillimeter.height
        default:
            break
        }
        return CGAffineTransform(translationX: -state.windowOrigin.x, y: -state.windowOrigin.y)
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))
            .concatenating(CGAffineTransform(translationX: state.viewportOrigin.x, y: state.viewportOrigin.y))
    }

    private var unitScale: CGFloat {
        let t = transform
        return abs(t.a * t.d - t.b * t.c).squareRoot()
    }

    private func ink(_ color: CGColor) -> CGColor {
        switch state.rop2 {
        case 1: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case 16: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        default: color
        }
    }

    private func clipToState() {
        guard let clip = state.clip else { return }
        context.addPath(clip)
        context.clip()
    }

    private func paint(_ path: CGPath, fill: Bool, stroke: Bool) {
        guard state.rop2 != 11, !path.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        clipToState()
        if fill { fillPath(path, with: state.brush) }
        if stroke { strokePath(path) }
    }

    private func fillPath(_ path: CGPath, with brush: Brush) {
        switch brush {
        case .none:
            return
        case .solid(let color):
            context.setFillColor(ink(color))
            context.addPath(path)
            context.fillPath(using: state.fillRule)
        case .hatch(let style, let color):
            context.saveGState()
            defer { context.restoreGState() }
            context.addPath(path)
            context.clip(using: state.fillRule)
            let box = path.boundingBoxOfPath
            if state.opaque {
                context.setFillColor(state.backColor)
                context.fill(box)
            }
            hatch(style, in: box, color: ink(color))
        case .pattern(let image):
            context.saveGState()
            defer { context.restoreGState() }
            context.addPath(path)
            context.clip(using: state.fillRule)
            context.scaleBy(x: 1, y: -1)
            let tile = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            context.draw(image, in: CGRect(origin: CGPoint(x: 0, y: -tile.height), size: tile), byTiling: true)
        }
    }

    func hatch(_ style: UInt32, in box: CGRect, color: CGColor) {
        let step = 8 / scale
        guard (box.width + box.height) / step < 65536 else { return }
        context.setStrokeColor(color)
        context.setLineWidth(1 / scale)
        let path = CGMutablePath()
        let start = { (value: CGFloat) in (value / step).rounded(.down) * step }
        if style == 0 || style == 4 {
            for y in stride(from: start(box.minY), through: box.maxY, by: step) {
                path.move(to: CGPoint(x: box.minX, y: y))
                path.addLine(to: CGPoint(x: box.maxX, y: y))
            }
        }
        if style == 1 || style == 4 {
            for x in stride(from: start(box.minX), through: box.maxX, by: step) {
                path.move(to: CGPoint(x: x, y: box.minY))
                path.addLine(to: CGPoint(x: x, y: box.maxY))
            }
        }
        if style == 2 || style == 5 {
            for c in stride(from: start(box.minX - box.maxY), through: box.maxX - box.minY, by: step) {
                path.move(to: CGPoint(x: c + box.minY, y: box.minY))
                path.addLine(to: CGPoint(x: c + box.maxY, y: box.maxY))
            }
        }
        if style == 3 || style == 5 {
            for c in stride(from: start(box.minX + box.minY), through: box.maxX + box.maxY, by: step) {
                path.move(to: CGPoint(x: c - box.minY, y: box.minY))
                path.addLine(to: CGPoint(x: c - box.maxY, y: box.maxY))
            }
        }
        context.addPath(path)
        context.strokePath()
    }

    private func strokePath(_ path: CGPath) {
        let pen = state.pen
        guard let color = pen.color, pen.style & 0xF != 5 else { return }
        let width = max(pen.cosmetic || pen.width == 0 ? 0 : pen.width * unitScale, 1 / scale)
        context.setStrokeColor(ink(color))
        context.setLineWidth(width)
        context.setLineCap(pen.cap)
        context.setLineJoin(pen.join)
        context.setMiterLimit(state.miterLimit)
        let pattern: [CGFloat] = switch pen.style & 0xF {
        case 1: [18, 6]
        case 2: [3, 3]
        case 3: [9, 6, 3, 6]
        case 4: [9, 3, 3, 3, 3, 3]
        case 8: [1, 1]
        default: []
        }
        if pen.style & 0xF == 7, !pen.userDashes.isEmpty {
            let unit = pen.cosmetic ? 1 / scale : unitScale
            context.setLineDash(phase: 0, lengths: pen.userDashes.map { $0 * unit })
        } else if !pattern.isEmpty {
            context.setLineDash(phase: 0, lengths: pattern.map { $0 * width })
        }
        context.addPath(path)
        context.strokePath()
    }

    private func draw(fill: Bool, _ build: (CGMutablePath) -> Void) {
        let logical = CGMutablePath()
        build(logical)
        var t = transform
        guard let device = logical.copy(using: &t) else { return }
        if let bracket {
            bracket.addPath(device)
        } else {
            paint(device, fill: fill, stroke: true)
        }
    }

    private func extend(_ build: (CGMutablePath, CGAffineTransform) -> CGPoint) {
        let t = transform
        let start = state.position.applying(t)
        if let bracket {
            if bracket.isEmpty || bracket.currentPoint != start { bracket.move(to: start) }
            state.position = build(bracket, t)
        } else {
            let path = CGMutablePath()
            path.move(to: start)
            state.position = build(path, t)
            paint(path, fill: false, stroke: true)
        }
    }

    func moveTo(_ point: CGPoint) {
        state.position = point
    }

    func lineTo(_ point: CGPoint) {
        extend { path, t in
            path.addLine(to: point.applying(t))
            return point
        }
    }

    func polyTo(_ points: [CGPoint], curves: Bool) {
        guard let last = points.last else { return }
        if curves, points.count % 3 != 0 { return }
        extend { path, t in
            if curves {
                for index in stride(from: 0, to: points.count, by: 3) {
                    path.addCurve(to: points[index + 2].applying(t), control1: points[index].applying(t), control2: points[index + 1].applying(t))
                }
            } else {
                for point in points { path.addLine(to: point.applying(t)) }
            }
            return last
        }
    }

    func poly(_ groups: [[CGPoint]], closed: Bool) {
        draw(fill: closed) { path in
            for points in groups where points.count > 1 {
                path.addLines(between: points)
                if closed { path.closeSubpath() }
            }
        }
    }

    func polyBezier(_ points: [CGPoint]) {
        guard let first = points.first, (points.count - 1) % 3 == 0 else { return }
        draw(fill: false) { path in
            path.move(to: first)
            for index in stride(from: 1, to: points.count, by: 3) {
                path.addCurve(to: points[index + 2], control1: points[index], control2: points[index + 1])
            }
        }
    }

    func polyDraw(_ points: [CGPoint], types: [UInt8]) {
        var index = 0
        while index < points.count {
            let kind = types[index] & 0x6
            if kind == 0x6 {
                moveTo(points[index])
                index += 1
            } else if kind == 0x4, index + 2 < points.count {
                polyTo(Array(points[index...index + 2]), curves: true)
                index += 3
            } else {
                lineTo(points[index])
                index += 1
            }
            if types[index - 1] & 0x1 != 0 { closeFigure() }
        }
    }

    func rectangle(_ box: CGRect) {
        draw(fill: true) { $0.addRect(box.standardized) }
    }

    func ellipse(_ box: CGRect) {
        draw(fill: true) { $0.addEllipse(in: box.standardized) }
    }

    func roundRectangle(_ box: CGRect, corner: CGSize) {
        let box = box.standardized
        let width = min(abs(corner.width) / 2, box.width / 2)
        let height = min(abs(corner.height) / 2, box.height / 2)
        draw(fill: true) { $0.addRoundedRect(in: box, cornerWidth: width, cornerHeight: height) }
    }

    func arc(_ box: CGRect, from start: CGPoint, to end: CGPoint, kind: ArcKind) {
        let box = box.standardized
        let rx = box.width / 2
        let ry = box.height / 2
        guard rx > 0, ry > 0 else { return }
        let center = CGPoint(x: box.midX, y: box.midY)
        let begin = atan2((start.y - center.y) / ry, (start.x - center.x) / rx)
        var finish = atan2((end.y - center.y) / ry, (end.x - center.x) / rx)
        let clockwise = !state.clockwise
        if begin == finish { finish = begin + (clockwise ? -2 : 2) * .pi }
        let ellipse = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: rx, y: ry)
        let first = CGPoint(x: cos(begin), y: sin(begin)).applying(ellipse)
        let last = CGPoint(x: cos(finish), y: sin(finish)).applying(ellipse)
        switch kind {
        case .arcTo:
            extend { path, t in
                path.addLine(to: first.applying(t))
                path.addArc(center: .zero, radius: 1, startAngle: begin, endAngle: finish, clockwise: clockwise, transform: ellipse.concatenating(t))
                return last
            }
        case .arc, .chord, .pie:
            draw(fill: kind != .arc) { path in
                if kind == .pie {
                    path.move(to: center)
                    path.addLine(to: first)
                } else {
                    path.move(to: first)
                }
                path.addArc(center: .zero, radius: 1, startAngle: begin, endAngle: finish, clockwise: clockwise, transform: ellipse)
                if kind != .arc { path.closeSubpath() }
            }
        }
    }

    func angleArc(center: CGPoint, radius: CGFloat, start: CGFloat, sweep: CGFloat) {
        let begin = -start * .pi / 180
        let finish = -(start + sweep) * .pi / 180
        let circle = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: radius, y: radius)
        extend { path, t in
            path.addLine(to: CGPoint(x: cos(begin), y: sin(begin)).applying(circle).applying(t))
            path.addArc(center: .zero, radius: 1, startAngle: begin, endAngle: finish, clockwise: sweep > 0, transform: circle.concatenating(t))
            return CGPoint(x: cos(finish), y: sin(finish)).applying(circle)
        }
    }

    func pixel(_ point: CGPoint, color: CGColor) {
        let device = point.applying(transform)
        let path = CGPath(rect: CGRect(x: device.x, y: device.y, width: 1, height: 1), transform: nil)
        let brush = state.brush
        state.brush = .solid(color)
        paint(path, fill: true, stroke: false)
        state.brush = brush
    }

    func region(_ rects: [CGRect], logical: Bool) -> CGPath {
        let path = CGMutablePath()
        for rect in rects { path.addRect(rect.standardized, transform: logical ? transform : .identity) }
        return path
    }

    func fillRegion(_ region: CGPath, brush: Brush?) {
        let current = state.brush
        if let brush { state.brush = brush }
        paint(region, fill: true, stroke: false)
        state.brush = current
    }

    func frameRegion(_ region: CGPath, brush: Brush, width: CGFloat, height: CGFloat) {
        let side = 2 * max(width, height) * unitScale
        let edge = region.copy(strokingWithWidth: side, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
        fillRegion(region.intersection(edge), brush: brush)
    }
}

extension MetafileCanvas {
    func beginPath() {
        bracket = CGMutablePath()
        finished = nil
    }

    func endPath() {
        finished = bracket?.copy()
        bracket = nil
    }

    func abortPath() {
        bracket = nil
        finished = nil
    }

    func closeFigure() {
        bracket?.closeSubpath()
    }

    func takePath() -> CGPath? {
        defer { finished = nil }
        return finished
    }

    func paintPath(fill: Bool, stroke: Bool) {
        guard let path = takePath() else { return }
        paint(path, fill: fill, stroke: stroke)
    }

    func widenPath() {
        guard let path = finished else { return }
        let width = max(state.pen.cosmetic || state.pen.width == 0 ? 0 : state.pen.width * unitScale, 1 / scale)
        finished = path.copy(strokingWithWidth: width, lineCap: state.pen.cap, lineJoin: state.pen.join, miterLimit: state.miterLimit)
    }

    func clip(_ region: CGPath?, mode: UInt32, rule: CGPathFillRule = .winding) {
        let current = state.clip ?? CGPath(rect: universe, transform: nil)
        guard let region else {
            if mode == 5 { state.clip = nil }
            return
        }
        switch mode {
        case 1: state.clip = current.intersection(region, using: rule)
        case 2: state.clip = current.union(region, using: rule)
        case 3: state.clip = current.symmetricDifference(region, using: rule)
        case 4: state.clip = current.subtracting(region, using: rule)
        case 5: state.clip = CGPath(rect: universe, transform: nil).intersection(region, using: rule)
        default: break
        }
    }

    func clipRectangle(_ box: CGRect, exclude: Bool) {
        var t = transform
        clip(CGPath(rect: box.standardized, transform: &t), mode: exclude ? 4 : 1)
    }

    func offsetClip(_ offset: CGPoint) {
        guard let clip = state.clip else { return }
        let t = transform
        var shift = CGAffineTransform(translationX: offset.x * t.a + offset.y * t.c, y: offset.x * t.b + offset.y * t.d)
        state.clip = clip.copy(using: &shift)
    }
}

extension MetafileCanvas {
    func text(_ string: String, at reference: CGPoint, dx: [CGFloat]?, options: UInt32, box: CGRect?) {
        guard state.rop2 != 11 else { return }
        let align = state.textAlign
        let origin = align & 1 != 0 ? state.position : reference
        let font = currentFont()
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let characters = Array(string)
        var advances: [CGFloat] = []
        if let dx {
            var unit = 0
            for character in characters {
                let end = min(unit + character.utf16.count, dx.count)
                advances.append(unit < end ? dx[unit..<end].reduce(0, +) : 0)
                unit = end
            }
        }
        let lines = dx == nil ? [line(string, font)] : characters.map { line(String($0), font) }
        let width = dx == nil ? lines.compactMap { $0 }.reduce(0) { $0 + CGFloat(CTLineGetTypographicBounds($1, nil, nil, nil)) } : advances.reduce(0, +)
        let t = transform
        let down: CGFloat = t.a * t.d - t.b * t.c < 0 ? -1 : 1
        let x: CGFloat = switch align & 6 {
        case 6: -width / 2
        case 2: -width
        default: 0
        }
        let y: CGFloat = switch align & 24 {
        case 24: 0
        case 8: -descent * down
        default: ascent * down
        }
        context.saveGState()
        defer { context.restoreGState() }
        clipToState()
        context.concatenate(t)
        if options & 2 != 0, let box {
            context.setFillColor(state.backColor)
            context.fill(box.standardized)
        }
        if options & 4 != 0, let box { context.clip(to: box.standardized) }
        context.translateBy(x: origin.x, y: origin.y)
        context.rotate(by: -down * state.font.escapement * .pi / 1800)
        if state.opaque, options & 2 == 0 {
            context.setFillColor(state.backColor)
            context.fill(CGRect(x: x, y: y - ascent * down, width: width, height: (ascent + descent) * down).standardized)
        }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -down)
        var pen = x
        for (index, line) in lines.enumerated() {
            if let line {
                context.textPosition = CGPoint(x: pen, y: y)
                CTLineDraw(line, context)
            }
            pen += index < advances.count ? advances[index] : 0
        }
        if state.font.strikeOut {
            let thickness = max(CTFontGetUnderlineThickness(font), 1 / scale)
            context.setFillColor(ink(state.textColor))
            context.fill(CGRect(x: x, y: y - CTFontGetXHeight(font) / 2 * down, width: width, height: thickness).standardized)
        }
        if align & 1 != 0 { state.position.x += width }
    }

    private func line(_ string: String, _ font: CTFont) -> CTLine? {
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: ink(state.textColor),
            kCTUnderlineStyleAttributeName: state.font.underline ? CTUnderlineStyle.single.rawValue : 0,
        ]
        guard let attributed = CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary) else { return nil }
        return CTLineCreateWithAttributedString(attributed)
    }

    static func font(named name: String) -> CTFont {
        let font = CTFontCreateWithName(name as CFString, 1, nil)
        let names = [CTFontCopyFamilyName(font), CTFontCopyFullName(font), CTFontCopyPostScriptName(font)].map { ($0 as String).lowercased() }
        guard name.isEmpty || !names.contains(name.lowercased()) else { return font }
        return CTFontCreateUIFontForLanguage(.system, 1, nil) ?? font
    }

    static func font(_ font: CTFont, size: CGFloat, bold: Bool, italic: Bool) -> CTFont {
        let sized = CTFontCreateCopyWithAttributes(font, size, nil, nil)
        var traits: CTFontSymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        guard !traits.isEmpty else { return sized }
        return CTFontCreateCopyWithSymbolicTraits(sized, size, nil, traits, traits) ?? sized
    }

    private func currentFont() -> CTFont {
        let spec = state.font
        let font = Self.font(named: spec.symbol ? "Symbol" : spec.face)
        let size: CGFloat = if spec.height > 0 {
            spec.height / max(CTFontGetAscent(font) + CTFontGetDescent(font), 0.01)
        } else if spec.height < 0 {
            -spec.height
        } else {
            12
        }
        return Self.font(font, size: size, bold: spec.weight >= 600, italic: spec.italic)
    }

    func blit(_ image: CGImage, source: CGRect, bottomUp: Bool, to origin: CGPoint, size: CGSize, alpha: CGFloat = 1) {
        let source = source.standardized
        var picture = image
        if source != CGRect(x: 0, y: 0, width: image.width, height: image.height) {
            let top = bottomUp ? CGFloat(image.height) - source.maxY : source.minY
            guard let cropped = image.cropping(to: CGRect(x: source.minX, y: top, width: source.width, height: source.height)) else { return }
            picture = cropped
        }
        context.saveGState()
        defer { context.restoreGState() }
        clipToState()
        context.concatenate(transform)
        context.concatenate(CGAffineTransform(a: size.width, b: 0, c: 0, d: -size.height, tx: origin.x, ty: origin.y + size.height))
        context.interpolationQuality = state.stretchMode == 4 ? .high : .none
        context.setAlpha(alpha)
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func patternFill(_ box: CGRect, operation: UInt32) {
        var t = transform
        let path = CGPath(rect: box.standardized, transform: &t)
        let brush = state.brush
        switch operation {
        case 0x0000_0042: state.brush = .solid(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        case 0x00FF_0062: state.brush = .solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        case 0x00AA_0029: return
        default: break
        }
        paint(path, fill: true, stroke: false)
        state.brush = brush
    }

    static func bitmap(info: UnsafeRawBufferPointer, bits: UnsafeRawBufferPointer) throws -> CGImage {
        let header = MetafileBytes(bytes: info)
        let compression = try info.count >= 20 && header.u32(0) >= 40 ? header.u32(16) : 0
        let file: Data
        if compression == 4 || compression == 5 {
            file = Data(bits)
        } else {
            let total = 14 + info.count + bits.count
            guard total <= Int(UInt32.max) else { throw MacLensError.damaged }
            var bytes = Data([0x42, 0x4D])
            for value in [UInt32(total), 0, UInt32(14 + info.count)] {
                withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
            }
            bytes.append(contentsOf: info)
            bytes.append(contentsOf: bits)
            file = bytes
        }
        guard let source = CGImageSourceCreateWithData(file as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw MacLensError.damaged }
        return image
    }

    static func packedBitmap(_ dib: UnsafeRawBufferPointer) throws -> (image: CGImage, bottomUp: Bool) {
        let header = MetafileBytes(bytes: dib)
        let size = try header.int(0)
        var entries = 0
        var entrySize = 4
        var masks = 0
        if size == 12 {
            entrySize = 3
            let depth = Int(try header.u16(10))
            entries = depth <= 8 ? 1 << depth : 0
        } else {
            guard size >= 40 else { throw MacLensError.damaged }
            let depth = Int(try header.u16(14))
            let compression = try header.u32(16)
            let used = try header.int(32)
            if compression != 4, compression != 5 { entries = used > 0 ? used : depth <= 8 ? 1 << depth : 0 }
            if size == 40 { masks = compression == 3 ? 12 : compression == 6 ? 16 : 0 }
        }
        let infoSize = size + masks + entries * entrySize
        guard infoSize <= dib.count else { throw MacLensError.damaged }
        let info = UnsafeRawBufferPointer(rebasing: dib[0..<infoSize])
        let bits = UnsafeRawBufferPointer(rebasing: dib[infoSize...])
        return (try bitmap(info: info, bits: bits), bottomUp(info))
    }

    static func bottomUp(_ info: UnsafeRawBufferPointer) -> Bool {
        let header = MetafileBytes(bytes: info)
        guard let size = try? header.u32(0) else { return true }
        if size == 12 { return true }
        return ((try? header.i32(8)) ?? 1) > 0
    }
}
