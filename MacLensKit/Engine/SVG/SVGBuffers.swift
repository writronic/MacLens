import CoreGraphics
import Foundation
import MacLensInterface

struct SVGBuffers {
    let target: Double
    let limit: Int
    var live = 0.0
    var total = 0.0
    var planned = 0
    var sides: [Int: Int] = [:]
    var pixels = 0.0
    var filters = 0

    init(width: Int, height: Int) {
        target = Double(width) * Double(height) * 4
        limit = max(width, height)
    }

    static func area(_ rect: CGRect) -> Double {
        rect.isNull || rect.isInfinite ? 0 : Double(rect.width * rect.height)
    }

    mutating func reserve(_ bytes: Double) throws {
        planned += 1
        live += bytes
        total += bytes
        guard live <= SVGLimits.liveBuffers * target, total <= SVGLimits.renderBuffers * target else { throw MacLensError.tooLarge }
    }

    mutating func plan(_ nodes: [SVGDocument.Node], _ start: CGAffineTransform, _ area: CGRect) throws {
        var open: [(end: Int, ctm: CGAffineTransform, clip: CGRect, bytes: Double)] = []
        defer { live -= open.reduce(0) { $0 + $1.bytes } }
        for (index, node) in nodes.enumerated() {
            while let last = open.last, index >= last.end {
                live -= last.bytes
                open.removeLast()
            }
            let parent = open.last?.ctm ?? start
            var clip = open.last?.clip ?? area
            if let rect = node.clip { clip = clip.intersection(rect.applying(parent)) }
            let ctm = node.transform.concatenating(parent)
            let before = live
            func device(_ rect: CGRect) -> CGRect {
                guard let bounds = node.bounds else { return rect.integral }
                return rect.intersection(bounds.applying(ctm)).integral
            }
            if let clipPath = node.clipPath, !clipPath.boundingBox || node.box.map({ $0.width > 0 && $0.height > 0 }) == true,
               Self.area(device(clip)) > 0 {
                for _ in 0..<clipPath.images { try reserve(Self.area(device(clip))) }
            }
            if let mask = node.mask {
                clip = device(clip.intersection(SVGRenderer.region(mask, box: node.box)?.applying(ctm) ?? .null))
                if Self.area(clip) > 0 {
                    try reserve(Self.area(clip) * 5)
                    var content = ctm
                    if mask.contentBoundingBox, let box = node.box { content = SVGRenderer.box(box).concatenating(ctm) }
                    try plan(mask.nodes, content, clip)
                    live -= Self.area(clip) * 4
                }
            }
            if let filter = node.filter {
                filters += 1
                guard filters <= SVGLimits.filtersPerRender else { throw MacLensError.tooLarge }
                let region = filter.primitives.isEmpty ? nil : filter.area(node.box)
                clip = region.map { filter.device($0, ctm, node.box, clip: clip, limit: limit) } ?? .null
                if Self.area(clip) > 0 { try reserve(Self.area(clip) * 4 * pow(filter.resolution(clip), 2)) }
            }
            if case .image(let image) = node.kind { try plan(image, ctm, clip) }
            if node.isolated { try reserve(Self.area((node.bounds?.applying(ctm) ?? clip).intersection(clip)) * 4) }
            if case .shape(let shape) = node.kind {
                for case .pattern(let pattern)? in [shape.fill?.paint, shape.stroke?.paint] {
                    let tile = pattern.transform.concatenating(ctm)
                    let width = min(Double(limit), max(1, pattern.tile.width * hypot(tile.a, tile.b)))
                    let height = min(Double(limit), max(1, pattern.tile.height * hypot(tile.c, tile.d)))
                    try reserve(width * height * 4)
                    let canvas = pattern.content.concatenating(CGAffineTransform(translationX: -pattern.tile.minX, y: -pattern.tile.minY))
                        .concatenating(CGAffineTransform(scaleX: width / pattern.tile.width, y: height / pattern.tile.height))
                    try plan(pattern.nodes, canvas, CGRect(x: 0, y: 0, width: width, height: height))
                    live -= width * height * 4
                }
            }
            open.append((node.end, ctm, clip, live - before))
        }
    }

    mutating func plan(_ image: SVGImage, _ ctm: CGAffineTransform, _ clip: CGRect) throws {
        let place = image.placement.concatenating(ctm)
        if let document = image.source.document {
            try plan(document.nodes, place, clip.intersection(image.rect.applying(ctm)))
            return
        }
        let source = image.source
        if sides[source.key] == nil {
            guard pixels + source.pixels <= SVGLimits.renderImagePixels else { return }
            pixels += source.pixels
        }
        let needed = max(source.size.width * hypot(place.a, place.b), source.size.height * hypot(place.c, place.d)).rounded(.up)
        let side = Int(min(Double(limit), max(source.size.width, source.size.height), max(1, needed)))
        sides[source.key] = max(sides[source.key] ?? 0, side)
    }
}
