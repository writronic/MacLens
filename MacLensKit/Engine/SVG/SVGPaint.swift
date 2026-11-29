import CoreGraphics
import Foundation
import MacLensInterface

enum SVGPaint: Sendable {
    case color(SVGColor)
    case gradient(SVGGradient)
    case pattern(SVGPattern)
}

struct SVGGradient: Sendable {
    struct Stop: Sendable, Equatable {
        var offset: Double
        var color: SVGColor
    }

    enum Spread: Sendable {
        case pad
        case reflect
        case `repeat`
    }

    var radial: Bool
    var start: CGPoint
    var end: CGPoint
    var startRadius: Double
    var endRadius: Double
    var stops: [Stop]
    var spread: Spread
    var linearRGB: Bool
    var transform: CGAffineTransform
}

struct SVGPattern: Sendable {
    var tile: CGRect
    var transform: CGAffineTransform
    var content: CGAffineTransform
    var nodes: [SVGDocument.Node]
    var opacity: Double
}

extension SVGDocument.Builder {
    typealias Style = SVGDocument.Style

    struct GradientTemplate {
        var radial: Bool
        var attributes: [String: String]
        var stops: [SVGGradient.Stop]
        var linearRGB: Bool
    }

    struct PatternTemplate {
        var attributes: [String: String]
        var source: Int
        var nodes: [SVGDocument.Node]?
        var weight = 0
    }

    static let gradientShared = ["gradientUnits", "gradientTransform", "spreadMethod"]
    static let gradientOwn = ["linearGradient": ["x1", "y1", "x2", "y2"], "radialGradient": ["cx", "cy", "r", "fx", "fy", "fr"]]
    static let patternShared = ["x", "y", "width", "height", "patternUnits", "patternContentUnits", "patternTransform", "viewBox",
                                "preserveAspectRatio"]

    mutating func serve(_ paint: Style.Paint?, _ opacity: Double, _ style: Style, _ segments: [SVGSegment], _ viewport: CGSize,
                        _ depth: Int) throws -> SVGPaint? {
        switch paint {
        case nil:
            return nil
        case .color(var color)?:
            color.alpha *= opacity
            return color.alpha > 0 ? .color(color) : nil
        case .current?:
            return try serve(.color(style.color), opacity, style, segments, viewport, depth)
        case .server(let link, let fallback)?:
            if link.hasPrefix("#"), let index = references.ids[String(link.dropFirst())], elements[index].isSVG,
               let served = try server(index, opacity, segments, viewport, depth) {
                return served
            }
            return try serve(fallback, opacity, style, segments, viewport, depth)
        }
    }

    private mutating func server(_ index: Int, _ opacity: Double, _ segments: [SVGSegment], _ viewport: CGSize,
                                 _ depth: Int) throws -> SVGPaint?? {
        switch elements[index].name {
        case "linearGradient", "radialGradient":
            guard let template = try gradient(index) else { return nil }
            return gradient(template, opacity, segments, viewport)
        case "pattern":
            return try pattern(index, opacity, segments, viewport, depth)
        default:
            return nil
        }
    }

    private func chain(_ index: Int, _ kinds: Set<String>) -> [Int] {
        var chain = [index]
        var seen: Set<Int> = [index]
        while chain.count <= SVGLimits.referenceDepth, let last = chain.last,
              let link = (elements[last].attributes["href"] ?? elements[last].attributes["xlink:href"])?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              link.hasPrefix("#"), let next = references.ids[String(link.dropFirst())], elements[next].isSVG,
              kinds.contains(elements[next].name), seen.insert(next).inserted {
            chain.append(next)
        }
        return chain
    }

    func children(_ index: Int, named name: String? = nil) -> [Int] {
        elements[index].children.compactMap { child in
            guard case .element(let element) = child, elements[element].isSVG, name == nil || elements[element].name == name else { return nil }
            return element
        }
    }

