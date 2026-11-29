import CoreGraphics
import Foundation
import MacLensInterface

struct SVGVertex: Equatable {
    var point: CGPoint
    var angle: Double
}

extension SVGPathData {
    static func vertices(_ segments: [SVGSegment], joints: Set<Int>) -> [SVGVertex] {
        var points: [(point: CGPoint, incoming: CGPoint?, outgoing: CGPoint?)] = []
        var current = CGPoint.zero
        var start = CGPoint.zero
        var first = 0
        func direction(_ from: CGPoint, _ to: CGPoint) -> CGPoint? {
            let vector = CGPoint(x: to.x - from.x, y: to.y - from.y)
            return vector == .zero ? nil : vector
        }
        for (index, segment) in segments.enumerated() {
            let out: CGPoint?
            let into: CGPoint?
            let end: CGPoint
            switch segment {
            case .move(let point):
                points.append((point, nil, nil))
                first = points.count - 1
                (current, start) = (point, point)
                continue
            case .line(let point):
                (out, into, end) = (direction(current, point), direction(current, point), point)
            case .quad(let control, let point):
                out = direction(current, control) ?? direction(current, point)
                into = direction(control, point) ?? direction(current, point)
                end = point
            case .cubic(let control1, let control2, let point):
                out = direction(current, control1) ?? direction(current, control2) ?? direction(current, point)
                into = direction(control2, point) ?? direction(control1, point) ?? direction(current, point)
                end = point
            case .close:
                (out, into, end) = (direction(current, start), direction(current, start), start)
            }
            guard let last = points.indices.last else { continue }
            let previous = points[last].incoming
            if joints.contains(index) {
                points[last].point = end
                points[last].incoming = into ?? previous
            } else {
                if points[last].outgoing == nil { points[last].outgoing = out ?? previous }
                points.append((end, into ?? out ?? previous, nil))
            }
            if case .close = segment, let closing = points.indices.last {
                points[first].incoming = points[closing].incoming
                points[closing].outgoing = points[first].outgoing
            }
            current = end
        }
        return points.map { vertex in
            func degrees(_ vector: CGPoint?) -> Double? { vector.map { atan2($0.y, $0.x) * 180 / .pi } }
            switch (degrees(vertex.incoming), degrees(vertex.outgoing)) {
            case (let incoming?, let outgoing?):
                var turn = outgoing - incoming
                while turn > 180 { turn -= 360 }
                while turn <= -180 { turn += 360 }
                return SVGVertex(point: vertex.point, angle: incoming + turn / 2)
            case (let incoming?, nil): return SVGVertex(point: vertex.point, angle: incoming)
            case (nil, let outgoing?): return SVGVertex(point: vertex.point, angle: outgoing)
            case (nil, nil): return SVGVertex(point: vertex.point, angle: 0)
            }
        }
    }
}

extension SVGDocument.Builder {
    struct MarkerTemplate {
        var nodes: [SVGDocument.Node]
        var weight: Int
        var fit: CGAffineTransform
        var reference: CGPoint
        var size: CGSize
        var strokeUnits: Bool
        var orient: Double?
        var reverse: Bool
        var clip: Bool
    }

    static let markable: Set<String> = ["path", "line", "polyline", "polygon"]

