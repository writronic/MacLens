import Foundation
import MacLensInterface

struct SVGReferences {
    static let drawn: Set<String> = ["svg", "g", "a", "switch", "use", "rect", "circle", "ellipse", "line", "polyline", "polygon", "path",
                                     "text", "image"]

    let elements: [SVGMarkup.Element]
    let ids: [String: Int]
    let targets: [Int?]
    private(set) var expanded = 0

    init(_ elements: [SVGMarkup.Element]) throws {
        var ids: [String: Int] = [:]
        for (index, element) in elements.enumerated() {
            if let id = element.attributes["id"], ids[id] == nil { ids[id] = index }
        }
        self.elements = elements
        self.ids = ids
        targets = elements.map { element in
            guard element.isSVG, element.name == "use",
                  let link = (element.attributes["href"] ?? element.attributes["xlink:href"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  link.hasPrefix("#"), let target = ids[String(link.dropFirst())], elements[target].isSVG else { return nil }
            return target
        }
        try count()
    }

    private mutating func count() throws {
        var open = [Int](repeating: 0, count: elements.count)
        var work: [(index: Int, depth: Int, exit: Bool)] = [(0, 0, false)]
        while let (index, depth, exit) = work.popLast() {
            if exit {
                open[index] -= 1
                continue
            }
            expanded += 1
            guard expanded <= SVGLimits.expandedNodes else { throw MacLensError.tooLarge }
            open[index] += 1
            work.append((index, depth, true))
            let element = elements[index]
            if element.name == "use" {
                if depth < SVGLimits.referenceDepth, let target = targets[index], open[target] == 0 { work.append((target, depth + 1, false)) }
                continue
            }
            for case .element(let child) in element.children where Self.drawn.contains(elements[child].name) && elements[child].isSVG {
                work.append((child, depth, false))
            }
        }
    }
}
