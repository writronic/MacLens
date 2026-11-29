import Foundation
import MacLensInterface

struct SVGStyleSheet {
    struct Compound: Equatable {
        var name: String?
        var id: String?
        var classes: [String] = []
        var attributes: [Attribute] = []
        var firstChild = false
        var root = false
        var never = false
    }

    struct Attribute: Equatable {
        var name: String
        var value: String?
    }

    struct Selector: Equatable {
        var compounds: [Compound]
        var child: [Bool]
        var specificity: Int
        var rule: Int
    }

    struct Declaration: Equatable {
        var name: String
        var value: String
        var important: Bool
    }

    static let inherited: Set<String> = [
        "clip-rule", "color", "color-interpolation", "color-interpolation-filters", "color-profile", "color-rendering", "cursor",
        "direction", "fill", "fill-opacity", "fill-rule", "font", "font-family", "font-size", "font-size-adjust", "font-stretch",
        "font-style", "font-variant", "font-weight", "glyph-orientation-horizontal", "glyph-orientation-vertical", "image-rendering",
        "kerning", "letter-spacing", "marker", "marker-end", "marker-mid", "marker-start", "paint-order", "pointer-events",
        "shape-rendering", "stroke", "stroke-dasharray", "stroke-dashoffset", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit",
        "stroke-opacity", "stroke-width", "text-anchor", "text-rendering", "visibility", "white-space", "word-spacing", "writing-mode",
    ]

    static let properties = inherited.union([
        "alignment-baseline", "baseline-shift", "clip", "clip-path", "display", "dominant-baseline", "enable-background", "filter",
        "flood-color", "flood-opacity", "isolation", "lighting-color", "mask", "mask-type", "mix-blend-mode", "opacity", "overflow",
        "stop-color", "stop-opacity", "text-decoration", "unicode-bidi", "vector-effect",
    ])

    static let styleOnly: Set<String> = ["isolation", "marker", "mix-blend-mode"]

    static let variableBytes = 65_536
    static let variableBudget = 1 << 25
    static let variableNesting = 64

    struct Scope {
        var parent = 0
        var values: [String: [UInt8]] = [:]
        var invalid: Set<String> = []
    }

    let elements: [SVGMarkup.Element]
    private(set) var variables = false
    private(set) var rules: [[Declaration]] = []
    private(set) var selectors: [Selector] = []
    private(set) var tests = 0
    private var byID: [String: Bucket] = [:]
    private var byClass: [String: Bucket] = [:]
    private var byType: [String: Bucket] = [:]
    private var universal = Bucket()
    private var kept: [Int: [String: String]] = [:]
    private var classSets: [Set<Substring>] = []

    struct Bucket {
        var selectors: [Int] = []
        var steps = 0

        mutating func add(_ selector: Int, compounds: Int) {
            selectors.append(selector)
            steps += compounds - 1
        }
    }

