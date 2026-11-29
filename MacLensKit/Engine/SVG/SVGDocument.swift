import CoreGraphics
import CoreText
import Foundation
import MacLensInterface

struct SVGDocument: Sendable {
    static let fontSize = 16.0

    struct Fill: Sendable {
        var paint: SVGPaint
        var evenOdd: Bool
    }

    struct Stroke: Sendable {
        var paint: SVGPaint
        var width: Double
        var cap: CGLineCap
        var join: CGLineJoin
        var miterLimit: Double
        var dashes: [Double]
        var dashOffset: Double
    }

    struct Shape: Sendable {
        var segments: [SVGSegment]
        var fill: Fill?
        var stroke: Stroke?
        var strokeFirst: Bool
        var nonScaling: Bool
        var glyphs: [SVGGlyph] = []
        var emoji: [SVGEmoji] = []
    }

    enum Kind: Sendable {
        case group
        case shape(Shape)
        case image(SVGImage)
    }

    struct Node: Sendable {
        var kind: Kind
        var transform: CGAffineTransform
        var clip: CGRect?
        var opacity: Double
        var isolated: Bool
        var single: Bool
        var end: Int
        var bounds: CGRect?
        var box: CGRect?
        var clipPath: SVGClip?
        var mask: SVGMask?
        var blend = CGBlendMode.normal
        var isolate = false
        var filter: SVGFilter?

        var layered: Bool { opacity < 1 || mask != nil || blend != .normal }
    }

    let size: CGSize
    let nodes: [Node]
    let outlines: [[SVGSegment]]

    static var languages: [String] {
        Locale.preferredLanguages.flatMap { tag -> [String] in
            let primary = tag.prefix { $0 != "-" }
            return primary.count < tag.count ? [tag, String(primary)] : [tag]
        }
    }

    init(_ data: Data, languages: [String] = SVGDocument.languages) throws {
        let markup = try SVGMarkup(data)
        size = try Self.size(markup.elements[0].attributes)
        var builder = try Builder(elements: markup.elements, size: size, languages: languages)
        nodes = try builder.build()
        outlines = builder.outlines
    }

    init(size: CGSize, nodes: [Node], outlines: [[SVGSegment]]) {
        self.size = size
        self.nodes = nodes
        self.outlines = outlines
    }

    static func size(_ attributes: [String: String]) throws -> CGSize {
        var width = attributes["width"].flatMap(absolute)
        var height = attributes["height"].flatMap(absolute)
        if let box = attributes["viewBox"].flatMap(SVGValues.viewBox) {
            let boxWidth = Double(box.width)
            let boxHeight = Double(box.height)
            switch (width, height) {
            case (nil, nil):
                width = boxWidth
                height = boxHeight
            case (let given?, nil):
                height = given * boxHeight / boxWidth
            case (nil, let given?):
                width = given * boxWidth / boxHeight
            default:
                break
            }
        }
        let size = CGSize(width: width ?? 300, height: height ?? 150)
        guard SVGScanner.allowed(size.width), SVGScanner.allowed(size.height), size.width > 0, size.height > 0 else { throw MacLensError.damaged }
        return size
    }

    static func viewBoxTransform(_ box: CGRect, into viewport: CGRect, aspect: SVGAspect) -> CGAffineTransform {
        var scaleX = viewport.width / box.width
        var scaleY = viewport.height / box.height
        var x = viewport.minX - box.minX * scaleX
        var y = viewport.minY - box.minY * scaleY
        if let align = aspect.align {
            let scale = aspect.slice ? max(scaleX, scaleY) : min(scaleX, scaleY)
            scaleX = scale
            scaleY = scale
            x = viewport.minX - box.minX * scale + (viewport.width - box.width * scale) * align.x
            y = viewport.minY - box.minY * scale + (viewport.height - box.height * scale) * align.y
        }
        return CGAffineTransform(a: scaleX, b: 0, c: 0, d: scaleY, tx: x, ty: y)
    }

