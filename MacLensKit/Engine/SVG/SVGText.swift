import CoreGraphics
import CoreText
import Foundation
import MacLensInterface

struct SVGGlyph: Sendable {
    var outline: Int
    var transform: CGAffineTransform
}

struct SVGEmoji: Sendable {
    var font: String
    var size: Double
    var glyph: CGGlyph
    var transform: CGAffineTransform
}

extension SVGDocument.Style {
    struct Font: Equatable {
        static let sizes = ["xx-small": 9.0, "x-small": 10, "small": 13, "medium": 16, "large": 18, "x-large": 24, "xx-large": 32,
                            "xxx-large": 48]
        static let ignored: Set<String> = ["normal", "small-caps", "ultra-condensed", "extra-condensed", "condensed", "semi-condensed",
                                           "semi-expanded", "expanded", "extra-expanded", "ultra-expanded"]

        var families: [String] = []
        var size = SVGDocument.fontSize
        var weight = 400
        var italic = false
        var anchor = 0.0
        var letterSpacing = 0.0
        var wordSpacing = 0.0
        var preserve = false
        var baseline = "auto"

        func applying(_ read: (String) -> String?) -> Font {
            var font = self
            if let text = read("font") { font.shorthand(text, parent: self) }
            if let text = read("font-family"), let families = Self.families(text) { font.families = families }
            if let text = read("font-size"), let size = Self.size(text, parent: size) { font.size = size }
            if let text = read("font-weight"), let weight = Self.weight(text, parent: weight) { font.weight = weight }
            switch read("font-style")?.lowercased() {
            case "normal": font.italic = false
            case let style? where style == "italic" || style.hasPrefix("oblique"): font.italic = true
            default: break
            }
            switch read("text-anchor") {
            case "start": font.anchor = 0
            case "middle": font.anchor = 0.5
            case "end": font.anchor = 1
            default: break
            }
            if let text = read("letter-spacing"), let value = Self.spacing(text, font.size) { font.letterSpacing = value }
            if let text = read("word-spacing"), let value = Self.spacing(text, font.size) { font.wordSpacing = value }
            switch read("white-space") {
            case "pre", "pre-wrap", "break-spaces": font.preserve = true
            case "normal", "nowrap", "pre-line": font.preserve = false
            default: break
            }
            if let text = read("dominant-baseline")?.lowercased() { font.baseline = text }
            return font
        }

        mutating func shorthand(_ text: String, parent: Font) {
            var (weight, italic) = (400, false)
            for token in text.split(whereSeparator: \.isWhitespace) {
                let word = token.lowercased()
                if Self.ignored.contains(word) { continue }
                if word == "italic" || word == "oblique" {
                    italic = true
                    continue
                }
                if ["bold", "bolder", "lighter"].contains(word) || Int(word).map({ (1...1000).contains($0) }) == true {
                    weight = Self.weight(word, parent: parent.weight) ?? weight
                    continue
                }
                let parts = token.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                guard let size = Self.size(String(parts[0]), parent: parent.size) else { return }
                var rest = text[token.endIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
                if parts.count == 1, rest.hasPrefix("/") {
                    rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                    rest = String(rest.drop { !$0.isWhitespace })
                }
                guard let families = Self.families(rest) else { return }
                (self.size, self.weight, self.italic, self.families) = (size, weight, italic, families)
                return
            }
        }

        static func families(_ text: String) -> [String]? {
            let names = text.split(separator: ",", omittingEmptySubsequences: false).map { item -> String in
                var name = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.count >= 2, let quote = name.first, quote == "\"" || quote == "'", name.last == quote {
                    name = String(name.dropFirst().dropLast())
                }
                return name
            }
            return names.contains(where: \.isEmpty) ? nil : names
        }

        static func size(_ text: String, parent: Double) -> Double? {
            let word = text.lowercased()
            if let size = sizes[word] { return size }
            if word == "larger" { return parent * 1.2 }
            if word == "smaller" { return parent / 1.2 }
            guard let size = SVGValues.length(text)?.resolved(percentOf: parent, fontSize: parent), size >= 0 else { return nil }
            return size
        }

        static func weight(_ text: String, parent: Int) -> Int? {
            switch text.lowercased() {
            case "normal": return 400
            case "bold": return 700
            case "bolder": return parent < 350 ? 400 : parent < 550 ? 700 : parent < 900 ? 900 : parent
            case "lighter": return parent < 100 ? parent : parent < 550 ? 100 : parent < 750 ? 400 : 700
            default:
                guard let value = SVGValues.number(text), value >= 1, value <= 1000 else { return nil }
                return Int(value.rounded())
            }
        }

        static func spacing(_ text: String, _ size: Double) -> Double? {
            text == "normal" ? 0 : SVGValues.length(text)?.resolved(percentOf: size, fontSize: size)
        }
    }
}

struct SVGFace: Sendable, Equatable {
    var name: String
    var weight: Int
    var italic: Bool
    var width: Double
}

struct SVGFontChoice: Sendable, Equatable {
    var name: String
    var bold: Bool
    var slant: Bool
}

extension SVGDocument.Builder {
    static let generic = ["serif": "Times", "sans-serif": "Helvetica", "monospace": "Courier", "cursive": "Apple Chancery", "fantasy": "Papyrus"]
    static let standardFamily = "Times"
    static let tallFamilies: Set<String> = ["times", "helvetica", "courier"]
    static let weightTraits: [(trait: Double, weight: Int)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500), (0.3, 600),
                                                                (0.4, 700), (0.56, 800), (0.62, 900)]
    static let slant = CGAffineTransform(a: 1, b: 0, c: tan(14 * Double.pi / 180), d: 1, tx: 0, ty: 0)

