import Accelerate
import CoreGraphics
import CoreImage
import Dispatch
import Foundation
import MacLensInterface

struct SVGFilter: Sendable {
    enum Input: Sendable, Equatable {
        case source
        case sourceAlpha
        case none
        case result(Int)
    }

    enum Operation: Sendable, Equatable {
        case blur(x: Double, y: Double, duplicate: Bool)
        case offset(dx: Double, dy: Double)
        case flood(SVGColor)
        case matrix([Double])
        case composite(String)
        case arithmetic([Double])
        case blend(String?)
        case merge
        case shadow(dx: Double, dy: Double, x: Double, y: Double, color: SVGColor)
        case morphology(dilate: Bool, x: Double, y: Double)
    }

    struct Primitive: Sendable {
        var operation: Operation
        var inputs: [Input]
        var x: Double?
        var y: Double?
        var width: Double?
        var height: Double?
        var linearRGB: Bool
    }

    var region: CGRect
    var boundingBox: Bool
    var primitiveBoundingBox: Bool
    var primitives: [Primitive]

    func area(_ box: CGRect?) -> CGRect? {
        guard boundingBox else { return region }
        guard let box, box.width > 0, box.height > 0 else { return nil }
        return region.applying(SVGRenderer.box(box))
    }

    func scale(_ ctm: CGAffineTransform, _ box: CGRect?) -> (x: Double, y: Double) {
        var x = hypot(ctm.a, ctm.b)
        var y = hypot(ctm.c, ctm.d)
        if primitiveBoundingBox, let box {
            x *= box.width
            y *= box.height
        }
        return (x, y)
    }

    func vector(_ dx: Double, _ dy: Double, _ ctm: CGAffineTransform, _ box: CGRect?) -> CGPoint {
        var (dx, dy) = (dx, dy)
        if primitiveBoundingBox, let box {
            dx *= box.width
            dy *= box.height
        }
        return CGPoint(x: ctm.a * dx + ctm.c * dy, y: ctm.b * dx + ctm.d * dy)
    }

    func reach(_ ctm: CGAffineTransform, _ box: CGRect?) -> Double {
        let (x, y) = scale(ctm, box)
        func spread(_ a: Double, _ b: Double) -> Double {
            max(min(max(a * x, 0), SVGLimits.blurPixels), min(max(b * y, 0), SVGLimits.blurPixels))
        }
        func shift(_ dx: Double, _ dy: Double) -> Double {
            let move = vector(dx, dy, ctm, box)
            return hypot(move.x, move.y)
        }
        return primitives.reduce(0) { total, primitive in
            switch primitive.operation {
            case .blur(let a, let b, _): total + 3 * spread(a, b)
            case .offset(let dx, let dy): total + shift(dx, dy)
            case .shadow(let dx, let dy, let a, let b, _): total + 3 * spread(a, b) + shift(dx, dy)
            case .morphology(_, let a, let b): total + min(max(a * x, b * y, 0), SVGLimits.morphologyPixels)
            default: total
            }
        }
    }

    func device(_ region: CGRect, _ ctm: CGAffineTransform, _ box: CGRect?, clip: CGRect, limit: Int) -> CGRect {
        let pad = min(reach(ctm, box), Double(limit))
        return clip.insetBy(dx: -pad, dy: -pad).intersection(region.applying(ctm)).integral
    }

    var bytesPerPixel: Double {
        primitives.reduce(24) { total, primitive in
            switch primitive.operation {
            case .blur, .shadow, .morphology, .arithmetic: total + 48
            default: total + 4
            }
        }
    }

    func resolution(_ device: CGRect) -> Double {
        min(1, (SVGLimits.filterBytes / (SVGBuffers.area(device) * bytesPerPixel)).squareRoot())
    }
}

extension SVGDocument.Builder {
    static let blendModes: [String: String] = [
        "multiply": "CIMultiplyBlendMode", "screen": "CIScreenBlendMode", "darken": "CIDarkenBlendMode", "lighten": "CILightenBlendMode",
        "overlay": "CIOverlayBlendMode", "color-dodge": "CIColorDodgeBlendMode", "color-burn": "CIColorBurnBlendMode",
        "hard-light": "CIHardLightBlendMode", "soft-light": "CISoftLightBlendMode", "difference": "CIDifferenceBlendMode",
        "exclusion": "CIExclusionBlendMode", "hue": "CIHueBlendMode", "saturation": "CISaturationBlendMode", "color": "CIColorBlendMode",
        "luminosity": "CILuminosityBlendMode",
    ]