    init(_ elements: [SVGMarkup.Element]) throws {
        self.elements = elements
        for element in elements where element.isSVG && element.name == "style" {
            let type = element.attributes["type"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard type.isEmpty || type == "text/css" else { continue }
            var text = ""
            for case .text(let piece) in element.children { text += piece }
            try parse(Self.uncommented(Array(text.utf8)))
        }
        variables = rules.contains { $0.contains { $0.name.hasPrefix("--") || Self.mentionsVariable($0.value) } }
        guard !selectors.isEmpty else { return }
        classSets = elements.map { Set(Self.classes($0)) }
        var depths = [Int](repeating: 0, count: elements.count)
        var planned = 0
        for (index, element) in elements.enumerated() {
            if let parent = element.parent { depths[index] = depths[parent] + 1 }
            for bucket in buckets(index) { planned += bucket.selectors.count + bucket.steps * depths[index] }
            guard planned <= SVGLimits.styleTests else { throw MacLensError.tooLarge }
        }
    }

    private func buckets(_ index: Int) -> [Bucket] {
        let element = elements[index]
        var found = [universal]
        if let bucket = byType[element.name] { found.append(bucket) }
        if let id = element.attributes["id"], let bucket = byID[id] { found.append(bucket) }
        for name in classSets[index] {
            if let bucket = byClass[String(name)] { found.append(bucket) }
        }
        return found
    }

    static func classes(_ element: SVGMarkup.Element) -> [Substring] {
        element.attributes["class"]?.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\u{C}" }) ?? []
    }

    mutating func declared(_ index: Int, keep: Bool = false) throws -> [String: String] {
        if let found = kept[index] { return found }
        let element = elements[index]
        var result: [String: String] = [:]
        for (name, value) in element.attributes where Self.properties.contains(name) && !Self.styleOnly.contains(name) {
            if Self.mentionsVariable(value) {
                guard Self.wellFormed(value) else { continue }
                variables = true
            }
            result[name] = value
        }
        let inline = element.attributes["style"].map { Self.declarations(Array($0.utf8)) } ?? []
        if !variables, inline.contains(where: { $0.name.hasPrefix("--") || Self.mentionsVariable($0.value) }) { variables = true }
        var matched: [Int] = []
        if !selectors.isEmpty {
            for candidate in Set(buckets(index).flatMap(\.selectors)) where try matches(selectors[candidate], index) { matched.append(candidate) }
            matched.sort { (selectors[$0].specificity, $0) < (selectors[$1].specificity, $1) }
        }
        for important in [false, true] {
            for selector in matched {
                for declaration in rules[selectors[selector].rule] where declaration.important == important {
                    result[declaration.name] = declaration.value
                }
            }
            for declaration in inline where declaration.important == important { result[declaration.name] = declaration.value }
        }
        if keep { kept[index] = result }
        return result
    }
}

extension SVGStyleSheet {
    mutating func matches(_ selector: Selector, _ index: Int) throws -> Bool {
        var pending = [(selector.compounds.count - 1, index)]
        var seen: Set<Int> = []
        while let (step, element) = pending.popLast() {
            tests += 1
            guard tests <= SVGLimits.styleTests else { throw MacLensError.tooLarge }
            guard test(selector.compounds[step], element) else { continue }
            guard step > 0 else { return true }
            guard let parent = elements[element].parent else { continue }
            var ancestors: [Int] = []
            var next: Int? = parent
            while let ancestor = next {
                next = selector.child[step] ? nil : elements[ancestor].parent
                if seen.insert((step - 1) * elements.count + ancestor).inserted { ancestors.append(ancestor) }
            }
            for ancestor in ancestors.reversed() { pending.append((step - 1, ancestor)) }
        }
        return false
    }

    private func test(_ compound: Compound, _ index: Int) -> Bool {
        let element = elements[index]
        guard !compound.never else { return false }
        if let name = compound.name, name != element.name { return false }
        if let id = compound.id, element.attributes["id"] != id { return false }
        if !compound.classes.isEmpty, !compound.classes.allSatisfy({ classSets[index].contains(Substring($0)) }) { return false }
        for attribute in compound.attributes {
            guard let value = element.attributes[attribute.name] else { return false }
            if let wanted = attribute.value, wanted != value { return false }
        }
        if compound.root, index != 0 { return false }
        if compound.firstChild, let parent = element.parent {
            for child in elements[parent].children {
                if case .element(let first) = child { return first == index }
            }
        }
        return true
    }
}

extension SVGStyleSheet {
    static func uncommented(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        var quote: UInt8?
        while index < bytes.count {
            let byte = bytes[index]
            if let open = quote {
                output.append(byte)
                if byte == 0x5C, index + 1 < bytes.count {
                    output.append(bytes[index + 1])
                    index += 1
                } else if byte == open {
                    quote = nil
                }
            } else if byte == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2A {
                var end = index + 2
                while end + 1 < bytes.count, !(bytes[end] == 0x2A && bytes[end + 1] == 0x2F) { end += 1 }
                output.append(0x20)
                index = end + 1
            } else {
                if byte == 0x22 || byte == 0x27 { quote = byte }
                output.append(byte)
            }
            index += 1
        }
        return output
    }

    static func end(of bytes: [UInt8], from start: Int, to limit: Int? = nil, _ stop: UInt8, _ other: UInt8? = nil) -> Int {
        let limit = limit ?? bytes.count
        var index = start
        var quote: UInt8?
        var depth = 0
        while index < limit {
            let byte = bytes[index]
            if let open = quote {
                if byte == 0x5C {
                    index += 1
                } else if byte == open {
                    quote = nil
                }
            } else if byte == 0x22 || byte == 0x27 {
                quote = byte
            } else if depth == 0, byte == stop || byte == other {
                return index
            } else if byte == 0x28 || byte == 0x5B || byte == 0x7B {
                depth += 1
            } else if byte == 0x29 || byte == 0x5D || byte == 0x7D {
                depth = max(0, depth - 1)
            }
            index += 1
        }
        return limit
    }