    mutating func inherited(_ index: Int) throws -> (style: Style, declared: [String: String]) {
        var path: [Int] = []
        var at: Int? = index
        while let current = at, contexts[current] == nil {
            path.append(current)
            at = elements[current].parent
        }
        var context = at.flatMap { contexts[$0] } ?? (Style(), [:])
        for current in path.reversed() {
            let declared = try resolved(sheet.declared(current), parent: context.declared)
            context = (context.style.applying(declared), declared)
            contexts[current] = context
        }
        return context
    }

    private mutating func gradient(_ index: Int) throws -> GradientTemplate? {
        if let found = gradients[index] { return found }
        let name = elements[index].name
        let chain = chain(index, ["linearGradient", "radialGradient"])
        var attributes: [String: String] = [:]
        for key in Self.gradientShared + (Self.gradientOwn[name] ?? []) {
            let shared = Self.gradientShared.contains(key)
            if let value = chain.compactMap({ shared || self.elements[$0].name == name ? self.elements[$0].attributes[key] : nil }).first {
                attributes[key] = value
            }
        }
        let stopElements = chain.map { self.children($0, named: "stop") }.first { !$0.isEmpty } ?? []
        guard stopElements.count <= SVGLimits.gradientStops else { throw MacLensError.tooLarge }
        var stops: [SVGGradient.Stop] = []
        for stop in stopElements {
            let (style, declared) = try inherited(stop)
            let text = elements[stop].attributes["offset"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var offset = (text.hasSuffix("%") ? SVGValues.number(String(text.dropLast())).map { $0 / 100 } : SVGValues.number(text)) ?? 0
            offset = max(min(1, max(0, offset)), stops.last?.offset ?? 0)
            let colorText = declared["stop-color"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var color = colorText.lowercased() == "currentcolor" ? style.color
                : SVGValues.color(colorText) ?? SVGColor(red: 0, green: 0, blue: 0, alpha: 1)
            color.alpha *= declared["stop-opacity"].flatMap { Style.unit($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
            stops.append(SVGGradient.Stop(offset: offset, color: color))
        }
        let template = GradientTemplate(radial: name == "radialGradient", attributes: attributes, stops: stops,
                                        linearRGB: try inherited(index).style.linearRGB)
        gradients[index] = template
        return template
    }

    private func gradient(_ template: GradientTemplate, _ opacity: Double, _ segments: [SVGSegment], _ viewport: CGSize) -> SVGPaint?? {
        let attributes = template.attributes
        let box = attributes["gradientUnits"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "userSpaceOnUse" ? nil
            : SVGRenderer.path(segments).boundingBoxOfPath
        if let box, !(box.width > 0 && box.height > 0) { return nil }
        let diagonal = ((viewport.width * viewport.width + viewport.height * viewport.height) / 2).squareRoot()
        func value(_ key: String, _ fallback: String, _ reference: Double) -> Double {
            let text = attributes[key] ?? fallback
            return Self.length(text, box == nil ? reference : 1) ?? Self.length(fallback, box == nil ? reference : 1) ?? 0
        }
        let start: CGPoint
        let end: CGPoint
        var startRadius = 0.0
        var endRadius = 0.0
        if template.radial {
            end = CGPoint(x: value("cx", "50%", viewport.width), y: value("cy", "50%", viewport.height))
            start = CGPoint(x: attributes["fx"] == nil ? end.x : value("fx", "50%", viewport.width),
                            y: attributes["fy"] == nil ? end.y : value("fy", "50%", viewport.height))
            endRadius = value("r", "50%", diagonal)
            startRadius = value("fr", "0%", diagonal)
            if endRadius < 0 { endRadius = Self.length("50%", box == nil ? diagonal : 1) ?? 0 }
            startRadius = max(0, startRadius)
        } else {
            start = CGPoint(x: value("x1", "0%", viewport.width), y: value("y1", "0%", viewport.height))
            end = CGPoint(x: value("x2", "100%", viewport.width), y: value("y2", "0%", viewport.height))
        }
        var transform = attributes["gradientTransform"].flatMap(SVGValues.transform) ?? .identity
        guard transform.a * transform.d - transform.b * transform.c != 0 else { return nil }
        if let box {
            transform = transform.concatenating(CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY))
        }
        var stops = template.stops
        for index in stops.indices { stops[index].color.alpha *= opacity }
        guard let last = stops.last, stops.contains(where: { $0.color.alpha > 0 }) else { return .some(nil) }
        if stops.count == 1 || (template.radial ? endRadius == 0 : start == end) { return .some(.color(last.color)) }
        let spread: SVGGradient.Spread = switch attributes["spreadMethod"]?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "reflect": .reflect
        case "repeat": .repeat
        default: .pad
        }
        return .some(.gradient(SVGGradient(radial: template.radial, start: start, end: end, startRadius: startRadius, endRadius: endRadius,
                                           stops: stops, spread: spread, linearRGB: template.linearRGB, transform: transform)))
    }

    private mutating func pattern(_ index: Int, _ opacity: Double, _ segments: [SVGSegment], _ viewport: CGSize,
                                  _ depth: Int) throws -> SVGPaint?? {
        guard depth < SVGLimits.referenceDepth, !building.contains(index) else { return nil }
        if patterns[index] == nil {
            let chain = chain(index, ["pattern"])
            var attributes: [String: String] = [:]
            for key in Self.patternShared {
                if let value = chain.compactMap({ self.elements[$0].attributes[key] }).first { attributes[key] = value }
            }
            let source = chain.first { !self.children($0).isEmpty } ?? index
            patterns[index] = PatternTemplate(attributes: attributes, source: source)
        }
        guard var template = patterns[index] else { return nil }
        let attributes = template.attributes
        func units(_ key: String, _ standard: String) -> Bool {
            (attributes[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? standard) == "objectBoundingBox"
        }
        let viewBox = attributes["viewBox"].flatMap(SVGValues.viewBox)
        let tileUnits = units("patternUnits", "objectBoundingBox")
        let contentUnits = viewBox == nil && units("patternContentUnits", "userSpaceOnUse")
        var box = CGRect.null
        if tileUnits || contentUnits {
            box = SVGRenderer.path(segments).boundingBoxOfPath
            guard box.width > 0, box.height > 0 else { return nil }
        }
        func value(_ key: String, _ reference: Double, _ origin: Double, _ scale: Double) -> Double {
            tileUnits ? origin + (Self.length(attributes[key], 1) ?? 0) * scale : Self.length(attributes[key], reference) ?? 0
        }
        let tile = CGRect(x: value("x", viewport.width, box.minX, box.width), y: value("y", viewport.height, box.minY, box.height),
                          width: value("width", viewport.width, 0, box.width), height: value("height", viewport.height, 0, box.height))
        guard tile.width > 0, tile.height > 0 else { return nil }
        let transform = attributes["patternTransform"].flatMap(SVGValues.transform) ?? .identity
        guard transform.a * transform.d - transform.b * transform.c != 0 else { return nil }
        var content = CGAffineTransform.identity
        if let viewBox {
            guard viewBox.width > 0, viewBox.height > 0 else { return .some(nil) }
            let aspect = attributes["preserveAspectRatio"].flatMap(SVGValues.aspect) ?? .standard
            content = SVGDocument.viewBoxTransform(viewBox, into: CGRect(origin: .zero, size: tile.size), aspect: aspect)
        } else if contentUnits {
            content = CGAffineTransform(scaleX: box.width, y: box.height)
        }
        content = content.concatenating(CGAffineTransform(translationX: tile.minX, y: tile.minY))
        if template.nodes == nil {
            building.insert(index)
            let (saved, savedExtra) = (nodes, extra)
            nodes = []
            let (style, declared) = try inherited(template.source)
            let next = children(template.source).reversed().map { child in
                Step.enter(Frame(index: child, style: style, viewport: viewBox?.size ?? viewport, parent: declared, depth: depth + 1,
                                 used: false))
            }
            try run(Array(next))
            template.nodes = nodes
            template.weight = nodes.count + extra - savedExtra
            (nodes, extra) = (saved, savedExtra)
            building.remove(index)
            patterns[index] = template
        }
        extra += template.weight
        guard references.expanded + extra <= SVGLimits.expandedNodes else { throw MacLensError.tooLarge }
        guard let built = template.nodes, !built.isEmpty, opacity > 0 else { return .some(nil) }
        return .some(.pattern(SVGPattern(tile: tile, transform: transform, content: content, nodes: built, opacity: opacity)))
    }
}

extension SVGRenderer {
    mutating func fill(_ paint: SVGPaint, _ rule: CGPathFillRule, _ user: CGAffineTransform) throws {
        if case .color(let color) = paint {
            context.setFillColor(Self.color(color))
            context.fillPath(using: rule)
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(using: rule)
        context.concatenate(user)
        switch paint {
        case .color: break
        case .gradient(let gradient): draw(gradient)
        case .pattern(let pattern): try draw(pattern)
        }
    }

    static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private mutating func draw(_ gradient: SVGGradient) {
        guard let space = CGColorSpace(name: gradient.linearRGB ? CGColorSpace.linearSRGB : CGColorSpace.sRGB) else { return }
        let components = gradient.stops.flatMap { stop -> [CGFloat] in
            let color = stop.color
            let channels = [color.red, color.green, color.blue].map { gradient.linearRGB ? Self.linear($0) : $0 }
            return channels.map { CGFloat($0) } + [CGFloat(color.alpha)]
        }
        guard let shading = CGGradient(colorSpace: space, colorComponents: components, locations: gradient.stops.map { CGFloat($0.offset) },
                                       count: gradient.stops.count) else { return }
        context.concatenate(gradient.transform)
        let box = context.boundingBoxOfClipPath
        let pad: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY),
                       CGPoint(x: box.maxX, y: box.maxY)]
        let reflect = gradient.spread == .reflect
        if gradient.radial {
            let move = CGPoint(x: gradient.end.x - gradient.start.x, y: gradient.end.y - gradient.start.y)
            let grow = gradient.endRadius - gradient.startRadius
            let reach = grow * grow - (move.x * move.x + move.y * move.y)
            var periods = 1.0
            if gradient.spread != .pad, reach > 0, !box.isNull, !box.isInfinite {
                for corner in corners {
                    let offset = CGPoint(x: corner.x - gradient.start.x, y: corner.y - gradient.start.y)
                    let half = gradient.startRadius * grow + offset.x * move.x + offset.y * move.y
                    let rest = gradient.startRadius * gradient.startRadius - (offset.x * offset.x + offset.y * offset.y)
                    periods = max(periods, ((max(0, half * half - reach * rest).squareRoot() - half) / reach).rounded(.up))
                }
            }
            guard periods > 1, take(periods) else {
                context.drawRadialGradient(shading, startCenter: gradient.start, startRadius: gradient.startRadius, endCenter: gradient.end,
                                           endRadius: gradient.endRadius, options: pad)
                return
            }
            func circle(_ t: Double) -> (CGPoint, Double) {
                (CGPoint(x: gradient.start.x + t * move.x, y: gradient.start.y + t * move.y), gradient.startRadius + t * grow)
            }
            for period in 0..<Int(periods) {
                let flip = reflect && period % 2 == 1
                let (inner, innerRadius) = circle(Double(period + (flip ? 1 : 0)))
                let (outer, outerRadius) = circle(Double(period + (flip ? 0 : 1)))
                context.drawRadialGradient(shading, startCenter: inner, startRadius: innerRadius, endCenter: outer, endRadius: outerRadius,
                                           options: period == 0 && !flip ? .drawsBeforeStartLocation : [])
            }
            return
        }
        var axis = CGPoint(x: gradient.end.x - gradient.start.x, y: gradient.end.y - gradient.start.y)
        guard gradient.spread != .pad, !box.isNull, !box.isInfinite else {
            context.drawLinearGradient(shading, start: gradient.start, end: gradient.end, options: pad)
            return
        }
        let device = hypot(axis.x * context.ctm.a + axis.y * context.ctm.c, axis.x * context.ctm.b + axis.y * context.ctm.d)
        if device < 1 {
            axis = CGPoint(x: axis.x / device, y: axis.y / device)
        }
        let squared = axis.x * axis.x + axis.y * axis.y
        let places = corners.map { ($0.x - gradient.start.x) * axis.x / squared + ($0.y - gradient.start.y) * axis.y / squared }
        let low = (places.min() ?? 0).rounded(.down)
        let high = (places.max() ?? 1).rounded(.up)
        guard high > low, take(high - low) else {
            context.drawLinearGradient(shading, start: gradient.start, end: gradient.end, options: pad)
            return
        }
        var period = low
        while period < high {
            let first = CGPoint(x: gradient.start.x + period * axis.x, y: gradient.start.y + period * axis.y)
            let second = CGPoint(x: first.x + axis.x, y: first.y + axis.y)
            let flip = reflect && Int(period).magnitude % 2 == 1
            context.drawLinearGradient(shading, start: flip ? second : first, end: flip ? first : second, options: [])
            period += 1
        }
    }

    private mutating func take(_ periods: Double) -> Bool {
        guard periods.isFinite, Double(drawing.periods) + periods <= Double(SVGLimits.spreadPeriods) else {
            drawing.paddedSpreads += 1
            return false
        }
        drawing.periods += Int(periods)
        return true
    }

    private mutating func draw(_ pattern: SVGPattern) throws {
        context.concatenate(pattern.transform)
        let box = context.boundingBoxOfClipPath
        let tile = pattern.tile
        guard !box.isNull, !box.isInfinite else { return }
        let columns = ((box.maxX - tile.minX) / tile.width).rounded(.down) - ((box.minX - tile.minX) / tile.width).rounded(.down) + 1
        let rows = ((box.maxY - tile.minY) / tile.height).rounded(.down) - ((box.minY - tile.minY) / tile.height).rounded(.down) + 1
        let count = columns * rows
        guard count.isFinite, count <= Double(SVGLimits.tilesPerFill), Double(drawing.tiles) + count <= Double(SVGLimits.tilesPerRender) else {
            drawing.clearedPatterns += 1
            return
        }
        drawing.tiles += Int(count)
        let ctm = context.ctm
        func pixels(_ length: Double, _ scale: Double) -> Int {
            Int(min(Double(limit), max(1, (length * scale).rounded(.up))))
        }
        let width = pixels(tile.width, hypot(ctm.a, ctm.b))
        let height = pixels(tile.height, hypot(ctm.c, ctm.d))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        canvas.scaleBy(x: CGFloat(width) / tile.width, y: CGFloat(height) / tile.height)
        canvas.concatenate(pattern.content.concatenating(CGAffineTransform(translationX: -tile.minX, y: -tile.minY)))
        var inner = SVGRenderer(context: canvas, limit: limit)
        inner.outlines = outlines
        inner.pictures = pictures
        inner.base = canvas.ctm
        inner.drawing = drawing
        try inner.draw(pattern.nodes)
        let visited = drawing.visited
        drawing = inner.drawing
        drawing.visited = visited
        drawing.buffers += 1
        guard let image = canvas.makeImage() else { return }
        context.setAlpha(alpha * pattern.opacity)
        context.draw(image, in: tile, byTiling: true)
    }
}