    mutating func filter(_ declared: [String: String], _ viewport: CGSize, _ depth: Int) throws -> SVGFilter? {
        guard let index = linked(declared["filter"], "filter"), depth < SVGLimits.referenceDepth else { return nil }
        if let found = filters[index] { return found }
        let made = try makeFilter(index, viewport)
        filters[index] = .some(made)
        return made
    }

    private mutating func makeFilter(_ index: Int, _ viewport: CGSize) throws -> SVGFilter? {
        let attributes = elements[index].attributes
        func units(_ key: String, _ standard: String) -> Bool {
            (attributes[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? standard) == "objectBoundingBox"
        }
        let boundingBox = units("filterUnits", "objectBoundingBox")
        func value(_ key: String, _ standard: String, _ reference: Double) -> Double {
            Self.length(attributes[key] ?? standard, boundingBox ? 1 : reference) ?? Self.length(standard, boundingBox ? 1 : reference) ?? 0
        }
        let region = CGRect(x: value("x", "-10%", viewport.width), y: value("y", "-10%", viewport.height),
                            width: value("width", "120%", viewport.width), height: value("height", "120%", viewport.height))
        guard region.width > 0, region.height > 0 else { return nil }
        var filter = SVGFilter(region: region, boundingBox: boundingBox, primitiveBoundingBox: units("primitiveUnits", "userSpaceOnUse"),
                               primitives: [])
        var names: [String: Int] = [:]
        var cost = 0
        for child in children(index) where elements[child].name.hasPrefix("fe") {
            cost += elements[child].name == "feMerge" ? max(1, children(child, named: "feMergeNode").count) : 1
            guard cost <= SVGLimits.filterPrimitives,
                  var primitive = try primitive(child, names, filter.primitives.count) else { return nil }
            let own = elements[child].attributes
            func place(_ key: String, _ reference: Double) -> Double? {
                Self.length(own[key], filter.primitiveBoundingBox ? 1 : reference)
            }
            (primitive.x, primitive.y) = (place("x", viewport.width), place("y", viewport.height))
            (primitive.width, primitive.height) = (place("width", viewport.width), place("height", viewport.height))
            if let name = own["result"]?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { names[name] = filter.primitives.count }
            filter.primitives.append(primitive)
        }
        return filter
    }

    private mutating func primitive(_ index: Int, _ names: [String: Int], _ count: Int) throws
        -> SVGFilter.Primitive? {
        let attributes = elements[index].attributes
        let (style, declared) = try inherited(index)
        func input(_ text: String?) -> SVGFilter.Input {
            switch text?.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "SourceGraphic": return .source
            case "SourceAlpha": return .sourceAlpha
            case "BackgroundImage", "BackgroundAlpha", "FillPaint", "StrokePaint": return .none
            case let name? where names[name] != nil: return .result(names[name] ?? 0)
            default: return count == 0 ? .source : .result(count - 1)
            }
        }
        func numbers(_ key: String, _ standard: [Double]) -> [Double] {
            attributes[key].flatMap(SVGValues.numbers).flatMap { $0.isEmpty ? nil : $0 } ?? standard
        }
        func pair(_ key: String, _ standard: Double) -> (Double, Double) {
            let values = numbers(key, [standard])
            return (values[0], values.count > 1 ? values[1] : values[0])
        }
        func word(_ key: String) -> String? { attributes[key]?.trimmingCharacters(in: .whitespacesAndNewlines) }
        func flood() -> SVGColor {
            let text = declared["flood-color"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "black"
            var color = text.lowercased() == "currentcolor" ? style.color : SVGValues.color(text) ?? SVGColor(red: 0, green: 0, blue: 0, alpha: 1)
            color.alpha *= declared["flood-opacity"].flatMap { SVGDocument.Style.unit($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
            return color
        }
        var inputs = [input(attributes["in"])]
        let operation: SVGFilter.Operation
        switch elements[index].name {
        case "feGaussianBlur":
            let (x, y) = pair("stdDeviation", 0)
            operation = .blur(x: x, y: y, duplicate: word("edgeMode") == "duplicate")
        case "feOffset":
            operation = .offset(dx: SVGValues.number(word("dx") ?? "") ?? 0, dy: SVGValues.number(word("dy") ?? "") ?? 0)
        case "feFlood":
            inputs = []
            operation = .flood(flood())
        case "feColorMatrix":
            operation = .matrix(Self.colorMatrix(word("type") ?? "matrix", attributes["values"].flatMap(SVGValues.numbers)))
        case "feComposite":
            inputs.append(input(attributes["in2"]))
            let kind = word("operator") ?? "over"
            if kind == "arithmetic" {
                operation = .arithmetic(["k1", "k2", "k3", "k4"].map { attributes[$0].flatMap(SVGValues.number) ?? 0 })
            } else {
                guard ["over", "in", "out", "atop", "xor", "lighter"].contains(kind) else { return nil }
                operation = .composite(kind)
            }
        case "feBlend":
            inputs.append(input(attributes["in2"]))
            let mode = word("mode") ?? "normal"
            guard mode == "normal" || Self.blendModes[mode] != nil else { return nil }
            operation = .blend(Self.blendModes[mode])
        case "feMerge":
            inputs = children(index, named: "feMergeNode").map { input(elements[$0].attributes["in"]) }
            operation = .merge
        case "feDropShadow":
            let (x, y) = pair("stdDeviation", 2)
            operation = .shadow(dx: SVGValues.number(word("dx") ?? "") ?? 2, dy: SVGValues.number(word("dy") ?? "") ?? 2, x: x, y: y,
                                color: flood())
        case "feComponentTransfer":
            var values = Self.colorMatrix("matrix", nil)
            for (row, name) in ["feFuncR", "feFuncG", "feFuncB", "feFuncA"].enumerated() {
                guard let function = children(index, named: name).last else { continue }
                let own = elements[function].attributes
                switch own["type"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "identity" {
                case "identity":
                    continue
                case "linear":
                    values[row * 5 + row] = own["slope"].flatMap(SVGValues.number) ?? 1
                    values[row * 5 + 4] = own["intercept"].flatMap(SVGValues.number) ?? 0
                default:
                    return nil
                }
            }
            operation = .matrix(values)
        case "feMorphology":
            let (x, y) = pair("radius", 0)
            operation = .morphology(dilate: word("operator") == "dilate", x: x, y: y)
        default:
            return nil
        }
        return SVGFilter.Primitive(operation: operation, inputs: inputs, linearRGB: style.linearFilters)
    }

    static func colorMatrix(_ type: String, _ values: [Double]?) -> [Double] {
        let identity: [Double] = [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]
        switch type {
        case "saturate":
            let s = values?.count == 1 ? values?[0] ?? 1 : 1
            return [0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0, 0,
                    0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0, 0,
                    0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0, 0,
                    0, 0, 0, 1, 0]
        case "hueRotate":
            let angle = (values?.count == 1 ? values?[0] ?? 0 : 0) * .pi / 180
            let (c, s) = (cos(angle), sin(angle))
            return [0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0,
                    0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
                    0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0,
                    0, 0, 0, 1, 0]
        case "luminanceToAlpha":
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.2125, 0.7154, 0.0721, 0, 0]
        default:
            guard let values, values.count == 20 else { return identity }
            return values
        }
    }
}

extension SVGRenderer {
    static let filterContext = CIContext(options: [.cacheIntermediates: false])

    mutating func apply(_ filter: SVGFilter, _ nodes: ArraySlice<SVGDocument.Node>, box: CGRect?) throws {
        let visited = drawing.visited
        defer { drawing.visited = visited + nodes.count - 1 }
        guard !filter.primitives.isEmpty, let region = filter.area(box) else { return }
        let ctm = context.ctm
        let full = filter.device(region, ctm, box, clip: context.boundingBoxOfClipPath.applying(ctm), limit: limit)
        guard !full.isNull, !full.isInfinite, full.width >= 1, full.height >= 1 else { return }
        let factor = filter.resolution(full)
        let shrink = CGAffineTransform(scaleX: factor, y: factor)
        let device = factor < 1 ? full.applying(shrink).integral : full
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: Int(device.width), height: Int(device.height), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        drawing.buffers += 1
        canvas.translateBy(x: -device.minX, y: -device.minY)
        canvas.scaleBy(x: factor, y: factor)
        canvas.concatenate(ctm)
        let first = nodes.startIndex
        var content = nodes.map { node -> SVGDocument.Node in
            var node = node
            node.end -= first
            return node
        }
        (content[0].transform, content[0].clip, content[0].clipPath, content[0].mask, content[0].filter) = (.identity, nil, nil, nil, nil)
        (content[0].opacity, content[0].blend, content[0].isolated, content[0].isolate) = (1, .normal, false, false)
        var inner = SVGRenderer(context: canvas, limit: limit)
        inner.outlines = outlines
        inner.pictures = pictures
        inner.base = base.concatenating(shrink).concatenating(CGAffineTransform(translationX: -device.minX, y: -device.minY))
        inner.drawing = drawing
        try inner.draw(content)
        drawing = inner.drawing
        guard let picture = canvas.makeImage() else { return }
        let frame = CGRect(origin: .zero, size: device.size)
        let run = SVGFilterRun(filter: filter, ctm: ctm.concatenating(shrink), origin: device.origin, box: box, frame: frame, region: region,
                               resolution: factor)
        try Task.checkCancellation()
        try autoreleasepool {
            let rendered = Self.filterContext.createCGImage(run.output(CIImage(cgImage: picture)).cropped(to: frame), from: frame,
                                                            format: .RGBA8, colorSpace: space)
            try Task.checkCancellation()
            guard let output = rendered else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(ctm.inverted())
            guard factor < 1 else { return context.draw(output, in: device) }
            context.clip(to: full)
            context.interpolationQuality = .high
            context.draw(output, in: device.applying(shrink.inverted()))
        }
    }
}

struct SVGFilterRun {
    let filter: SVGFilter
    let ctm: CGAffineTransform
    let origin: CGPoint
    let box: CGRect?
    let frame: CGRect
    let region: CGRect
    let resolution: Double

    var scale: (x: Double, y: Double) { filter.scale(ctm, box) }

    func vector(_ dx: Double, _ dy: Double) -> CGPoint { filter.vector(dx, dy, ctm, box) }

    func subregion(_ primitive: SVGFilter.Primitive, _ standard: CGRect) -> CGRect {
        guard primitive.x != nil || primitive.y != nil || primitive.width != nil || primitive.height != nil else { return standard.intersection(frame) }
        var rect = standard.applying(ctm.concatenating(CGAffineTransform(translationX: -origin.x, y: -origin.y)).inverted())
        if filter.primitiveBoundingBox {
            guard let box else { return .null }
            if let x = primitive.x { rect.origin.x = box.minX + x * box.width }
            if let y = primitive.y { rect.origin.y = box.minY + y * box.height }
            if let width = primitive.width { rect.size.width = width * box.width }
            if let height = primitive.height { rect.size.height = height * box.height }
        } else {
            if let x = primitive.x { rect.origin.x = x }
            if let y = primitive.y { rect.origin.y = y }
            if let width = primitive.width { rect.size.width = width }
            if let height = primitive.height { rect.size.height = height }
        }
        guard rect.width > 0, rect.height > 0 else { return .null }
        return rect.applying(ctm).offsetBy(dx: -origin.x, dy: -origin.y).intersection(frame)
    }

    func output(_ source: CIImage) -> CIImage {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        var results: [(image: CIImage, area: CGRect)] = []
        for primitive in filter.primitives {
            func into(_ image: CIImage) -> CIImage {
                guard !primitive.linearRGB, let sRGB else { return image }
                return image.matchedFromWorkingSpace(to: sRGB) ?? image
            }
            let inputs = primitive.inputs.map { input -> (image: CIImage, area: CGRect) in
                switch input {
                case .source: (source, frame)
                case .sourceAlpha: (Self.alpha(source), frame)
                case .none: (CIImage.empty(), frame)
                case .result(let index): results[index]
                }
            }
            let standard = inputs.isEmpty ? frame : inputs.reduce(CGRect.null) { $0.union($1.area) }
            let area = subregion(primitive, standard)
            var image = apply(primitive.operation, inputs.map { into($0.image) }, area, primitive.linearRGB, into)
            if !primitive.linearRGB, let sRGB { image = image.matchedToWorkingSpace(from: sRGB) ?? image }
            results.append((image.cropped(to: area), area))
        }
        return results.last?.image ?? CIImage.empty()
    }

    private func apply(_ operation: SVGFilter.Operation, _ inputs: [CIImage], _ area: CGRect, _ linear: Bool, _ into: (CIImage) -> CIImage)
        -> CIImage {
        let first = inputs.first ?? CIImage.empty()
        let second = inputs.count > 1 ? inputs[1] : CIImage.empty()
        switch operation {
        case .blur(let x, let y, let duplicate):
            return blur(duplicate ? first.clampedToExtent() : first, x * scale.x, y * scale.y)
        case .offset(let dx, let dy):
            let move = vector(dx, dy)
            return first.transformed(by: CGAffineTransform(translationX: move.x, y: move.y))
        case .flood(let color):
            return into(CIImage(color: CIColor(cgColor: SVGRenderer.color(color)))).cropped(to: area)
        case .matrix(let values):
            return Self.matrix(first, values)
        case .composite(let kind):
            switch kind {
            case "in": return first.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: second])
            case "out": return first.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: second])
            case "atop": return first.applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: second])
            case "xor":
                let one = first.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: second])
                let two = second.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: first])
                return one.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: two])
            case "lighter": return first.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: second])
            default: return first.composited(over: second)
            }
        case .arithmetic(let k):
            guard !area.isEmpty, !area.isInfinite else { return CIImage.empty() }
            let clear = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: area)
            let finite = [first, second].map { $0.cropped(to: area).composited(over: clear) }
            return (try? SVGArithmeticKernel.apply(withExtent: area, inputs: finite, arguments: ["k": k.map(Float.init)])) ?? CIImage.empty()
        case .blend(let name):
            guard let name else { return first.composited(over: second) }
            return first.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: second])
        case .merge:
            return inputs.dropFirst().reduce(first) { $1.composited(over: $0) }
        case .shadow(let dx, let dy, let x, let y, let color):
            let tone = linear ? [color.red, color.green, color.blue].map(SVGRenderer.linear) : [color.red, color.green, color.blue]
            let tinted = Self.matrix(first, [0, 0, 0, 0, tone[0], 0, 0, 0, 0, tone[1], 0, 0, 0, 0, tone[2], 0, 0, 0, color.alpha, 0])
            let move = vector(dx, dy)
            let shadow = blur(tinted, x * scale.x, y * scale.y).transformed(by: CGAffineTransform(translationX: move.x, y: move.y))
            return first.composited(over: shadow)
        case .morphology(let dilate, let x, let y):
            let cap = SVGLimits.morphologyPixels * resolution
            let (width, height) = (min(x * scale.x, cap), min(y * scale.y, cap))
            guard width > 0, height > 0 else { return first }
            let (kx, ky) = (max(1, width / Self.directMorphology), max(1, height / Self.directMorphology))
            let small = kx > 1 || ky > 1
                ? first.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 1 / ky, kCIInputAspectRatioKey: ky / kx]) : first
            let shaped = small.applyingFilter(dilate ? "CIMorphologyRectangleMaximum" : "CIMorphologyRectangleMinimum", parameters: [
                "inputWidth": 2 * (width / kx).rounded() + 1, "inputHeight": 2 * (height / ky).rounded() + 1,
            ])
            return kx > 1 || ky > 1 ? shaped.transformed(by: CGAffineTransform(scaleX: kx, y: ky)) : shaped
        }
    }

    static let directBlur = 150.0
    static let directMorphology = 100.0

    private func blur(_ image: CIImage, _ x: Double, _ y: Double) -> CIImage {
        let cap = SVGLimits.blurPixels * resolution
        let (x, y) = (min(max(x, 0), cap), min(max(y, 0), cap))
        guard abs(x - y) <= 0.01 * max(x, y) else { return line(line(image, x, horizontal: true), y, horizontal: false) }
        let sigma = (x + y) / 2
        let k = max(1, sigma / Self.directBlur)
        var image = k > 1 ? image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 1 / k, kCIInputAspectRatioKey: 1]) : image
        if sigma > 0 { image = image.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma / k]) }
        return k > 1 ? image.transformed(by: CGAffineTransform(scaleX: k, y: k)) : image
    }

    private func line(_ image: CIImage, _ sigma: Double, horizontal: Bool, bounds: CGRect? = nil) -> CIImage {
        guard sigma > 0, !image.extent.isEmpty else { return image }
        let bounds = bounds ?? frame
        let k = max(1, sigma / Self.directBlur)
        guard k == 1 else {
            let (x, y) = horizontal ? (1 / k, 1.0) : (1.0, 1 / k)
            let small = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: y, kCIInputAspectRatioKey: x / y])
            let blurred = line(small, sigma / k, horizontal: horizontal, bounds: bounds.applying(CGAffineTransform(scaleX: x, y: y)))
            return blurred.transformed(by: CGAffineTransform(scaleX: 1 / x, y: 1 / y))
        }
        let pad = CGFloat(SVGLineBlurKernel.pad(sigma))
        let extent = image.extent.isInfinite ? bounds : image.extent.insetBy(dx: horizontal ? -pad : 0, dy: horizontal ? 0 : -pad)
        let arguments: [String: Any] = ["sigma": sigma, "horizontal": horizontal]
        guard let blurred = try? SVGLineBlurKernel.apply(withExtent: extent.integral, inputs: [image], arguments: arguments) else { return CIImage.empty() }
        return image.extent.isInfinite ? blurred.clampedToExtent() : blurred
    }

    static func alpha(_ image: CIImage) -> CIImage {
        matrix(image, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0])
    }

    static func matrix(_ image: CIImage, _ values: [Double]) -> CIImage {
        func row(_ at: Int) -> CIVector {
            CIVector(x: values[at], y: values[at + 1], z: values[at + 2], w: values[at + 3])
        }
        let bias = CIVector(x: values[4], y: values[9], z: values[14], w: values[19])
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row(0), "inputGVector": row(5), "inputBVector": row(10), "inputAVector": row(15), "inputBiasVector": bias,
        ]).applyingFilter("CIColorClamp")
    }
}

