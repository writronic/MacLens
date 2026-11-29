import CoreGraphics
import Foundation
import MacLensInterface

struct SVGClip: Sendable {
    struct Piece: Sendable {
        var segments: [SVGSegment]
        var transform: CGAffineTransform
        var evenOdd: Bool
        var clips: [SVGClip]
        var glyphs: [SVGGlyph] = []
    }

    var pieces: [Piece]
    var transform: CGAffineTransform
    var boundingBox: Bool
    var clips: [SVGClip]

    var coverage: Bool { pieces.count > 1 || pieces.first?.clips.isEmpty == false }

    var images: Int {
        clips.reduce(0) { $0 + $1.images } + (coverage ? 1 + pieces.reduce(0) { $0 + $1.clips.reduce(0) { $0 + $1.images } } : 0)
    }
}

extension SVGDocument.Builder {
    static let clipShapes: Set<String> = ["rect", "circle", "ellipse", "line", "polyline", "polygon", "path"]

    func linked(_ text: String?, _ name: String) -> Int? {
        guard var value = text?.trimmingCharacters(in: .whitespacesAndNewlines), value.hasPrefix("url("), value.hasSuffix(")") else { return nil }
        value = String(value.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
            value = String(value.dropFirst().dropLast())
        }
        guard value.hasPrefix("#"), let index = references.ids[String(value.dropFirst())], elements[index].isSVG,
              elements[index].name == name else { return nil }
        return index
    }

    mutating func spend(_ weight: Int) throws {
        extra += weight
        guard references.expanded + extra <= SVGLimits.expandedNodes else { throw MacLensError.tooLarge }
    }

    mutating func clipPath(_ declared: [String: String], _ viewport: CGSize, _ depth: Int) throws -> SVGClip? {
        guard let index = linked(declared["clip-path"], "clipPath"), depth < SVGLimits.referenceDepth, !building.contains(index) else {
            return nil
        }
        if clips[index] == nil {
            building.insert(index)
            let saved = extra
            let clip = try makeClip(index, viewport, depth)
            clips[index] = (clip, 1 + clip.pieces.count + extra - saved)
            extra = saved
            building.remove(index)
        }
        guard let (clip, weight) = clips[index] else { return nil }
        try spend(weight)
        return clip
    }

    private mutating func makeClip(_ index: Int, _ viewport: CGSize, _ depth: Int) throws -> SVGClip {
        let (style, declared) = try inherited(index)
        let attributes = elements[index].attributes
        var clip = SVGClip(pieces: [], transform: Self.transform(attributes),
                           boundingBox: attributes["clipPathUnits"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "objectBoundingBox",
                           clips: [])
        if let outer = try clipPath(declared, viewport, depth + 1) { clip.clips = [outer] }
        var joints: Set<Int> = []
        for child in children(index) where Self.passes(elements[child].attributes, languages) {
            var element = child
            var childDeclared = try resolved(sheet.declared(child), parent: declared)
            var childStyle = style.applying(childDeclared)
            var transform = Self.transform(elements[child].attributes)
            if elements[child].name == "use" {
                guard childDeclared["display"]?.trimmingCharacters(in: .whitespacesAndNewlines) != "none",
                      let target = references.targets[child], Self.passes(elements[target].attributes, languages) else { continue }
                let x = Self.length(elements[child].attributes["x"], viewport.width) ?? 0
                let y = Self.length(elements[child].attributes["y"], viewport.height) ?? 0
                transform = Self.transform(elements[target].attributes)
                    .concatenating(CGAffineTransform(translationX: x, y: y).concatenating(transform))
                childDeclared = try resolved(sheet.declared(target), parent: childDeclared)
                childStyle = childStyle.applying(childDeclared)
                element = target
            }
            guard Self.clipShapes.contains(elements[element].name) || elements[element].name == "text",
                  childDeclared["display"]?.trimmingCharacters(in: .whitespacesAndNewlines) != "none" else { continue }
            var piece: SVGClip.Piece
            if elements[element].name == "text" {
                let layout = try textLayout(element, childStyle, childDeclared, viewport)
                piece = SVGClip.Piece(segments: layout.pieces.flatMap(\.segments), transform: transform, evenOdd: false, clips: [],
                                      glyphs: layout.pieces.flatMap(\.glyphs))
                guard !piece.segments.isEmpty || !piece.glyphs.isEmpty else { continue }
            } else {
                guard childStyle.visible,
                      let segments = try geometry(elements[element].name, elements[element].attributes, viewport, joints: &joints) else { continue }
                piece = SVGClip.Piece(segments: segments, transform: transform, evenOdd: childStyle.clipEvenOdd, clips: [])
            }
            if let inner = try clipPath(childDeclared, viewport, depth + 1) { piece.clips = [inner] }
            clip.pieces.append(piece)
        }
        return clip
    }
}

extension SVGRenderer {
    static func box(_ rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY)
    }