    static func face(_ descriptor: CTFontDescriptor) -> SVGFace? {
        guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return nil }
        let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [String: Any] ?? [:]
        let trait = traits[kCTFontWeightTrait as String] as? Double ?? 0
        let symbolic = traits[kCTFontSymbolicTrait as String] as? UInt32 ?? 0
        let weight = weightTraits.min { abs($0.trait - trait) < abs($1.trait - trait) }?.weight ?? 400
        return SVGFace(name: name, weight: weight, italic: symbolic & CTFontSymbolicTraits.traitItalic.rawValue != 0,
                       width: traits[kCTFontWidthTrait as String] as? Double ?? 0)
    }

    mutating func faces(_ family: String) -> [SVGFace] {
        let key = family.lowercased()
        if let found = faceCache[key] { return found }
        var name = Self.generic[key] ?? family
        if key == "system-ui" || key == "-apple-system", let system = CTFontCreateUIFontForLanguage(.system, 12, nil) {
            name = CTFontCopyFamilyName(system) as String
        }
        let wanted = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: name] as CFDictionary)
        let found = CTFontDescriptorCreateMatchingFontDescriptors(wanted, NSSet(object: kCTFontFamilyNameAttribute)) as? [CTFontDescriptor] ?? []
        var faces = found.compactMap(Self.face)
        if faces.isEmpty {
            let font = CTFontCreateWithName(family as CFString, 12, nil)
            if (CTFontCopyPostScriptName(font) as String).caseInsensitiveCompare(family) == .orderedSame,
               let face = Self.face(CTFontCopyFontDescriptor(font)) {
                faces = [face]
            }
        }
        faceCache[key] = faces
        return faces
    }

    mutating func choice(_ font: Style.Font) -> SVGFontChoice {
        let key = "\(font.families)|\(font.weight)|\(font.italic)"
        if let found = choices[key] { return found }
        var picked = SVGFontChoice(name: "Times-Roman", bold: font.weight >= 600, slant: font.italic)
        for family in font.families + [Self.standardFamily] {
            let faces = faces(family)
            guard !faces.isEmpty else { continue }
            picked = Self.pick(faces, weight: font.weight, italic: font.italic)
            break
        }
        choices[key] = picked
        return picked
    }

    static func pick(_ faces: [SVGFace], weight wanted: Int, italic: Bool) -> SVGFontChoice {
        let width = faces.map { abs($0.width) }.min() ?? 0
        var pool = faces.filter { abs($0.width) == width }
        let styled = pool.filter { $0.italic == italic }
        if !styled.isEmpty { pool = styled }
        func rank(_ weight: Int) -> (Int, Int) {
            if (400...500).contains(wanted) {
                if weight >= wanted && weight <= 500 { return (0, weight - wanted) }
                return weight < wanted ? (1, wanted - weight) : (2, weight - wanted)
            }
            if wanted < 400 { return weight <= wanted ? (0, wanted - weight) : (1, weight - wanted) }
            return weight >= wanted ? (0, weight - wanted) : (1, wanted - weight)
        }
        let best = pool.min {
            let (left, right) = (rank($0.weight), rank($1.weight))
            return (left.0, left.1, $0.name) < (right.0, right.1, $1.name)
        } ?? faces[0]
        return SVGFontChoice(name: best.name, bold: wanted >= 600 && best.weight < 600, slant: italic && styled.isEmpty)
    }

    mutating func ctFont(_ name: String, _ size: Double) -> CTFont {
        let key = "\(name)|\(size)"
        if let found = ctFonts[key] { return found }
        let font = CTFontCreateWithName(name as CFString, size, nil)
        ctFonts[key] = font
        return font
    }

    mutating func outline(_ font: CTFont, _ glyph: CGGlyph, bold: Bool, slant: Bool) throws -> Int? {
        let size = Double(CTFontGetSize(font))
        let key = SVGOutlineKey(font: CTFontCopyPostScriptName(font) as String, size: size, glyph: glyph, bold: bold, slant: slant)
        if let found = outlineIndex[key] { return found }
        var matrix = slant ? Self.slant : .identity
        var segments: [SVGSegment] = []
        CTFontCreatePathForGlyph(font, glyph, &matrix)?.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: segments.append(.move(points[0]))
            case .addLineToPoint: segments.append(.line(points[0]))
            case .addQuadCurveToPoint: segments.append(.quad(points[0], points[1]))
            case .addCurveToPoint: segments.append(.cubic(points[0], points[1], points[2]))
            case .closeSubpath: segments.append(.close)
            @unknown default: break
            }
        }
        if bold {
            let shift = CGAffineTransform(translationX: size / Self.boldScale, y: 0)
            segments += segments.map { $0.applying(shift) }
        }
        guard segments.contains(where: { if case .move = $0 { false } else if case .close = $0 { false } else { true } }) else {
            outlineIndex[key] = .some(nil)
            return nil
        }
        guard budget >= segments.count else { throw MacLensError.tooLarge }
        budget -= segments.count
        outlines.append(segments)
        outlineBoxes.append(SVGPathData.bounds(segments) ?? .null)
        outlineIndex[key] = outlines.count - 1
        return outlines.count - 1
    }

    static let boldScale = 36.0
}