final class SVGArithmeticKernel: CIImageProcessorKernel {
    override class var outputFormat: CIFormat { .RGBAf }

    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAf }

    override class func process(with inputs: [CIImageProcessorInput]?, arguments: [String: Any]?, output: CIImageProcessorOutput) throws {
        guard let inputs, inputs.count == 2, var k = arguments?["k"] as? [Float], k.count == 4 else { throw MacLensError.damaged }
        let (width, count) = (Int(output.region.width), vDSP_Length(4 * Int(output.region.width)))
        var (zero, one): (Float, Float) = (0, 1)
        for y in 0..<Int(output.region.height) {
            let (a, b) = (SVGLineBlurKernel.row(inputs[0], output, y), SVGLineBlurKernel.row(inputs[1], output, y))
            let out = output.baseAddress.advanced(by: y * output.bytesPerRow).assumingMemoryBound(to: Float.self)
            vDSP_vmul(a, 1, b, 1, out, 1, count)
            vDSP_vsmul(out, 1, &k[0], out, 1, count)
            vDSP_vsma(a, 1, &k[1], out, 1, out, 1, count)
            vDSP_vsma(b, 1, &k[2], out, 1, out, 1, count)
            vDSP_vsadd(out, 1, &k[3], out, 1, count)
            vDSP_vclip(out, 1, &zero, &one, out, 1, count)
            for channel in 0..<3 { vDSP_vmin(out + channel, 4, out + 3, 4, out + channel, 4, vDSP_Length(width)) }
        }
    }
}