    static func device(_ target: CGContext, _ bounds: CGRect?) -> CGRect {
        let ctm = target.ctm
        var device = target.boundingBoxOfClipPath.applying(ctm)
        if let bounds { device = device.intersection(bounds.applying(ctm)) }
        return device.integral
    }

    mutating func apply(_ clip: SVGClip, box: CGRect?, bounds: CGRect?, to target: CGContext) throws {
        var frame = clip.transform
        if clip.boundingBox {
            guard let box, box.width > 0, box.height > 0 else {
                target.clip(to: .zero)
                return
            }
            frame = Self.box(box).concatenating(frame)
        }
        for outer in clip.clips { try apply(outer, box: box, bounds: bounds, to: target) }
        guard let first = clip.pieces.first else {
            target.clip(to: .zero)
            return
        }
        if !clip.coverage {
            let path = CGMutablePath()
            path.addPath(self.path(first), transform: first.transform.concatenating(frame))
            target.addPath(path)
            target.clip(using: first.evenOdd ? .evenOdd : .winding)
            return
        }
        let ctm = target.ctm
        let device = Self.device(target, bounds)
        guard !device.isNull, !device.isInfinite, device.width >= 1, device.height >= 1,
              let canvas = CGContext(data: nil, width: Int(device.width), height: Int(device.height), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            target.clip(to: .zero)
            return
        }
        drawing.buffers += 1
        canvas.setFillColor(gray: 0, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: device.width, height: device.height))
        canvas.translateBy(x: -device.minX, y: -device.minY)
        canvas.concatenate(ctm)
        canvas.setFillColor(gray: 1, alpha: 1)
        for piece in clip.pieces {
            canvas.saveGState()
            canvas.concatenate(piece.transform.concatenating(frame))
            let path = self.path(piece)
            for inner in piece.clips { try apply(inner, box: path.boundingBoxOfPath, bounds: nil, to: canvas) }
            canvas.addPath(path)
            canvas.fillPath(using: piece.evenOdd ? .evenOdd : .winding)
            canvas.restoreGState()
        }
        guard let image = canvas.makeImage() else {
            target.clip(to: .zero)
            return
        }
        target.concatenate(ctm.inverted())
        target.clip(to: device, mask: image)
        target.concatenate(ctm)
    }
}

struct SVGMask: Sendable {
    var region: CGRect
    var boundingBox: Bool
    var contentBoundingBox: Bool
    var nodes: [SVGDocument.Node]
    var alpha: Bool
    var linearRGB: Bool
}