    private mutating func parse(_ bytes: [UInt8]) throws {
        var index = 0
        while index < bytes.count {
            if Self.isSpace(bytes[index]) {
                index += 1
            } else if Self.has(bytes, "<!--", at: index) {
                index += 4
            } else if Self.has(bytes, "-->", at: index) {
                index += 3
            } else if bytes[index] == 0x40 {
                let stop = Self.end(of: bytes, from: index, 0x3B, 0x7B)
                index = stop < bytes.count && bytes[stop] == 0x7B ? Self.end(of: bytes, from: stop + 1, 0x7D) + 1 : stop + 1
            } else {
                let open = Self.end(of: bytes, from: index, 0x7B)
                guard open < bytes.count else { return }
                let close = Self.end(of: bytes, from: open + 1, 0x7D)
                let found = Self.selectorList(bytes, index..<open, rule: rules.count)
                if let found {
                    rules.append(Self.declarations(bytes, (open + 1)..<close))
                    for selector in found { try file(selector) }
                }
                index = close + 1
            }
        }
    }

    private mutating func file(_ selector: Selector) throws {
        let index = selectors.count
        selectors.append(selector)
        guard let last = selector.compounds.last, !last.never else { return }
        if let id = last.id {
            byID[id, default: Bucket()].add(index, compounds: selector.compounds.count)
        } else if let name = last.classes.first {
            byClass[name, default: Bucket()].add(index, compounds: selector.compounds.count)
        } else if let name = last.name {
            byType[name, default: Bucket()].add(index, compounds: selector.compounds.count)
        } else {
            universal.add(index, compounds: selector.compounds.count)
            guard universal.selectors.count * elements.count <= SVGLimits.styleTests else { throw MacLensError.tooLarge }
        }
    }

    static func declarations(_ bytes: [UInt8], _ range: Range<Int>? = nil) -> [Declaration] {
        var found: [Declaration] = []
        let range = range ?? 0..<bytes.count
        var index = range.lowerBound
        while index < range.upperBound {
            let start = index
            let stop = end(of: bytes, from: index, to: range.upperBound, 0x3B)
            index = stop + 1
            guard let colon = bytes[start..<stop].firstIndex(of: 0x3A) else { continue }
            let name = trimmed(bytes, start..<colon)
            var value = trimmed(bytes, (colon + 1)..<stop)
            var important = false
            if let bang = bytes[value].lastIndex(of: 0x21) {
                guard lowered(bytes, trimmed(bytes, (bang + 1)..<value.upperBound)) == "important" else { continue }
                important = true
                value = trimmed(bytes, value.lowerBound..<bang)
            }
            let custom = name.count > 2 && bytes[name.lowerBound] == 0x2D && bytes[name.lowerBound + 1] == 0x2D
                && bytes[name].allSatisfy(isIdentifier)
            let key = custom ? String(decoding: bytes[name], as: UTF8.self) : lowered(bytes, name)
            guard custom || !value.isEmpty, !bytes[value].contains(0x21), custom || properties.contains(key),
                  !bytes[value].contains(0x28) || references(bytes, value) != nil else { continue }
            let text = String(decoding: bytes[value], as: UTF8.self)
            guard custom || valid(key, text) else { continue }
            found.append(Declaration(name: key, value: text, important: important))
        }
        return found
    }

    static let colors: Set<String> = ["color", "flood-color", "lighting-color", "stop-color"]

    static func valid(_ name: String, _ value: String) -> Bool {
        let paint = name == "fill" || name == "stroke"
        guard paint || colors.contains(name), !mentionsVariable(value) else { return true }
        let word = value.lowercased()
        if ["inherit", "initial", "unset", "revert", "revert-layer", "currentcolor"].contains(word) { return true }
        return paint ? word == "none" || SVGDocument.Style.paint(value) != nil : SVGValues.color(value) != nil
    }

    static func trimmed(_ bytes: [UInt8], _ range: Range<Int>) -> Range<Int> {
        var start = range.lowerBound
        var end = range.upperBound
        while start < end, isSpace(bytes[start]) { start += 1 }
        while end > start, isSpace(bytes[end - 1]) { end -= 1 }
        return start..<end
    }