final class SVGLineBlurKernel: CIImageProcessorKernel {
    override class var outputFormat: CIFormat { .RGBAf }

    override class func formatForInput(at input: Int32) -> CIFormat { .RGBAf }

    static func row(_ input: CIImageProcessorInput, _ output: CIImageProcessorOutput, _ y: Int) -> UnsafePointer<Float> {
        let (dx, dy) = (Int(output.region.minX - input.region.minX), Int(input.region.maxY - output.region.maxY))
        return input.baseAddress.advanced(by: (y + dy) * input.bytesPerRow).assumingMemoryBound(to: Float.self) + 4 * dx
    }

    static func box(_ sigma: Double) -> Int { Int((sigma * 3 * (2 * Double.pi).squareRoot() / 4 + 0.5).rounded(.down)) }

    static func pad(_ sigma: Double) -> Int { sigma < 2 ? Int((3 * sigma).rounded(.up)) : 3 * (box(sigma) / 2) }

    override class func roi(forInput input: Int32, arguments: [String: Any]?, outputRect: CGRect) -> CGRect {
        let pad = CGFloat(Self.pad(arguments?["sigma"] as? Double ?? 0))
        return arguments?["horizontal"] as? Bool == true ? outputRect.insetBy(dx: -pad, dy: 0) : outputRect.insetBy(dx: 0, dy: -pad)
    }

