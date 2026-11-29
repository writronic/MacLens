import CoreGraphics
import CoreText
import Foundation

extension SVGDocument {
    struct Drawing: Sendable, Equatable {
        var visited = 0
        var buffers = 0
        var dashes = 0
        var solidDashes = 0
        var periods = 0
        var paddedSpreads = 0
        var tiles = 0
        var clearedPatterns = 0
        var planned = 0
    }

    @discardableResult
    func draw(in context: CGContext, width: Int, height: Int) throws -> Drawing {
        var renderer = SVGRenderer(context: context, limit: max(width, height))
        renderer.outlines = outlines.map { SVGRenderer.path($0) }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(width) / size.width, y: -CGFloat(height) / size.height)
        renderer.base = context.ctm
        var buffers = SVGBuffers(width: width, height: height)
        try buffers.plan(nodes, context.ctm, context.boundingBoxOfClipPath.applying(context.ctm))
        renderer.drawing.planned = buffers.planned
        renderer.pictures.sides = buffers.sides
        try renderer.draw(nodes)
        return renderer.drawing
    }
}

struct SVGRenderer {
    let context: CGContext
    let limit: Int
    var base = CGAffineTransform.identity
    var drawing = SVGDocument.Drawing()
    var alpha = 1.0
    var outlines: [CGPath] = []
    var pictures = SVGPictures()

    init(context: CGContext, limit: Int) {
        self.context = context
        self.limit = limit
    }

    mutating func draw(_ nodes: [SVGDocument.Node]) throws {
        var open: [(end: Int, isolated: Bool)] = []
        var alpha: [Double] = [self.alpha]
        var skip = 0
        func close() {
            guard let last = open.popLast() else { return }
            if last.isolated { context.endTransparencyLayer() }
            context.restoreGState()
            alpha.removeLast()
        }
        defer { while !open.isEmpty { close() } }
        for (index, node) in nodes.enumerated() where index >= skip {
            while let last = open.last, index >= last.end { close() }
            if drawing.visited % SVGLimits.renderCancelCheck == 0, Task.isCancelled { throw CancellationError() }
            drawing.visited += 1
            context.saveGState()
            if let clip = node.clip { context.clip(to: clip) }
            context.concatenate(node.transform)
            if let clip = node.clipPath { try apply(clip, box: node.box, bounds: node.bounds, to: context) }
            if let mask = node.mask { try apply(mask, box: node.box, bounds: node.bounds) }
            let factor = (alpha.last ?? 1) * node.opacity
            context.setAlpha(factor)
            context.setBlendMode(node.blend)
            if let filter = node.filter {
                alpha.append(factor)
                open.append((node.end, false))
                self.alpha = factor
                try apply(filter, nodes[index..<node.end], box: node.box)
                skip = node.end
                continue
            }
            if node.isolated {
                context.beginTransparencyLayer(in: node.bounds ?? context.boundingBoxOfClipPath, auxiliaryInfo: nil)
                drawing.buffers += 1
                alpha.append(1)
            } else {
                alpha.append(factor)
            }
            open.append((node.end, node.isolated))
            self.alpha = alpha.last ?? 1
            switch node.kind {
            case .group:
                break
            case .shape(let shape):
                guard node.isolated, node.blend != .normal else {
                    try paint(shape)
                    continue
                }
                context.saveGState()
                defer { context.restoreGState() }
                context.setBlendMode(.normal)
                try paint(shape)
            case .image(let image):
                guard node.isolated, node.blend != .normal else {
                    try draw(image)
                    continue
                }
                context.saveGState()
                defer { context.restoreGState() }
                context.setBlendMode(.normal)
                try draw(image)
            }
        }
    }