    mutating func marker(_ value: String?, _ viewport: CGSize, _ depth: Int) throws -> MarkerTemplate? {
        guard let index = linked(value, "marker"), depth < SVGLimits.referenceDepth, !building.contains(index) else { return nil }
        if let found = markerTemplates[index] { return found }
        building.insert(index)
        let (saved, savedExtra) = (nodes, extra)
        nodes = []
        let attributes = elements[index].attributes
        let width = Self.length(attributes["markerWidth"] ?? "3", viewport.width) ?? 3
        let height = Self.length(attributes["markerHeight"] ?? "3", viewport.height) ?? 3
        let box = attributes["viewBox"].flatMap(SVGValues.viewBox)
        var template: MarkerTemplate?
        if width > 0, height > 0, box.map({ $0.width > 0 && $0.height > 0 }) ?? true {
            let (style, declared) = try inherited(index)
            let aspect = attributes["preserveAspectRatio"].flatMap(SVGValues.aspect) ?? .standard
            let viewport = CGRect(x: 0, y: 0, width: width, height: height)
            let fit = box.map { SVGDocument.viewBoxTransform($0, into: viewport, aspect: aspect) } ?? .identity
            let content = box?.size ?? viewport.size
            let reference = CGPoint(x: Self.length(attributes["refX"], content.width) ?? 0, y: Self.length(attributes["refY"], content.height) ?? 0)
            let next = children(index).reversed().map { child in
                Step.enter(Frame(index: child, style: style, viewport: content, parent: declared, depth: depth + 1, used: false))
            }
            try run(Array(next))
            let orient = attributes["orient"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "0"
            let overflow = declared["overflow"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            template = MarkerTemplate(nodes: nodes, weight: nodes.count + extra - savedExtra, fit: fit, reference: reference.applying(fit),
                                      size: viewport.size,
                                      strokeUnits: attributes["markerUnits"]?.trimmingCharacters(in: .whitespacesAndNewlines) != "userSpaceOnUse",
                                      orient: orient.hasPrefix("auto") ? nil : SVGValues.angle(orient) ?? 0,
                                      reverse: orient == "auto-start-reverse", clip: overflow != "visible" && overflow != "auto")
        }
        (nodes, extra) = (saved, savedExtra)
        building.remove(index)
        markerTemplates[index] = .some(template)
        return template
    }

    mutating func mark(_ node: SVGDocument.Node, _ shape: SVGDocument.Shape, _ joints: Set<Int>, _ templates: [MarkerTemplate?],
                        _ style: SVGDocument.Style, _ viewport: CGSize) throws -> Bool {
        let vertices = SVGPathData.vertices(shape.segments, joints: joints)
        func slot(_ index: Int) -> Int { index == 0 ? 0 : index == vertices.count - 1 ? 2 : 1 }
        let used = templates.map { $0.flatMap { $0.nodes.isEmpty ? nil : $0 } }
        let counts = [vertices.isEmpty ? 0 : 1, max(0, vertices.count - 2), vertices.count > 1 ? 1 : 0]
        let weight = (0..<3).reduce(0) { $0 + counts[$1] * (used[$1].map { 2 + $0.weight } ?? 0) }
        guard weight > 0 else { return false }
        try spend(weight)
        let diagonal = ((viewport.width * viewport.width + viewport.height * viewport.height) / 2).squareRoot()
        let strokeWidth = style.strokeWidth.resolved(percentOf: diagonal, fontSize: SVGDocument.fontSize)
        let wrapper = nodes.count
        var group = node
        group.kind = .group
        group.bounds = nil
        nodes.append(group)
        var plain = node
        (plain.transform, plain.opacity, plain.clipPath, plain.mask, plain.isolated) = (.identity, 1, nil, nil, false)
        (plain.blend, plain.isolate, plain.filter) = (.normal, false, nil)
        func layer(fill: Bool) {
            var part = shape
            if fill { part.stroke = nil } else { part.fill = nil }
            guard part.fill != nil || part.stroke != nil else { return }
            var piece = plain
            piece.kind = .shape(part)
            piece.bounds = Self.bounds(part)
            piece.single = true
            piece.end = nodes.count + 1
            nodes.append(piece)
        }
        func markers() {
            for (index, vertex) in vertices.enumerated() {
                guard let template = used[slot(index)] else { continue }
                let start = index == 0
                var angle = template.orient ?? vertex.angle
                if template.orient == nil, template.reverse, start { angle += 180 }
                let scale = template.strokeUnits ? strokeWidth : 1
                let outer = CGAffineTransform(translationX: -template.reference.x, y: -template.reference.y)
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: vertex.point.x, y: vertex.point.y))
                let outerIndex = nodes.count
                nodes.append(SVGDocument.Node(kind: .group, transform: outer, clip: nil, opacity: 1, isolated: false, single: true, end: 0, bounds: nil))
                let innerIndex = nodes.count
                nodes.append(SVGDocument.Node(kind: .group, transform: template.fit, clip: template.clip ? CGRect(origin: .zero, size: template.size) : nil,
                                  opacity: 1, isolated: false, single: true, end: 0, bounds: nil))
                let offset = nodes.count
                nodes += template.nodes.map { content in
                    var moved = content
                    moved.end += offset
                    return moved
                }
                finish(innerIndex)
                finish(outerIndex)
            }
        }
        func whole() {
            guard shape.fill != nil || shape.stroke != nil else { return }
            plain.end = nodes.count + 1
            nodes.append(plain)
        }
        switch style.markerSlot {
        case 0:
            markers()
            whole()
        case 1:
            layer(fill: !shape.strokeFirst)
            markers()
            layer(fill: shape.strokeFirst)
        default:
            whole()
            markers()
        }
        finish(wrapper)
        nodes[wrapper].box = node.box
        return true
    }
}