struct SVGOutlineKey: Hashable {
    var font: String
    var size: Double
    var glyph: CGGlyph
    var bold: Bool
    var slant: Bool
}

struct SVGPathTable: Sendable {
    var points: [CGPoint] = []
    var lengths: [Double] = []

    var total: Double { lengths.last ?? 0 }

    init(_ segments: [SVGSegment]) {
        var current = CGPoint.zero
        var start = CGPoint.zero
        func add(_ point: CGPoint, jump: Bool = false) {
            let last = lengths.last ?? 0
            lengths.append(jump || points.isEmpty ? last : last + hypot(point.x - current.x, point.y - current.y))
            points.append(point)
            current = point
        }
        func curve(_ at: (Double) -> CGPoint) {
            for step in 1...16 { add(at(Double(step) / 16)) }
        }
        for segment in segments {
            switch segment {
            case .move(let point):
                add(point, jump: true)
                start = point
            case .line(let point):
                add(point)
            case .quad(let control, let point):
                let from = current
                curve { t in
                    let u = 1 - t
                    return CGPoint(x: u * u * from.x + 2 * u * t * control.x + t * t * point.x,
                                   y: u * u * from.y + 2 * u * t * control.y + t * t * point.y)
                }
            case .cubic(let first, let second, let point):
                let from = current
                curve { t in
                    let u = 1 - t
                    let (a, b, c, d) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
                    return CGPoint(x: a * from.x + b * first.x + c * second.x + d * point.x,
                                   y: a * from.y + b * first.y + c * second.y + d * point.y)
                }
            case .close:
                add(start)
            }
        }
    }

    func at(_ distance: Double) -> (point: CGPoint, angle: Double)? {
        guard points.count > 1, distance >= 0, distance <= total else { return nil }
        var (low, high) = (1, lengths.count - 1)
        while low < high {
            let middle = (low + high) / 2
            if lengths[middle] < distance { low = middle + 1 } else { high = middle }
        }
        var index = low
        while index < lengths.count - 1, lengths[index] == lengths[index - 1] { index += 1 }
        let (from, to) = (points[index - 1], points[index])
        let span = lengths[index] - lengths[index - 1]
        let t = span > 0 ? min(1, max(0, (distance - lengths[index - 1]) / span)) : 0
        let point = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
        return (point, atan2(to.y - from.y, to.x - from.x) * 180 / .pi)
    }
}

extension SVGDocument.Builder {
    struct TextSpan {
        var style: Style
        var declared: [String: String]
        var decorations: [Int: Int]
        var preserve: Bool
    }

    struct TextRange {
        var element: Int
        var span: Int
        var start: Int
        var end: Int
    }

    struct TextPath {
        var element: Int
        var table: SVGPathTable
        var start: Double
    }

    struct CollectedText {
        var units: [UInt16] = []
        var owners: [Int] = []
        var paths: [Int] = []
        var spans: [TextSpan] = []
        var ranges: [TextRange] = []
        var textPaths: [TextPath] = []
    }

    enum TextStep {
        case open(Int, span: Int, path: Int)
        case characters(String, span: Int, path: Int)
        case close(Int)
    }

    static let underline = 1
    static let overline = 2
    static let lineThrough = 4

