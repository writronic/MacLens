import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface

struct SVGImageSource: Sendable {
    var key: Int
    var data: Data?
    var document: SVGDocument?
    var size: CGSize
    var pixels: Double
    var weight = 0
}

struct SVGImage: Sendable {
    var source: SVGImageSource
    var rect: CGRect
    var aspect: SVGAspect
    var pixelated: Bool

    var placement: CGAffineTransform {
        SVGDocument.viewBoxTransform(CGRect(origin: .zero, size: source.size), into: rect, aspect: aspect)
    }
}

extension SVGDocument.Builder {
    mutating func image(_ index: Int, _ attributes: [String: String], _ style: SVGDocument.Style, _ viewport: CGSize) throws -> SVGImage? {
        guard style.visible else { return nil }
        if imageSources[index] == nil { imageSources[index] = .some(try imageSource(attributes)) }
        guard let found = imageSources[index], let source = found else { return nil }
        try spend(source.weight)
        func side(_ key: String, _ reference: Double) -> Double? {
            attributes[key]?.trimmingCharacters(in: .whitespacesAndNewlines) == "auto" ? nil : Self.length(attributes[key], reference)
        }
        var width = side("width", viewport.width)
        var height = side("height", viewport.height)
        switch (width, height) {
        case (nil, nil): (width, height) = (source.size.width, source.size.height)
        case (let given?, nil): height = given * source.size.height / source.size.width
        case (nil, let given?): width = given * source.size.width / source.size.height
        default: break
        }
        guard let width, let height, width > 0, height > 0 else { return nil }
        let rect = CGRect(x: Self.length(attributes["x"], viewport.width) ?? 0, y: Self.length(attributes["y"], viewport.height) ?? 0,
                          width: width, height: height)
        let aspect = attributes["preserveAspectRatio"].flatMap(SVGValues.aspect) ?? .standard
        return SVGImage(source: source, rect: rect, aspect: aspect, pixelated: style.pixelated)
    }

    private mutating func imageSource(_ attributes: [String: String]) throws -> SVGImageSource? {
        guard let link = attributes["href"] ?? attributes["xlink:href"], let (mime, data) = Self.payload(link) else { return nil }
        images += 1
        if mime == "image/svg+xml" {
            guard imageDepth < SVGLimits.imageDepth, let (document, weight) = try nested(data) else { return nil }
            return SVGImageSource(key: images, data: nil, document: document, size: document.size, pixels: 0, weight: weight)
        }
        guard let reader = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(reader) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(reader, 0, nil) as? [CFString: Any],
              let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              pixelWidth >= 1, pixelHeight >= 1, pixelWidth * pixelHeight <= SVGLimits.imagePixels else { return nil }
        let turned = ((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
        let size = turned ? CGSize(width: pixelHeight, height: pixelWidth) : CGSize(width: pixelWidth, height: pixelHeight)
        return SVGImageSource(key: images, data: data, document: nil, size: size, pixels: pixelWidth * pixelHeight)
    }

    private mutating func nested(_ data: Data) throws -> (SVGDocument, Int)? {
        let markup: SVGMarkup
        let size: CGSize
        do {
            markup = try SVGMarkup(data)
            size = try SVGDocument.size(markup.elements[0].attributes)
        } catch MacLensError.damaged {
            return nil
        }
        var builder = try SVGDocument.Builder(elements: markup.elements, size: size, languages: languages)
        builder.imageDepth = imageDepth + 1
        builder.images = images
        builder.budget = budget
        builder.characters = characters
        builder.extra = references.expanded + extra
        try builder.spend(0)
        let nodes = try builder.build()
        (images, budget, characters) = (builder.images, builder.budget, builder.characters)
        let weight = builder.references.expanded + builder.extra - references.expanded - extra
        return (SVGDocument(size: size, nodes: nodes, outlines: builder.outlines), weight)
    }

    static func payload(_ link: String) -> (mime: String, data: Data)? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count > 5, text.prefix(5).lowercased() == "data:", let comma = text.firstIndex(of: ",") else { return nil }
        let header = text[text.index(text.startIndex, offsetBy: 5)..<comma].lowercased().split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var body = Array(text[text.index(after: comma)...].utf8)
        if body.contains(UInt8(ascii: "%")) { body = percentDecoded(body) }
        let data = header.dropFirst().contains("base64") ? Data(base64Encoded: Data(body), options: .ignoreUnknownCharacters) : Data(body)
        guard let data, !data.isEmpty else { return nil }
        return (header.first ?? "", data)
    }

    static func percentDecoded(_ bytes: [UInt8]) -> [UInt8] {
        func hex(_ byte: UInt8) -> UInt8? {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
            default: nil
            }
        }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count, let high = hex(bytes[index + 1]), let low = hex(bytes[index + 2]) {
                result.append(high << 4 | low)
                index += 3
            } else {
                result.append(bytes[index])
                index += 1
            }
        }
        return result
    }
}

final class SVGPictures {
    var sides: [Int: Int] = [:]
    private var decoded: [Int: CGImage] = [:]

    func picture(_ source: SVGImageSource) -> CGImage? {
        if let found = decoded[source.key] { return found }
        guard let side = sides[source.key], let data = source.data,
              let reader = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(reader, 0, options as CFDictionary) else { return nil }
        decoded[source.key] = picture
        return picture
    }
}

extension SVGRenderer {
    mutating func draw(_ image: SVGImage) throws {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: image.rect)
        context.concatenate(image.placement)
        let frame = CGRect(origin: .zero, size: image.source.size)
        if let document = image.source.document {
            context.clip(to: frame)
            var inner = SVGRenderer(context: context, limit: limit)
            inner.outlines = document.outlines.map { Self.path($0) }
            inner.pictures = pictures
            inner.base = base
            inner.drawing = drawing
            inner.alpha = alpha
            try inner.draw(document.nodes)
            let visited = drawing.visited
            drawing = inner.drawing
            drawing.visited = visited
            return
        }
        guard let picture = pictures.picture(image.source) else { return }
        context.interpolationQuality = image.pixelated ? .none : .high
        context.translateBy(x: 0, y: frame.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(picture, in: frame)
    }
}