    static func lowered(_ bytes: [UInt8], _ range: Range<Int>) -> String {
        let text = String(decoding: bytes[range], as: UTF8.self)
        return bytes[range].contains(where: { $0 >= 0x41 && $0 <= 0x5A }) ? text.lowercased() : text
    }

    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }

    static func has(_ bytes: [UInt8], _ text: StaticString, at index: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        guard index + count <= bytes.count else { return false }
        for offset in 0..<count where bytes[index + offset] != text.utf8Start[offset] { return false }
        return true
    }
}

extension SVGStyleSheet {
    static func selectorList(_ bytes: [UInt8], _ range: Range<Int>, rule: Int) -> [Selector]? {
        var found: [Selector] = []
        var index = range.lowerBound
        while index <= range.upperBound {
            let stop = end(of: bytes, from: index, to: range.upperBound, 0x2C)
            guard let selector = selector(bytes, index..<stop, rule: rule) else { return nil }
            found.append(selector)
            index = stop + 1
        }
        return found
    }

    static func selector(_ bytes: [UInt8], _ range: Range<Int>, rule: Int) -> Selector? {
        let limit = range.upperBound
        var compounds: [Compound] = []
        var child: [Bool] = []
        var combinator: UInt8?
        var never = bytes[range].contains(0x5C)
        var index = range.lowerBound
        while index < limit {
            let byte = bytes[index]
            if isSpace(byte) {
                index += 1
                if !compounds.isEmpty, combinator == nil { combinator = 0x20 }
                continue
            }
            if byte == 0x3E || byte == 0x2B || byte == 0x7E {
                guard !compounds.isEmpty, combinator == nil || combinator == 0x20 else { return nil }
                combinator = byte
                index += 1
                continue
            }
            guard compounds.isEmpty || combinator != nil else { return nil }
            guard let compound = self.compound(bytes, &index, limit) else { return nil }
            if !compounds.isEmpty {
                child.append(combinator == 0x3E)
                never = never || combinator == 0x2B || combinator == 0x7E
            } else {
                child.append(false)
            }
            compounds.append(compound)
            combinator = nil
        }
        guard !compounds.isEmpty, combinator == nil || combinator == 0x20 else { return nil }
        if never { compounds[compounds.count - 1].never = true }
        var ids = 0
        var classes = 0
        var types = 0
        for compound in compounds {
            ids += compound.id == nil ? 0 : 1
            classes += compound.classes.count + compound.attributes.count + (compound.firstChild ? 1 : 0) + (compound.root ? 1 : 0)
            types += compound.name == nil ? 0 : 1
        }
        return Selector(compounds: compounds, child: child, specificity: min(ids, 999) * 1_000_000 + min(classes, 999) * 1000 + min(types, 999),
                        rule: rule)
    }

    private static func compound(_ bytes: [UInt8], _ index: inout Int, _ limit: Int) -> Compound? {
        var compound = Compound()
        var empty = true
        if bytes[index] == 0x2A {
            index += 1
            empty = false
        } else if let name = identifier(bytes, &index, limit) {
            compound.name = name
            empty = false
        }
        while index < limit {
            let byte = bytes[index]
            if byte == 0x23 || byte == 0x2E {
                index += 1
                guard let name = identifier(bytes, &index, limit) else { return nil }
                if byte == 0x2E {
                    compound.classes.append(name)
                } else if compound.id == nil || compound.id == name {
                    compound.id = name
                } else {
                    compound.never = true
                }
            } else if byte == 0x5B {
                let close = end(of: bytes, from: index + 1, to: limit, 0x5D)
                guard close < limit, let attribute = attribute(bytes, (index + 1)..<close, &compound) else { return nil }
                if let attribute { compound.attributes.append(attribute) }
                index = close + 1
            } else if byte == 0x3A {
                index += 1
                let element = index < limit && bytes[index] == 0x3A
                if element { index += 1 }
                guard let name = identifier(bytes, &index, limit) else { return nil }
                if index < limit, bytes[index] == 0x28 {
                    let close = end(of: bytes, from: index + 1, to: limit, 0x29)
                    guard close < limit else { return nil }
                    index = close + 1
                    compound.never = true
                } else if !element, name.lowercased() == "first-child" {
                    compound.firstChild = true
                } else if !element, name.lowercased() == "root" {
                    compound.root = true
                } else {
                    compound.never = true
                }
            } else if isSpace(byte) || byte == 0x3E || byte == 0x2B || byte == 0x7E {
                break
            } else {
                return nil
            }
            empty = false
        }
        return empty ? nil : compound
    }