    static func countCharacters(_ elements: [SVGMarkup.Element]) throws {
        var count = 0
        for element in elements where element.isSVG && ["text", "tspan", "textPath"].contains(element.name) {
            for case .text(let piece) in element.children { count += piece.utf16.count }
            guard count <= SVGLimits.characters else { throw MacLensError.tooLarge }
        }
    }

    static func decorations(_ text: String?, _ span: Int, inherited: [Int: Int] = [:]) -> [Int: Int] {
        let words = Set((text ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init))
        var result = inherited
        for (bit, word) in [(underline, "underline"), (overline, "overline"), (lineThrough, "line-through")] where words.contains(word) {
            result[bit] = span
        }
        return result
    }

    private func push(_ index: Int, span: Int, path: Int, into work: inout [TextStep]) {
        for child in elements[index].children.reversed() {
            switch child {
            case .text(let piece):
                work.append(.characters(piece, span: span, path: path))
            case .element(let element):
                let name = elements[element].name
                if elements[element].isSVG, name == "tspan" || name == "a" || name == "textPath" && path < 0 {
                    work.append(.open(element, span: span, path: path))
                }
            }
        }
    }

    mutating func textPath(_ index: Int, _ viewport: CGSize, _ size: Double) throws -> TextPath? {
        let attributes = elements[index].attributes
        guard let link = (attributes["href"] ?? attributes["xlink:href"])?.trimmingCharacters(in: .whitespacesAndNewlines),
              link.hasPrefix("#"), let target = references.ids[String(link.dropFirst())], elements[target].isSVG else { return nil }
        if pathTables[target] == nil {
            var joints: Set<Int> = []
            let transform = Self.transform(elements[target].attributes)
            let segments = try geometry(elements[target].name, elements[target].attributes, viewport, joints: &joints)
            pathTables[target] = .some(segments.map { SVGPathTable($0.map { $0.applying(transform) }) })
        }
        guard let found = pathTables[target], let table = found, table.total > 0 else { return nil }
        let offset = attributes["startOffset"].flatMap(SVGValues.length)
        var start = offset?.resolved(percentOf: table.total, fontSize: size) ?? 0
        if case .user? = offset, let declared = elements[target].attributes["pathLength"].flatMap(SVGValues.number), declared > 0 {
            start *= table.total / declared
        }
        return TextPath(element: index, table: table, start: start)
    }

    mutating func collect(_ index: Int, _ style: Style, _ declared: [String: String], _ viewport: CGSize) throws -> CollectedText {
        var text = CollectedText()
        var preserve = style.font.preserve
        if declared["white-space"] == nil {
            var at: Int? = index
            while let current = at {
                if let space = elements[current].attributes["xml:space"] {
                    preserve = space == "preserve"
                    break
                }
                at = elements[current].parent
            }
        }
        text.spans.append(TextSpan(style: style, declared: declared, decorations: Self.decorations(declared["text-decoration"], 0), preserve: preserve))
        text.ranges.append(TextRange(element: index, span: 0, start: 0, end: 0))
        var work: [TextStep] = [.close(0)]
        push(index, span: 0, path: -1, into: &work)
        var space = true
        while let step = work.popLast() {
            switch step {
            case .close(let range):
                text.ranges[range].end = text.units.count
            case .characters(let piece, let span, let path):
                let keep = text.spans[span].preserve
                for var unit in piece.utf16 {
                    if unit == 10 || unit == 13 {
                        guard keep else { continue }
                        unit = 32
                    }
                    if unit == 9 { unit = 32 }
                    if unit == 32, !keep, space { continue }
                    space = unit == 32
                    text.units.append(unit)
                    text.owners.append(span)
                    text.paths.append(path)
                }
            case .open(let child, let span, var path):
                let parent = text.spans[span]
                let childDeclared = try resolved(sheet.declared(child), parent: parent.declared)
                guard childDeclared["display"]?.trimmingCharacters(in: .whitespacesAndNewlines) != "none" else { continue }
                let childStyle = parent.style.applying(childDeclared)
                if elements[child].name == "textPath" {
                    guard let made = try textPath(child, viewport, childStyle.font.size) else { continue }
                    text.textPaths.append(made)
                    path = text.textPaths.count - 1
                }
                var keep = parent.preserve
                if let value = elements[child].attributes["xml:space"] {
                    keep = value == "preserve"
                } else if childDeclared["white-space"] != nil {
                    keep = childStyle.font.preserve
                }
                text.spans.append(TextSpan(style: childStyle, declared: childDeclared,
                                           decorations: Self.decorations(childDeclared["text-decoration"], text.spans.count,
                                                                         inherited: parent.decorations),
                                           preserve: keep))
                text.ranges.append(TextRange(element: child, span: text.spans.count - 1, start: text.units.count, end: text.units.count))
                work.append(.close(text.ranges.count - 1))
                push(child, span: text.spans.count - 1, path: path, into: &work)
            }
        }
        while text.units.last == 32, let owner = text.owners.last, !text.spans[owner].preserve {
            text.units.removeLast()
            text.owners.removeLast()
            text.paths.removeLast()
        }
        for index in text.ranges.indices {
            text.ranges[index].start = min(text.ranges[index].start, text.units.count)
            text.ranges[index].end = min(text.ranges[index].end, text.units.count)
        }
        return text
    }
}