    override class func process(with inputs: [CIImageProcessorInput]?, arguments: [String: Any]?, output: CIImageProcessorOutput) throws {
        guard let input = inputs?.first, let sigma = arguments?["sigma"] as? Double, let horizontal = arguments?["horizontal"] as? Bool else {
            throw MacLensError.damaged
        }
        let buffers = Buffers(source: input.baseAddress.assumingMemoryBound(to: Float.self), target: output.baseAddress.assumingMemoryBound(to: Float.self))
        let (inRow, outRow) = (vDSP_Length(input.bytesPerRow / 4), vDSP_Length(output.bytesPerRow / 4))
        let (dx, dy) = (Int(output.region.minX - input.region.minX), Int(input.region.maxY - output.region.maxY))
        let (width, height) = (Int(output.region.width), Int(output.region.height))
        let count = horizontal ? Int(input.region.width) : Int(input.region.height)
        let size = box(sigma)
        let weights = sigma < 2 ? gaussian(sigma) : []
        let passes = !weights.isEmpty ? [] : size % 2 == 1 ? [(size, 0), (size, 0), (size, 0)] : [(size, 0), (size, 1), (size + 1, 0)]
        let margin = size + weights.count + 1
        let lines = horizontal ? height : width
        let stripes = max(1, min(ProcessInfo.processInfo.activeProcessorCount, lines / 64))
        DispatchQueue.concurrentPerform(iterations: stripes) { stripe in
            let (source, target) = (buffers.source, buffers.target)
            var line = [Float](repeating: 0, count: 4 * (count + 2 * margin))
            var spare = line
            for index in stride(from: stripe, to: lines, by: stripes) {
                line.withUnsafeMutableBufferPointer { line in
                    guard let line = line.baseAddress?.advanced(by: 4 * margin) else { return }
                    if horizontal {
                        line.update(from: source + (index + dy) * Int(inRow), count: 4 * count)
                    } else {
                        vDSP_mmov(source + 4 * (index + dx), line, 4, vDSP_Length(count), inRow, 4)
                    }
                }
                if weights.isEmpty {
                    for (length, shift) in passes {
                        mean(line, &spare, margin, count, length, shift)
                        swap(&line, &spare)
                    }
                } else {
                    convolve(line, &spare, margin, count, weights)
                    swap(&line, &spare)
                }
                line.withUnsafeBufferPointer { line in
                    guard let line = line.baseAddress?.advanced(by: 4 * margin) else { return }
                    if horizontal {
                        (target + index * Int(outRow)).update(from: line + 4 * dx, count: 4 * width)
                    } else {
                        vDSP_mmov(line + 4 * dy, target + 4 * index, 4, vDSP_Length(height), 4, outRow)
                    }
                }
            }
        }
    }