    static func path(_ segments: [SVGSegment]) -> CGMutablePath {
        let path = CGMutablePath()
        for segment in segments {
            switch segment {
            case .move(let point): path.move(to: point)
            case .line(let point): path.addLine(to: point)
            case .quad(let control, let point): path.addQuadCurve(to: point, control: control)
            case .cubic(let first, let second, let point): path.addCurve(to: point, control1: first, control2: second)
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    private mutating func paint(_ shape: SVGDocument.Shape) throws {
        var segments = shape.segments
        var user = CGAffineTransform.identity
        if shape.nonScaling {
            user = context.ctm.concatenating(base.inverted())
            guard user.a * user.d - user.b * user.c != 0 else { return }
            segments = segments.map { $0.applying(user) }
            context.concatenate(user.inverted())
        }
        let path = Self.path(segments)
        for glyph in shape.glyphs { path.addPath(outlines[glyph.outline], transform: glyph.transform) }
        if shape.strokeFirst, let stroke = shape.stroke { try self.stroke(path, stroke, segments, user) }
        if let fill = shape.fill {
            context.addPath(path)
            try self.fill(fill.paint, fill.evenOdd ? .evenOdd : .winding, user)
            if !shape.emoji.isEmpty { draw(shape.emoji, fill.paint) }
        }
        if !shape.strokeFirst, let stroke = shape.stroke { try self.stroke(path, stroke, segments, user) }
    }

    private mutating func stroke(_ path: CGPath, _ stroke: SVGDocument.Stroke, _ segments: [SVGSegment], _ user: CGAffineTransform) throws {
        context.setLineWidth(stroke.width)
        context.setLineCap(stroke.cap)
        context.setLineJoin(stroke.join)
        context.setMiterLimit(stroke.miterLimit)
        if stroke.dashes.isEmpty {
            context.setLineDash(phase: 0, lengths: [])
        } else {
            let count = SVGPathData.lengthBound(segments) / stroke.dashes.reduce(0, +)
            if count <= Double(SVGLimits.dashesPerPath), Double(drawing.dashes) + count <= Double(SVGLimits.dashesPerRender) {
                drawing.dashes += Int(count.rounded(.up))
                context.setLineDash(phase: stroke.dashOffset, lengths: stroke.dashes.map { CGFloat($0) })
            } else {
                drawing.solidDashes += 1
                context.setLineDash(phase: 0, lengths: [])
            }
        }
        context.addPath(path)
        if case .color(let color) = stroke.paint {
            context.setStrokeColor(Self.color(color))
            context.strokePath()
        } else {
            context.replacePathWithStrokedPath()
            try fill(stroke.paint, .winding, user)
        }
    }

    func path(_ piece: SVGClip.Piece) -> CGMutablePath {
        let path = Self.path(piece.segments)
        for glyph in piece.glyphs { path.addPath(outlines[glyph.outline], transform: glyph.transform) }
        return path
    }

    private func draw(_ emoji: [SVGEmoji], _ paint: SVGPaint) {
        context.saveGState()
        defer { context.restoreGState() }
        if case .color(let color) = paint { context.setAlpha(alpha * color.alpha) }
        context.textMatrix = .identity
        var fonts: [String: CTFont] = [:]
        for item in emoji {
            let key = "\(item.font)|\(item.size)"
            let font = fonts[key] ?? CTFontCreateWithName(item.font as CFString, item.size, nil)
            fonts[key] = font
            var glyph = item.glyph
            var origin = CGPoint.zero
            context.saveGState()
            context.concatenate(item.transform)
            CTFontDrawGlyphs(font, &glyph, &origin, 1, context)
            context.restoreGState()
        }
    }

    static func color(_ color: SVGColor) -> CGColor {
        CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}

extension SVGSegment {
    func applying(_ transform: CGAffineTransform) -> SVGSegment {
        switch self {
        case .move(let point): .move(point.applying(transform))
        case .line(let point): .line(point.applying(transform))
        case .quad(let control, let point): .quad(control.applying(transform), point.applying(transform))
        case .cubic(let first, let second, let point): .cubic(first.applying(transform), second.applying(transform), point.applying(transform))
        case .close: .close
        }
    }
}