extension SVGDocument.Builder {
    struct TextCharacter {
        var x = 0.0
        var y = 0.0
        var advance = 0.0
        var spacing = 0.0
        var scale = 1.0
        var rotate = 0.0
        var metrics = false
        var anchored = false
        var hidden = false
        var orient: CGPoint?
    }

    struct TextGlyph {
        var unit: Int
        var glyph: CGGlyph
        var font: Int
        var offset: CGPoint
        var bold: Bool
        var slant: Bool
    }

    struct TextMetrics {
        var ascent: Double
        var descent: Double
        var shift: Double
    }

    struct TextPiece {
        var span: Int
        var glyphs: [SVGGlyph] = []
        var emoji: [SVGEmoji] = []
        var segments: [SVGSegment] = []
        var ink = CGRect.null
    }

    struct TextLayout {
        var pieces: [TextPiece]
        var spans: [TextSpan]
        var cells: CGRect
    }

    private mutating func metrics(_ span: TextSpan) -> TextMetrics {
        let font = ctFont(choice(span.style.font).name, span.style.font.size)
        var (ascent, descent) = (Double(CTFontGetAscent(font)), Double(CTFontGetDescent(font)))
        if Self.tallFamilies.contains((CTFontCopyFamilyName(font) as String).lowercased()) { ascent += ((ascent + descent) * 0.15).rounded() }
        let size = span.style.font.size
        var shift = 0.0
        switch span.declared["baseline-shift"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "sub"?: shift = -(ascent + descent) / 2
        case "super"?: shift = (ascent + descent) / 2
        case let text?: shift = SVGValues.length(text)?.resolved(percentOf: size, fontSize: size) ?? 0
        case nil: break
        }
        switch span.style.font.baseline {
        case "text-before-edge", "text-top", "before-edge": shift -= ascent
        case "middle": shift -= Double(CTFontGetXHeight(font)) / 2
        case "central": shift -= (ascent - descent) / 2
        case "text-after-edge", "text-bottom", "after-edge", "ideographic": shift += descent
        case "hanging": shift -= ascent * 0.8
        case "mathematical": shift -= ascent / 2
        default: break
        }
        return TextMetrics(ascent: ascent, descent: descent, shift: shift)
    }