extension SVGDocument.Builder {
    mutating func mask(_ declared: [String: String], _ viewport: CGSize, _ depth: Int) throws -> SVGMask? {
        guard let index = linked(declared["mask"], "mask"), depth < SVGLimits.referenceDepth, !building.contains(index) else { return nil }
        if masks[index] == nil {
            building.insert(index)
            let (saved, savedExtra) = (nodes, extra)
            nodes = []
            let (style, maskDeclared) = try inherited(index)
            let attributes = elements[index].attributes
            func units(_ key: String, _ standard: String) -> Bool {
                (attributes[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? standard) == "objectBoundingBox"
            }
            let boundingBox = units("maskUnits", "objectBoundingBox")
            func value(_ key: String, _ standard: String, _ reference: Double) -> Double {
                Self.length(attributes[key] ?? standard, boundingBox ? 1 : reference) ?? Self.length(standard, boundingBox ? 1 : reference) ?? 0
            }
            let region = CGRect(x: value("x", "-10%", viewport.width), y: value("y", "-10%", viewport.height),
                                width: value("width", "120%", viewport.width), height: value("height", "120%", viewport.height))
            let next = children(index).reversed().map { child in
                Step.enter(Frame(index: child, style: style, viewport: viewport, parent: maskDeclared, depth: depth + 1, used: false))
            }
            try run(Array(next))
            let mask = SVGMask(region: region, boundingBox: boundingBox, contentBoundingBox: units("maskContentUnits", "userSpaceOnUse"),
                               nodes: nodes, alpha: maskDeclared["mask-type"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "alpha",
                               linearRGB: style.linearRGB)
            masks[index] = (mask, 1 + nodes.count + extra - savedExtra)
            (nodes, extra) = (saved, savedExtra)
            building.remove(index)
        }
        guard let (mask, weight) = masks[index] else { return nil }
        try spend(weight)
        return mask
    }
}

extension SVGRenderer {
    static func region(_ mask: SVGMask, box: CGRect?) -> CGRect? {
        guard mask.boundingBox || mask.contentBoundingBox else { return mask.region }
        guard let box, box.width > 0, box.height > 0 else { return nil }
        return mask.boundingBox ? mask.region.applying(Self.box(box)) : mask.region
    }

    mutating func apply(_ mask: SVGMask, box: CGRect?, bounds: CGRect?) throws {
        guard let region = Self.region(mask, box: box) else {
            context.clip(to: .zero)
            return
        }
        context.clip(to: region)
        let ctm = context.ctm
        let device = Self.device(context, bounds)
        guard !device.isNull, !device.isInfinite, device.width >= 1, device.height >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: Int(device.width), height: Int(device.height), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            context.clip(to: .zero)
            return
        }
        drawing.buffers += 1
        let (width, height) = (canvas.width, canvas.height)
        canvas.clear(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.translateBy(x: -device.minX, y: -device.minY)
        canvas.concatenate(ctm)
        canvas.clip(to: region)
        if mask.contentBoundingBox, let box { canvas.concatenate(Self.box(box)) }
        var inner = SVGRenderer(context: canvas, limit: limit)
        inner.outlines = outlines
        inner.pictures = pictures
        inner.base = base.concatenating(CGAffineTransform(translationX: -device.minX, y: -device.minY))
        inner.drawing = drawing
        try inner.draw(mask.nodes)
        let visited = drawing.visited
        drawing = inner.drawing
        drawing.visited = visited
        guard let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) else {
            context.clip(to: .zero)
            return
        }
        var gray = try Self.coverage(pixels, row: canvas.bytesPerRow, width: width, height: height, alpha: mask.alpha, linearRGB: mask.linearRGB)
        let image = gray.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        guard let image else {
            context.clip(to: .zero)
            return
        }
        context.concatenate(ctm.inverted())
        context.clip(to: device, mask: image)
        context.concatenate(ctm)
    }

    static func coverage(_ pixels: UnsafePointer<UInt8>, row: Int, width: Int, height: Int, alpha onlyAlpha: Bool, linearRGB: Bool) throws -> [UInt8] {
        var gray = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            if Task.isCancelled { throw CancellationError() }
            for x in 0..<width {
                let at = y * row + x * 4
                let alpha = Double(pixels[at + 3])
                var value = alpha
                if !onlyAlpha {
                    let (red, green, blue) = (Double(pixels[at]), Double(pixels[at + 1]), Double(pixels[at + 2]))
                    if linearRGB {
                        value = alpha > 0 ? alpha * (0.2125 * linear(red / alpha) + 0.7154 * linear(green / alpha)
                            + 0.0721 * linear(blue / alpha)) : 0
                    } else {
                        value = 0.2125 * red + 0.7154 * green + 0.0721 * blue
                    }
                }
                gray[y * width + x] = UInt8(min(255, max(0, value.rounded())))
            }
        }
        return gray
    }
}