    private static func absolute(_ text: String) -> Double? {
        guard let length = SVGValues.length(text) else { return nil }
        if case .percent = length { return nil }
        return length.resolved(percentOf: 0, fontSize: fontSize)
    }
}

extension SVGDocument {
    struct Style {
        indirect enum Paint: Equatable, Sendable {
            case color(SVGColor)
            case current
            case server(String, fallback: Paint?)
        }

        var color = SVGColor(red: 0, green: 0, blue: 0, alpha: 1)
        var fill: Paint? = .color(SVGColor(red: 0, green: 0, blue: 0, alpha: 1))
        var fillOpacity = 1.0
        var evenOdd = false
        var stroke: Paint?
        var strokeOpacity = 1.0
        var strokeWidth = SVGLength.user(1)
        var cap = CGLineCap.butt
        var join = CGLineJoin.miter
        var miterLimit = 4.0
        var dashes: [SVGLength] = []
        var dashOffset = SVGLength.user(0)
        var strokeFirst = false
        var visible = true
        var linearRGB = false
        var linearFilters = true
        var pixelated = false
        var clipEvenOdd = false
        var markers: [String?] = [nil, nil, nil]
        var markerSlot = 2
        var font = Font()

        func applying(_ attributes: [String: String]) -> Style {
            var style = self
            func read(_ key: String) -> String? {
                attributes[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            style.font = font.applying(read)
            if let color = read("color").flatMap(SVGValues.color) { style.color = color }
            if let paint = read("fill").flatMap(Self.paint) { style.fill = paint }
            if let paint = read("stroke").flatMap(Self.paint) { style.stroke = paint }
            if let value = read("fill-opacity").flatMap(Self.unit) { style.fillOpacity = value }
            if let value = read("stroke-opacity").flatMap(Self.unit) { style.strokeOpacity = value }
            switch read("fill-rule") {
            case "nonzero": style.evenOdd = false
            case "evenodd": style.evenOdd = true
            default: break
            }
            switch read("clip-rule") {
            case "nonzero": style.clipEvenOdd = false
            case "evenodd": style.clipEvenOdd = true
            default: break
            }
            if let width = read("stroke-width").flatMap(SVGValues.length), Self.nonNegative(width) { style.strokeWidth = width }
            switch read("stroke-linecap") {
            case "butt": style.cap = .butt
            case "round": style.cap = .round
            case "square": style.cap = .square
            default: break
            }
            switch read("stroke-linejoin") {
            case "miter", "miter-clip", "arcs": style.join = .miter
            case "round": style.join = .round
            case "bevel": style.join = .bevel
            default: break
            }
            if let limit = read("stroke-miterlimit").flatMap(SVGValues.number), limit >= 1 { style.miterLimit = limit }
            if let text = read("stroke-dasharray") {
                if text == "none" {
                    style.dashes = []
                } else if let dashes = SVGValues.lengths(text), dashes.allSatisfy(Self.nonNegative) {
                    style.dashes = dashes
                }
            }
            if let offset = read("stroke-dashoffset").flatMap(SVGValues.length) { style.dashOffset = offset }
            if let order = read("paint-order").flatMap(Self.order) {
                style.strokeFirst = (order.firstIndex(of: "stroke") ?? 0) < (order.firstIndex(of: "fill") ?? 0)
                style.markerSlot = order.firstIndex(of: "markers") ?? 2
            }
            if let value = read("marker") { style.markers = [value, value, value].map { $0 == "none" ? nil : $0 } }
            for (slot, key) in ["marker-start", "marker-mid", "marker-end"].enumerated() {
                if let value = read(key) { style.markers[slot] = value == "none" ? nil : value }
            }
            switch read("visibility") {
            case "visible": style.visible = true
            case "hidden", "collapse": style.visible = false
            default: break
            }
            switch read("color-interpolation")?.lowercased() {
            case "linearrgb": style.linearRGB = true
            case "srgb", "auto": style.linearRGB = false
            default: break
            }
            switch read("color-interpolation-filters")?.lowercased() {
            case "linearrgb", "auto": style.linearFilters = true
            case "srgb": style.linearFilters = false
            default: break
            }
            switch read("image-rendering")?.lowercased() {
            case "pixelated", "optimizespeed", "crisp-edges": style.pixelated = true
            case "auto", "optimizequality", "smooth", "high-quality": style.pixelated = false
            default: break
            }
            return style
        }

        static func paint(_ text: String) -> Paint?? {
            if text == "none" { return .some(nil) }
            if text.lowercased() == "currentcolor" { return .some(.current) }
            if text.hasPrefix("url(") {
                guard let close = text.firstIndex(of: ")") else { return nil }
                var link = text[text.index(text.startIndex, offsetBy: 4)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
                if link.count >= 2, let quote = link.first, quote == "\"" || quote == "'", link.last == quote {
                    link = String(link.dropFirst().dropLast())
                }
                let rest = text[text.index(after: close)...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rest.isEmpty else { return .some(.server(link, fallback: nil)) }
                guard !rest.hasPrefix("url("), let fallback = paint(rest) else { return nil }
                return .some(.server(link, fallback: fallback))
            }
            return SVGValues.color(text).map { .some(.color($0)) }
        }

        static func unit(_ text: String) -> Double? {
            let value: Double?
            if text.hasSuffix("%") {
                value = SVGValues.number(String(text.dropLast())).map { $0 / 100 }
            } else {
                value = SVGValues.number(text)
            }
            return value.map { min(1, max(0, $0)) }
        }

        static func order(_ text: String) -> [String]? {
            let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
            let known = ["fill", "stroke", "markers"]
            if words == ["normal"] { return known }
            guard !words.isEmpty, words.allSatisfy(known.contains), Set(words).count == words.count else { return nil }
            return words + known.filter { !words.contains($0) }
        }

        static func nonNegative(_ length: SVGLength) -> Bool {
            length.resolved(percentOf: 1, fontSize: SVGDocument.fontSize) >= 0
        }
    }

    struct Builder {
        struct Frame {
            var index: Int
            var style: Style
            var viewport: CGSize
            var parent: [String: String]
            var depth: Int
            var width: String?
            var height: String?
            var used: Bool
        }

        enum Step {
            case enter(Frame)
            case exit(Int, Int)
        }

        let elements: [SVGMarkup.Element]
        let size: CGSize
        let languages: [String]
        let references: SVGReferences
        var sheet: SVGStyleSheet
        var nodes: [Node] = []
        var budget = SVGLimits.pathSegments
        var open: [Int]
        var gradients: [Int: GradientTemplate] = [:]
        var patterns: [Int: PatternTemplate] = [:]
        var clips: [Int: (clip: SVGClip, weight: Int)] = [:]
        var masks: [Int: (mask: SVGMask, weight: Int)] = [:]
        var markerTemplates: [Int: MarkerTemplate?] = [:]
        var building: Set<Int> = []
        var contexts: [Int: (style: Style, declared: [String: String])] = [:]
        var extra = 0
        var characters = SVGLimits.characters
        var faceCache: [String: [SVGFace]] = [:]
        var choices: [String: SVGFontChoice] = [:]
        var ctFonts: [String: CTFont] = [:]
        var outlineIndex: [SVGOutlineKey: Int?] = [:]
        var outlines: [[SVGSegment]] = []
        var outlineBoxes: [CGRect] = []
        var pathTables: [Int: SVGPathTable?] = [:]
        var filters: [Int: SVGFilter?] = [:]
        var imageSources: [Int: SVGImageSource?] = [:]
        var imageDepth = 0
        var images = 0
        var scopes = [SVGStyleSheet.Scope()]
        var variableWork = 0

        init(elements: [SVGMarkup.Element], size: CGSize, languages: [String]) throws {
            self.elements = elements
            self.size = size
            self.languages = languages
            references = try SVGReferences(elements)
            try Self.countCharacters(elements)
            sheet = try SVGStyleSheet(elements)
            open = [Int](repeating: 0, count: elements.count)
        }

        mutating func build() throws -> [Node] {
            try run([.enter(Frame(index: 0, style: Style(), viewport: size, parent: [:], depth: 0, used: false))])
            return nodes
        }

        mutating func run(_ steps: [Step]) throws {
            var work = steps
            while let step = work.popLast() {
                switch step {
                case .exit(let node, let element):
                    open[element] -= 1
                    finish(node)
                case .enter(let frame):
                    try enter(frame, &work)
                }
            }
        }

        private mutating func enter(_ frame: Frame, _ work: inout [Step]) throws {
            let element = elements[frame.index]
            let attributes = element.attributes
            guard element.isSVG, Self.passes(attributes, languages) else { return }
            let declared = try resolved(sheet.declared(frame.index, keep: frame.depth > 0), parent: frame.parent)
            guard declared["display"]?.trimmingCharacters(in: .whitespacesAndNewlines) != "none" else { return }
            let style = frame.style.applying(declared)
            var node = Node(kind: .group, transform: .identity, clip: nil, opacity: Self.opacity(declared), isolated: false,
                            single: true, end: nodes.count + 1, bounds: nil)
            node.clipPath = try clipPath(declared, frame.viewport, frame.depth)
            node.mask = try mask(declared, frame.viewport, frame.depth)
            node.filter = try filter(declared, frame.viewport, frame.depth)
            node.blend = Self.blend(declared["mix-blend-mode"])
            node.isolate = node.blend != .normal || declared["isolation"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "isolate"
            var inner = frame.viewport
            var children = element.children.compactMap { child -> Int? in
                if case .element(let index) = child { index } else { nil }
            }
            var next = Frame(index: 0, style: style, viewport: inner, parent: declared, depth: frame.depth, used: false)
            switch element.name {
            case "svg" where frame.index > 0, "symbol" where frame.used:
                var sized = attributes
                if let width = frame.width { sized["width"] = width }
                if let height = frame.height { sized["height"] = height }
                guard let placed = place(root: false, sized, declared, frame.viewport) else { return }
                (node.transform, node.clip, inner) = placed
            case "svg":
                guard let placed = place(root: true, attributes, declared, frame.viewport) else { return }
                (node.transform, node.clip, inner) = placed
            case "g", "a":
                node.transform = Self.transform(attributes)
            case "text":
                node.transform = Self.transform(attributes)
                try text(node, frame.index, style, declared, frame.viewport, frame.depth)
                return
            case "image":
                guard let image = try image(frame.index, attributes, style, frame.viewport) else { return }
                node.kind = .image(image)
                node.transform = Self.transform(attributes)
                node.box = image.rect
                node.bounds = image.rect
                node.isolated = node.layered && image.source.document != nil
                Self.filtered(&node)
                nodes.append(node)
                return
            case "switch":
                node.transform = Self.transform(attributes)
                children = children.first {
                    elements[$0].isSVG && elements[$0].name != "foreignObject" && Self.passes(elements[$0].attributes, languages)
                }.map { [$0] } ?? []
            case "use":
                guard frame.depth < SVGLimits.referenceDepth, let target = references.targets[frame.index], open[target] == 0 else { return }
                let x = Self.length(attributes["x"], frame.viewport.width) ?? 0
                let y = Self.length(attributes["y"], frame.viewport.height) ?? 0
                node.transform = CGAffineTransform(translationX: x, y: y).concatenating(Self.transform(attributes))
                children = [target]
                next.depth += 1
                next.width = attributes["width"]
                next.height = attributes["height"]
                next.used = true
            default:
                var templates: [MarkerTemplate?] = [nil, nil, nil]
                if Self.markable.contains(element.name) {
                    templates = try style.markers.map { try marker($0, frame.viewport, frame.depth) }
                }
                var joints: Set<Int> = []
                guard let shape = try shape(element.name, attributes, declared, style, frame.viewport, frame.depth, joints: &joints,
                                            marked: templates.contains { $0 != nil }) else { return }
                node.kind = .shape(shape)
                node.transform = Self.transform(attributes)
                node.bounds = Self.bounds(shape)
                node.box = SVGRenderer.path(shape.segments).boundingBoxOfPath
                node.single = shape.fill == nil || shape.stroke == nil
                if templates.contains(where: { $0 != nil }), try mark(node, shape, joints, templates, style, frame.viewport) { return }
                guard shape.fill != nil || shape.stroke != nil else { return }
                node.isolated = node.layered && !node.single
                node.single = node.single || node.isolated
                Self.filtered(&node)
                nodes.append(node)
                return
            }
            next.viewport = inner
            open[frame.index] += 1
            work.append(.exit(nodes.count, frame.index))
            nodes.append(node)
            for child in children.reversed() {
                next.index = child
                work.append(.enter(next))
            }
        }

        static func passes(_ attributes: [String: String], _ languages: [String]) -> Bool {
            guard attributes["requiredExtensions"] == nil else { return false }
            guard let value = attributes["systemLanguage"] else { return true }
            let tags = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            return tags.contains { tag in
                !tag.isEmpty && languages.contains { language in
                    let language = language.lowercased()
                    return tag == language || tag.hasPrefix(language + "-")
                }
            }
        }

        mutating func resolved(_ declared: [String: String], parent: [String: String]) throws -> [String: String] {
            guard sheet.variables else { return Self.inheriting(declared, parent: parent) }
            var scope = parent["--"].flatMap(Int.init) ?? 0
            var result = declared
            var work = variableWork
            defer { variableWork = work }
            let own = declared.filter { $0.key.hasPrefix("--") }
            if !own.isEmpty {
                for name in own.keys { result[name] = nil }
                let made = try SVGStyleSheet.customs(own, parent: scope, work: &work) { custom($0, scope) }
                scopes.append(made)
                scope = scopes.count - 1
            }
            if scope != 0 { result["--"] = String(scope) }
            for (name, value) in result where name != "--" && SVGStyleSheet.mentionsVariable(value) {
                let bytes = Array(value.utf8)
                result[name] = try SVGStyleSheet.substituted(bytes, 0..<bytes.count, work: &work) { custom($0, scope) }
                    .map { String(decoding: $0, as: UTF8.self) }
            }
            return Self.inheriting(result, parent: parent)
        }

        func custom(_ name: String, _ scope: Int) -> (value: [UInt8]?, hops: Int) {
            var at = scope
            var hops = 0
            while at != 0 {
                if let value = scopes[at].values[name] { return (value, hops) }
                if scopes[at].invalid.contains(name) { return (nil, hops) }
                at = scopes[at].parent
                hops += 1
            }
            return (nil, hops)
        }

        static func inheriting(_ declared: [String: String], parent: [String: String]) -> [String: String] {
            var result = declared
            for (name, value) in declared where value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "inherit" {
                result[name] = SVGStyleSheet.inherited.contains(name) ? nil : parent[name]
            }
            return result
        }

        mutating func finish(_ index: Int) {
            let end = nodes.count
            guard end > index + 1 else {
                nodes.removeLast()
                return
            }
            var box = CGRect.null
            var bounded = true
            var drawn = 0
            var single = true
            var geometry = CGRect.null
            var child = index + 1
            while child < end {
                let node = nodes[child]
                drawn += 1
                single = single && node.single
                if let inner = node.box { geometry = geometry.union(inner.applying(node.transform)) }
                if var outer = node.bounds?.applying(node.transform) {
                    if let clip = node.clip { outer = outer.intersection(clip) }
                    box = box.union(outer)
                } else {
                    bounded = false
                }
                child = node.end
            }
            single = single && drawn == 1
            nodes[index].end = end
            nodes[index].bounds = bounded ? box : nil
            nodes[index].box = geometry.isNull ? nil : geometry
            nodes[index].isolated = nodes[index].layered && !single || nodes[index].isolate
            nodes[index].single = single || nodes[index].isolated
            Self.filtered(&nodes[index])
        }

        static func filtered(_ node: inout Node) {
            guard let filter = node.filter else { return }
            node.isolated = false
            node.single = true
            node.bounds = filter.area(node.box)
        }

        private func place(root: Bool, _ attributes: [String: String], _ declared: [String: String], _ viewport: CGSize)
            -> (CGAffineTransform, CGRect?, CGSize)? {
            let rect: CGRect
            if root {
                rect = CGRect(origin: .zero, size: size)
            } else {
                rect = CGRect(x: Self.length(attributes["x"], viewport.width) ?? 0, y: Self.length(attributes["y"], viewport.height) ?? 0,
                              width: Self.length(attributes["width"], viewport.width) ?? viewport.width,
                              height: Self.length(attributes["height"], viewport.height) ?? viewport.height)
                guard rect.width > 0, rect.height > 0 else { return nil }
            }
            let overflow = declared["overflow"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let clip = root || overflow == "visible" || overflow == "auto" ? nil : rect
            guard let box = attributes["viewBox"].flatMap(SVGValues.viewBox) else {
                return (CGAffineTransform(translationX: rect.minX, y: rect.minY), clip, rect.size)
            }
            guard box.width > 0, box.height > 0 else { return nil }
            let aspect = attributes["preserveAspectRatio"].flatMap(SVGValues.aspect) ?? .standard
            return (SVGDocument.viewBoxTransform(box, into: rect, aspect: aspect), clip, box.size)
        }

        mutating func geometry(_ name: String, _ attributes: [String: String], _ viewport: CGSize, joints: inout Set<Int>) throws
            -> [SVGSegment]? {
            let diagonal = ((viewport.width * viewport.width + viewport.height * viewport.height) / 2).squareRoot()
            func x(_ key: String) -> Double? { Self.length(attributes[key], viewport.width) }
            func y(_ key: String) -> Double? { Self.length(attributes[key], viewport.height) }
            func any(_ key: String) -> Double? { Self.length(attributes[key], diagonal) }
            let segments: [SVGSegment]
            switch name {
            case "rect":
                guard let width = x("width"), let height = y("height"), width > 0, height > 0 else { return nil }
                var rx = x("rx").flatMap { $0 >= 0 ? $0 : nil }
                var ry = y("ry").flatMap { $0 >= 0 ? $0 : nil }
                rx = rx ?? ry
                ry = ry ?? rx
                segments = SVGPathData.rect(CGRect(x: x("x") ?? 0, y: y("y") ?? 0, width: width, height: height),
                                            rx: min(rx ?? 0, width / 2), ry: min(ry ?? 0, height / 2))
            case "circle":
                guard let r = any("r"), r > 0 else { return nil }
                segments = SVGPathData.ellipse(center: CGPoint(x: x("cx") ?? 0, y: y("cy") ?? 0), rx: r, ry: r)
            case "ellipse":
                let given = (x("rx").flatMap { $0 >= 0 ? $0 : nil }, y("ry").flatMap { $0 >= 0 ? $0 : nil })
                guard let rx = given.0 ?? given.1, let ry = given.1 ?? given.0, rx > 0, ry > 0 else { return nil }
                segments = SVGPathData.ellipse(center: CGPoint(x: x("cx") ?? 0, y: y("cy") ?? 0), rx: rx, ry: ry)
            case "line":
                segments = [.move(CGPoint(x: x("x1") ?? 0, y: y("y1") ?? 0)), .line(CGPoint(x: x("x2") ?? 0, y: y("y2") ?? 0))]
            case "polyline", "polygon":
                segments = try SVGPathData.points(attributes["points"] ?? "", closed: name == "polygon", budget: &budget)
            case "path":
                segments = try SVGPathData.segments(attributes["d"] ?? "", budget: &budget, joints: &joints)
            default:
                return nil
            }
            if !["path", "polyline", "polygon"].contains(name) {
                guard budget >= segments.count else { throw MacLensError.tooLarge }
                budget -= segments.count
            }
            return segments.isEmpty ? nil : segments
        }

        private mutating func shape(_ name: String, _ attributes: [String: String], _ declared: [String: String], _ style: Style,
                                     _ viewport: CGSize, _ depth: Int, joints: inout Set<Int>, marked: Bool) throws -> Shape? {
            guard let segments = try geometry(name, attributes, viewport, joints: &joints), style.visible else { return nil }
            var fill: Fill?
            if name != "line", let paint = try serve(style.fill, style.fillOpacity, style, segments, viewport, depth) {
                fill = Fill(paint: paint, evenOdd: style.evenOdd)
            }
            let stroke = try self.stroke(style, segments, viewport, depth)
            guard fill != nil || stroke != nil || marked else { return nil }
            let effect = declared["vector-effect"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Shape(segments: segments, fill: fill, stroke: stroke, strokeFirst: style.strokeFirst,
                         nonScaling: stroke != nil && effect == "non-scaling-stroke")
        }

        mutating func stroke(_ style: Style, _ segments: [SVGSegment], _ viewport: CGSize, _ depth: Int) throws -> Stroke? {
            let diagonal = ((viewport.width * viewport.width + viewport.height * viewport.height) / 2).squareRoot()
            let width = style.strokeWidth.resolved(percentOf: diagonal, fontSize: SVGDocument.fontSize)
            guard width > 0, let paint = try serve(style.stroke, style.strokeOpacity, style, segments, viewport, depth) else { return nil }
            var dashes = style.dashes.map { $0.resolved(percentOf: diagonal, fontSize: SVGDocument.fontSize) }
            if dashes.reduce(0, +) <= 0 { dashes = [] }
            if dashes.count % 2 == 1 { dashes += dashes }
            return Stroke(paint: paint, width: width, cap: style.cap, join: style.join, miterLimit: style.miterLimit, dashes: dashes,
                          dashOffset: style.dashOffset.resolved(percentOf: diagonal, fontSize: SVGDocument.fontSize))
        }

        static func bounds(_ shape: Shape) -> CGRect? {
            guard !shape.nonScaling, let box = SVGPathData.bounds(shape.segments) else { return nil }
            guard let stroke = shape.stroke else { return box }
            let reach = stroke.width / 2 * (stroke.join == .miter ? max(stroke.miterLimit, 2.0.squareRoot()) : 2.0.squareRoot())
            return box.insetBy(dx: -reach, dy: -reach)
        }

        static func length(_ text: String?, _ reference: Double) -> Double? {
            text.flatMap(SVGValues.length)?.resolved(percentOf: reference, fontSize: SVGDocument.fontSize)
        }

        static func blend(_ text: String?) -> CGBlendMode {
            switch text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "multiply": .multiply
            case "screen": .screen
            case "overlay": .overlay
            case "darken": .darken
            case "lighten": .lighten
            case "color-dodge": .colorDodge
            case "color-burn": .colorBurn
            case "hard-light": .hardLight
            case "soft-light": .softLight
            case "difference": .difference
            case "exclusion": .exclusion
            case "hue": .hue
            case "saturation": .saturation
            case "color": .color
            case "luminosity": .luminosity
            case "plus-darker": .plusDarker
            case "plus-lighter": .plusLighter
            default: .normal
            }
        }

        private static func opacity(_ attributes: [String: String]) -> Double {
            attributes["opacity"].flatMap { Style.unit($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
        }

        static func transform(_ attributes: [String: String]) -> CGAffineTransform {
            attributes["transform"].flatMap(SVGValues.transform) ?? .identity
        }
    }
}