    mutating func textLayout(_ index: Int, _ style: Style, _ declared: [String: String], _ viewport: CGSize) throws -> TextLayout {
        let text = try collect(index, style, declared, viewport)
        let count = text.units.count
        guard characters >= count else { throw MacLensError.tooLarge }
        characters -= count
        guard count > 0 else { return TextLayout(pieces: [], spans: text.spans, cells: .null) }
        var xs = [Double?](repeating: nil, count: count)
        var ys = xs
        var dxs = xs
        var dys = xs
        var rotates = xs
        for range in text.ranges where range.start < range.end {
            let attributes = elements[range.element].attributes
            let size = text.spans[range.span].style.font.size
            func place(_ key: String, _ reference: Double, into values: inout [Double?]) {
                guard let list = attributes[key].flatMap(SVGValues.lengths) else { return }
                for (offset, value) in list.prefix(range.end - range.start).enumerated() {
                    values[range.start + offset] = value.resolved(percentOf: reference, fontSize: size)
                }
            }
            place("x", viewport.width, into: &xs)
            place("y", viewport.height, into: &ys)
            place("dx", viewport.width, into: &dxs)
            place("dy", viewport.height, into: &dys)
            if let list = attributes["rotate"].flatMap(SVGValues.numbers), let last = list.last {
                for unit in range.start..<range.end {
                    rotates[unit] = (unit - range.start < list.count ? list[unit - range.start] : last).truncatingRemainder(dividingBy: 360)
                }
            }
        }
        var chars = [TextCharacter](repeating: TextCharacter(), count: count)
        for unit in 0..<count {
            let font = text.spans[text.owners[unit]].style.font
            chars[unit].spacing = font.letterSpacing
            let previous = unit > 0 && text.owners[unit - 1] == text.owners[unit] ? text.units[unit - 1] : 0
            if font.wordSpacing != 0, text.units[unit] == 32, previous != 32 { chars[unit].spacing += font.wordSpacing }
            chars[unit].rotate = rotates[unit] ?? 0
        }
        var glyphs: [TextGlyph] = []
        var fonts: [CTFont] = []
        var start = 0
        while start < count {
            var end = start + 1
            while end < count, text.owners[end] == text.owners[start], text.paths[end] == text.paths[start], xs[end] == nil, ys[end] == nil,
                  chars[end - 1].spacing == 0 {
                end += 1
            }
            try shape(text, start, end, &chars, &glyphs, &fonts)
            start = end
        }
        var position = 0.0
        for unit in 0..<count {
            chars[unit].x = position
            if chars[unit].metrics { position += chars[unit].advance + chars[unit].spacing }
        }
        var shift = CGPoint.zero
        for unit in 0..<count {
            shift.x += dxs[unit] ?? 0
            shift.y += dys[unit] ?? 0
            chars[unit].x += shift.x
            chars[unit].y += shift.y
        }
        applyLength(text, viewport, &chars)
        shift = .zero
        for unit in 0..<count {
            if chars[unit].metrics {
                if let x = xs[unit] {
                    shift.x = x + (dxs[unit] ?? 0) - chars[unit].x
                    chars[unit].anchored = true
                }
                if let y = ys[unit] {
                    shift.y = y + (dys[unit] ?? 0) - chars[unit].y
                    chars[unit].anchored = true
                }
            }
            chars[unit].x += shift.x
            chars[unit].y += shift.y
        }
        chars[0].anchored = true
        var chunk = 0
        for unit in 1...count where unit == count || chars[unit].anchored || text.paths[unit] != text.paths[unit - 1] {
            if text.paths[chunk] < 0 {
                let move = -Self.extent(chars, chunk..<unit) * text.spans[text.owners[chunk]].style.font.anchor
                for inner in chunk..<unit { chars[inner].x += move }
            }
            chunk = unit
        }
        let metrics = text.spans.map { self.metrics($0) }
        for path in text.textPaths.indices {
            onPath(path, text, xs, ys, dxs, dys, metrics, &chars)
        }
        return try pieces(text, chars, glyphs, fonts, metrics)
    }

    static func extent(_ chars: [TextCharacter], _ range: Range<Int>) -> Double {
        guard let first = range.first(where: { chars[$0].metrics }), let last = range.last(where: { chars[$0].metrics }) else { return 0 }
        return chars[last].x + chars[last].advance * chars[last].scale - chars[first].x
    }

    private mutating func shape(_ text: CollectedText, _ start: Int, _ end: Int, _ chars: inout [TextCharacter], _ glyphs: inout [TextGlyph],
                                _ fonts: inout [CTFont]) throws {
        let style = text.spans[text.owners[start]].style
        let choice = choice(style.font)
        let font = ctFont(choice.name, style.font.size)
        let string = String(decoding: text.units[start..<end], as: UTF16.self)
        guard let attributed = CFAttributedStringCreate(nil, string as CFString, [kCTFontAttributeName: font] as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attributed)
        let first = glyphs.count
        var advances = [Double](repeating: 0, count: end - start)
        var extra = 0.0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName].map { $0 as! CTFont } ?? font
            let own = (CTFontCopyPostScriptName(runFont) as String) == choice.name
            let bold = own && choice.bold
            let boost = bold ? Double(CTFontGetSize(runFont)) / Self.boldScale : 0
            var ids = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            var sizes = [CGSize](repeating: .zero, count: count)
            let all = CFRange(location: 0, length: 0)
            CTRunGetGlyphs(run, all, &ids)
            CTRunGetPositions(run, all, &positions)
            CTRunGetStringIndices(run, all, &indices)
            CTRunGetAdvances(run, all, &sizes)
            fonts.append(runFont)
            for at in 0..<count where indices[at] >= 0 && indices[at] < end - start {
                glyphs.append(TextGlyph(unit: start + indices[at], glyph: ids[at], font: fonts.count - 1,
                                        offset: CGPoint(x: positions[at].x + extra, y: -positions[at].y), bold: bold, slant: own && choice.slant))
                extra += boost
                advances[indices[at]] += sizes[at].width + boost
                chars[start + indices[at]].metrics = true
            }
        }
        var pens = [Double](repeating: 0, count: end - start)
        var pen = 0.0
        for offset in 0..<end - start {
            pens[offset] = pen
            pen += advances[offset]
            chars[start + offset].advance = advances[offset]
        }
        for at in first..<glyphs.count { glyphs[at].offset.x -= pens[glyphs[at].unit - start] }
    }

    private func applyLength(_ text: CollectedText, _ viewport: CGSize, _ chars: inout [TextCharacter]) {
        for range in text.ranges.reversed() where range.start < range.end && elements[range.element].name != "textPath" {
            let attributes = elements[range.element].attributes
            let size = text.spans[range.span].style.font.size
            guard let length = attributes["textLength"].flatMap(SVGValues.length)?.resolved(percentOf: viewport.width, fontSize: size),
                  length >= 0 else { continue }
            let units = (range.start..<range.end).filter { text.paths[$0] < 0 }
            guard let first = units.first(where: { chars[$0].metrics }), let last = units.last(where: { chars[$0].metrics }) else { continue }
            let total = chars[last].x + chars[last].advance * chars[last].scale - chars[first].x
            guard total > 0 else { continue }
            if attributes["lengthAdjust"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "spacingAndGlyphs" {
                let scale = length / total
                for unit in units {
                    chars[unit].x = chars[first].x + (chars[unit].x - chars[first].x) * scale
                    chars[unit].scale *= scale
                }
                continue
            }
            let measured = units.filter { chars[$0].metrics }.count
            let spacing = measured > 1 ? (length - total) / Double(measured - 1) : 0
            var shift = 0.0
            for unit in units where chars[unit].metrics {
                chars[unit].x += shift
                shift += spacing
            }
        }
    }
}