    private static func attribute(_ bytes: [UInt8], _ range: Range<Int>, _ compound: inout Compound) -> Attribute?? {
        let limit = range.upperBound
        var index = range.lowerBound
        func spaces() { while index < limit, isSpace(bytes[index]) { index += 1 } }
        spaces()
        guard let name = identifier(bytes, &index, limit) else { return nil }
        spaces()
        guard index < limit else { return .some(Attribute(name: name, value: nil)) }
        var exact = true
        if bytes[index] != 0x3D {
            guard [0x7E, 0x7C, 0x5E, 0x24, 0x2A].contains(bytes[index]), index + 1 < limit, bytes[index + 1] == 0x3D else { return nil }
            exact = false
            index += 1
        }
        index += 1
        spaces()
        guard index < limit else { return nil }
        let value: String
        if bytes[index] == 0x22 || bytes[index] == 0x27 {
            let quote = bytes[index]
            guard let last = bytes[(index + 1)..<limit].firstIndex(of: quote) else { return nil }
            value = String(decoding: bytes[(index + 1)..<last], as: UTF8.self)
            index = last + 1
        } else {
            guard let word = identifier(bytes, &index, limit, digits: true) else { return nil }
            value = word
        }
        spaces()
        if index < limit, bytes[index] == 0x69 || bytes[index] == 0x49 || bytes[index] == 0x73 || bytes[index] == 0x53 {
            index += 1
            exact = false
            spaces()
        }
        guard index == limit else { return nil }
        guard exact else {
            compound.never = true
            return .some(nil)
        }
        return .some(Attribute(name: name, value: value))
    }

    private static func identifier(_ bytes: [UInt8], _ index: inout Int, _ limit: Int, digits: Bool = false) -> String? {
        let start = index
        while index < limit {
            let byte = bytes[index]
            let letter = (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7A || byte == 0x5F || byte >= 0x80
            let digit = byte >= 0x30 && byte <= 0x39
            guard letter || byte == 0x2D || digit, digits || index > start || !digit else { break }
            index += 1
        }
        guard index > start else { return nil }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }
}

extension SVGStyleSheet {
    typealias Lookup = (String) -> (value: [UInt8]?, hops: Int)