    struct Buffers: @unchecked Sendable {
        let source: UnsafePointer<Float>
        let target: UnsafeMutablePointer<Float>
    }

    static func gaussian(_ sigma: Double) -> [Float] {
        let reach = pad(sigma)
        let weights = (-reach...reach).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let total = weights.reduce(0, +)
        return weights.map { Float($0 / total) }
    }

    static func convolve(_ from: [Float], _ to: inout [Float], _ margin: Int, _ count: Int, _ weights: [Float]) {
        let reach = weights.count / 2
        from.withUnsafeBufferPointer { from in
            to.withUnsafeMutableBufferPointer { to in
                guard let from = from.baseAddress, let to = to.baseAddress else { return }
                for channel in 0..<4 {
                    vDSP_conv(from + 4 * (margin - reach) + channel, 4, weights, 1, to + 4 * margin + channel, 4, vDSP_Length(count),
                              vDSP_Length(weights.count))
                }
            }
        }
    }

    static func mean(_ from: [Float], _ to: inout [Float], _ margin: Int, _ count: Int, _ length: Int, _ shift: Int) {
        var scale = 1 / Float(length)
        from.withUnsafeBufferPointer { from in
            to.withUnsafeMutableBufferPointer { to in
                guard let from = from.baseAddress, let to = to.baseAddress else { return }
                for channel in 0..<4 {
                    vDSP_vswsum(from + 4 * (margin + shift - length / 2) + channel, 4, to + 4 * margin + channel, 4, vDSP_Length(count),
                                vDSP_Length(length))
                }
                vDSP_vsmul(to + 4 * margin, 1, &scale, to + 4 * margin, 1, vDSP_Length(4 * count))
            }
        }
    }
}