extension SVGDocument.Builder {
    private func onPath(_ path: Int, _ text: CollectedText, _ xs: [Double?], _ ys: [Double?], _ dxs: [Double?], _ dys: [Double?],
                        _ metrics: [TextMetrics], _ chars: inout [TextCharacter]) {
        guard let first = text.paths.firstIndex(of: path), let last = text.paths.lastIndex(of: path) else { return }
        let textPath = text.textPaths[path]
        var (anchorShift, total) = (0.0, 0.0)
        var chunk = first
        for unit in first + 1...last + 1 where unit == last + 1 || chars[unit].anchored {
            let length = Self.extent(chars, chunk..<unit)
            anchorShift -= length * text.spans[text.owners[chunk]].style.font.anchor
            total += length
            chunk = unit
        }
        var (spacing, scaling) = (0.0, 1.0)
        let attributes = elements[textPath.element].attributes
        let size = text.ranges.first { $0.element == textPath.element }.map { text.spans[$0.span].style.font.size } ?? SVGDocument.fontSize
        if let length = attributes["textLength"].flatMap(SVGValues.length)?.resolved(percentOf: textPath.table.total, fontSize: size), length >= 0 {
            if attributes["lengthAdjust"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "spacingAndGlyphs" {
                if total > 0 { scaling = length / total }
            } else {
                let measured = (first...last).filter { chars[$0].metrics }.count
                if measured > 1 { spacing = (length - total) / Double(measured - 1) }
            }
        }
        let start = textPath.start + anchorShift
        var (offset, perpendicular) = (start, 0.0)
        var after: CGPoint?
        var line: CGPoint?
        for unit in first...last where chars[unit].metrics {
            if let x = xs[unit] { offset = x + start }
            offset += dxs[unit] ?? 0
            perpendicular += dys[unit] ?? 0
            let advance = chars[unit].advance * scaling
            let middle = offset + advance / 2
            offset += advance + spacing + chars[unit].spacing * scaling
            line = CGPoint(x: chars[unit].x + chars[unit].advance + chars[unit].spacing, y: chars[unit].y)
            guard let (point, angle) = textPath.table.at(middle) else {
                chars[unit].hidden = true
                continue
            }
            chars[unit].rotate += angle
            (chars[unit].x, chars[unit].y, chars[unit].scale) = (point.x, point.y, scaling)
            chars[unit].orient = CGPoint(x: -advance / 2, y: perpendicular - metrics[text.owners[unit]].shift)
            after = CGPoint(x: point.x + chars[unit].advance, y: point.y)
        }
        guard let after, let line else { return }
        var (moveX, moveY) = (true, true)
        for unit in last + 1..<chars.count {
            guard text.paths[unit] < 0 else { break }
            if xs[unit] != nil { moveX = false }
            if ys[unit] != nil { moveY = false }
            guard moveX || moveY else { break }
            if moveX { chars[unit].x += after.x - line.x }
            if moveY { chars[unit].y += after.y - line.y }
        }
    }

    private static func placement(_ char: TextCharacter, _ shift: Double) -> CGAffineTransform {
        var transform = CGAffineTransform(scaleX: char.scale, y: 1)
        if let orient = char.orient { transform = transform.concatenating(CGAffineTransform(translationX: orient.x, y: orient.y)) }
        return transform.concatenating(CGAffineTransform(rotationAngle: char.rotate * .pi / 180))
            .concatenating(CGAffineTransform(translationX: char.x, y: char.orient == nil ? char.y - shift : char.y))
    }

    private mutating func pieces(_ text: CollectedText, _ chars: [TextCharacter], _ glyphs: [TextGlyph], _ fonts: [CTFont],
                                 _ metrics: [TextMetrics]) throws -> TextLayout {
        var pieces: [TextPiece] = []
        var cells = CGRect.null
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        for glyph in glyphs where !chars[glyph.unit].hidden {
            let span = text.owners[glyph.unit]
            guard text.spans[span].style.visible else { continue }
            if pieces.last?.span != span { pieces.append(TextPiece(span: span)) }
            let transform = flip.concatenating(CGAffineTransform(translationX: glyph.offset.x, y: glyph.offset.y))
                .concatenating(Self.placement(chars[glyph.unit], metrics[span].shift))
            let font = fonts[glyph.font]
            let last = pieces.count - 1
            if let outline = try outline(font, glyph.glyph, bold: glyph.bold, slant: glyph.slant) {
                pieces[last].glyphs.append(SVGGlyph(outline: outline, transform: transform))
                pieces[last].ink = pieces[last].ink.union(outlineBoxes[outline].applying(transform))
            } else if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
                var id = glyph.glyph
                var rect = CGRect.zero
                CTFontGetBoundingRectsForGlyphs(font, .horizontal, &id, &rect, 1)
                pieces[last].emoji.append(SVGEmoji(font: CTFontCopyPostScriptName(font) as String, size: Double(CTFontGetSize(font)),
                                                   glyph: glyph.glyph, transform: transform))
                pieces[last].ink = pieces[last].ink.union(rect.applying(transform))
            }
        }
        for unit in chars.indices where chars[unit].metrics && !chars[unit].hidden {
            let span = text.owners[unit]
            let metric = metrics[span]
            let placement = Self.placement(chars[unit], metric.shift)
            cells = cells.union(CGRect(x: 0, y: -metric.ascent, width: chars[unit].advance, height: metric.ascent + metric.descent)
                .applying(placement))
            let width = chars[unit].advance + chars[unit].spacing
            for bit in [Self.underline, Self.overline, Self.lineThrough] {
                guard let owner = text.spans[span].decorations[bit], text.spans[owner].style.visible else { continue }
                let (thickness, ascent) = (text.spans[owner].style.font.size / 20, metrics[owner].ascent)
                let top = bit == Self.underline ? thickness * 1.5 : bit == Self.overline ? thickness - ascent : -ascent * 3 / 8
                let segments = SVGPathData.rect(CGRect(x: 0, y: top, width: width, height: thickness), rx: 0, ry: 0).map { $0.applying(placement) }
                guard budget >= segments.count else { throw MacLensError.tooLarge }
                budget -= segments.count
                if !pieces.contains(where: { $0.span == owner }) { pieces.append(TextPiece(span: owner)) }
                if let at = pieces.lastIndex(where: { $0.span == owner }) { pieces[at].segments += segments }
            }
        }
        return TextLayout(pieces: pieces, spans: text.spans, cells: cells)
    }