    static func isIdentifier(_ byte: UInt8) -> Bool {
        (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7A || byte >= 0x30 && byte <= 0x39 || byte == 0x2D || byte == 0x5F || byte >= 0x80
    }

    static func mentionsVariable(_ text: String) -> Bool {
        text.utf8.contains(0x28) && text.range(of: "var(", options: .caseInsensitive) != nil
    }

    static func wellFormed(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        return references(bytes, 0..<bytes.count) != nil
    }

    static func startsVariable(_ bytes: [UInt8], _ index: Int, _ range: Range<Int>) -> Bool {
        index + 3 < range.upperBound && bytes[index] | 0x20 == 0x76 && bytes[index + 1] | 0x20 == 0x61 && bytes[index + 2] | 0x20 == 0x72
            && bytes[index + 3] == 0x28 && (index == range.lowerBound || !isIdentifier(bytes[index - 1]))
    }

    static func variableName(_ bytes: [UInt8], _ index: Int, _ limit: Int) -> (name: String, after: Int)? {
        var at = index + 4
        while at < limit, isSpace(bytes[at]) { at += 1 }
        let start = at
        guard at + 2 < limit, bytes[at] == 0x2D, bytes[at + 1] == 0x2D else { return nil }
        at += 2
        while at < limit, isIdentifier(bytes[at]) { at += 1 }
        guard at > start + 2 else { return nil }
        let name = String(decoding: bytes[start..<at], as: UTF8.self)
        while at < limit, isSpace(bytes[at]) { at += 1 }
        guard at == limit || bytes[at] == 0x29 || bytes[at] == 0x2C else { return nil }
        return (name, at)
    }

    static func references(_ bytes: [UInt8], _ range: Range<Int>) -> [String]? {
        var names: [String] = []
        var index = range.lowerBound
        var quote: UInt8?
        while index < range.upperBound {
            let byte = bytes[index]
            if let open = quote {
                if byte == 0x5C {
                    index += 1
                } else if byte == open {
                    quote = nil
                }
            } else if byte == 0x22 || byte == 0x27 {
                quote = byte
            } else if startsVariable(bytes, index, range) {
                guard let found = variableName(bytes, index, range.upperBound) else { return nil }
                names.append(found.name)
                index = found.after - 1
            }
            index += 1
        }
        return names
    }

    static func substituted(_ bytes: [UInt8], _ range: Range<Int>, depth: Int = 0, work: inout Int, _ lookup: Lookup) throws -> [UInt8]? {
        work += range.count
        guard work <= variableBudget else { throw MacLensError.tooLarge }
        var output: [UInt8] = []
        var index = range.lowerBound
        var run = index
        var quote: UInt8?
        while index < range.upperBound {
            let byte = bytes[index]
            if let open = quote {
                if byte == 0x5C {
                    index += 1
                } else if byte == open {
                    quote = nil
                }
                index += 1
                continue
            }
            if byte == 0x22 || byte == 0x27 {
                quote = byte
                index += 1
                continue
            }
            guard startsVariable(bytes, index, range) else {
                index += 1
                continue
            }
            guard let found = variableName(bytes, index, range.upperBound) else { return nil }
            output.append(contentsOf: bytes[run..<index])
            let before = output.count
            let close = end(of: bytes, from: found.after, to: range.upperBound, 0x29)
            let (value, hops) = lookup(found.name)
            work += 16 * (hops + 1)
            if let value {
                output.append(contentsOf: value)
            } else if found.after < close, bytes[found.after] == 0x2C {
                guard depth < variableNesting,
                      let fallback = try substituted(bytes, trimmed(bytes, (found.after + 1)..<close), depth: depth + 1, work: &work, lookup)
                else { return nil }
                output.append(contentsOf: fallback)
            } else {
                return nil
            }
            work += 4 * (output.count - before)
            guard work <= variableBudget else { throw MacLensError.tooLarge }
            guard output.count <= variableBytes else { return nil }
            index = close + 1
            run = index
        }
        output.append(contentsOf: bytes[min(run, range.upperBound)..<range.upperBound])
        return output.count <= variableBytes ? output : nil
    }
}

extension SVGStyleSheet {
    static func customs(_ own: [String: String], parent: Int, work: inout Int, _ inherited: Lookup) throws -> Scope {
        var scope = Scope(parent: parent)
        var raw: [String: [UInt8]] = [:]
        for (name, value) in own {
            work += name.utf8.count + value.utf8.count
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "initial": scope.invalid.insert(name)
            case "inherit", "unset", "revert", "revert-layer": continue
            default: raw[name] = Array(value.utf8)
            }
        }
        guard work <= variableBudget else { throw MacLensError.tooLarge }
        var edges: [String: [String]] = [:]
        for (name, bytes) in raw { edges[name] = (references(bytes, 0..<bytes.count) ?? []).filter { raw[$0] != nil } }
        var number: [String: Int] = [:]
        var low: [String: Int] = [:]
        var stack: [String] = []
        var stacked: Set<String> = []
        for root in raw.keys where number[root] == nil {
            number[root] = number.count
            low[root] = number[root]
            stack.append(root)
            stacked.insert(root)
            var frames = [(name: root, next: 0)]
            while let (name, next) = frames.last {
                let targets = edges[name] ?? []
                if next < targets.count {
                    frames[frames.count - 1].next = next + 1
                    let target = targets[next]
                    if let seen = number[target] {
                        if stacked.contains(target) { low[name] = min(low[name, default: seen], seen) }
                    } else {
                        let count = number.count
                        number[target] = count
                        low[target] = count
                        stack.append(target)
                        stacked.insert(target)
                        frames.append((target, 0))
                    }
                    continue
                }
                frames.removeLast()
                let lowest = low[name, default: 0]
                if let up = frames.last?.name { low[up] = min(low[up, default: lowest], lowest) }
                guard lowest == number[name] else { continue }
                var members: [String] = []
                while let top = stack.popLast() {
                    stacked.remove(top)
                    members.append(top)
                    if top == name { break }
                }
                guard members.count == 1, !targets.contains(name), let bytes = raw[name] else {
                    scope.invalid.formUnion(members)
                    continue
                }
                let value = try substituted(bytes, 0..<bytes.count, work: &work) { reference in
                    if let value = scope.values[reference] { return (value, 0) }
                    if scope.invalid.contains(reference) || raw[reference] != nil { return (nil, 0) }
                    return inherited(reference)
                }
                if let value {
                    scope.values[name] = value
                } else {
                    scope.invalid.insert(name)
                }
            }
        }
        return scope
    }
}