    mutating func text(_ node: SVGDocument.Node, _ index: Int, _ style: Style, _ declared: [String: String], _ viewport: CGSize, _ depth: Int) throws {
        let layout = try textLayout(index, style, declared, viewport)
        guard !layout.pieces.isEmpty else { return }
        let cells = layout.cells.isNull ? CGRect.zero : layout.cells
        let box = SVGPathData.rect(cells, rx: 0, ry: 0)
        let group = nodes.count
        nodes.append(node)
        for piece in layout.pieces {
            let span = layout.spans[piece.span].style
            var fill: SVGDocument.Fill?
            if let paint = try serve(span.fill, span.fillOpacity, span, box, viewport, depth) { fill = SVGDocument.Fill(paint: paint, evenOdd: false) }
            let stroke = try self.stroke(span, box, viewport, depth)
            guard fill != nil || stroke != nil else { continue }
            let shape = SVGDocument.Shape(segments: piece.segments, fill: fill, stroke: stroke, strokeFirst: span.strokeFirst, nonScaling: false,
                              glyphs: piece.glyphs, emoji: piece.emoji)
            var bounds = piece.ink.union(SVGPathData.bounds(piece.segments) ?? .null)
            if let stroke {
                let reach = stroke.width / 2 * (stroke.join == .miter ? max(stroke.miterLimit, 2.0.squareRoot()) : 2.0.squareRoot())
                bounds = bounds.insetBy(dx: -reach, dy: -reach)
            }
            nodes.append(SVGDocument.Node(kind: .shape(shape), transform: .identity, clip: nil, opacity: 1, isolated: false, single: fill == nil || stroke == nil,
                              end: nodes.count + 1, bounds: bounds.isNull ? nil : bounds, box: cells))
        }
        finish(group)
    }
}
