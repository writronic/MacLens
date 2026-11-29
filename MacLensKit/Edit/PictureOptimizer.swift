import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface
import UniformTypeIdentifiers

enum PictureOptimizer {
    struct Unchanged: Error {}

    static let filters: [Int32] = {
        let each = [IMAGEIO_PNG_FILTER_NONE, IMAGEIO_PNG_FILTER_SUB, IMAGEIO_PNG_FILTER_UP, IMAGEIO_PNG_FILTER_AVG, IMAGEIO_PNG_FILTER_PAETH]
        return each + [each.reduce(0, |)]
    }()

    static func smaller(_ url: URL) throws -> Data? {
        try ImageLoader.check(url)
        let bytes = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), let type = CGImageSourceGetType(source) as String? else {
            throw MacLensError.cannotSave
        }
        let count = CGImageSourceGetCount(source)
        let candidates: [Data]
        switch type {
        case UTType.png.identifier where count == 1:
            candidates = try filters.map { try encoded(source, type, count, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: $0]]) }
        case UTType.png.identifier where count > 1:
            throw MacLensError.unsupportedFormat
        case UTType.gif.identifier where count > 0:
            candidates = [try encoded(source, type, count, [:])]
        case UTType.jpeg.identifier:
            guard ImageRoute.isWhole(bytes, type: type) else { throw MacLensError.cannotSave }
            guard ImageRoute.jpegEnd(bytes) == bytes.count else { return nil }
            candidates = try JPEGTransform.optimized(bytes)
        default:
            return nil
        }
        return candidates.filter { $0.count < bytes.count }.sorted { $0.count < $1.count }.first { samePixels(source, $0, count) }
    }

    static func encoded(_ source: CGImageSource, _ type: String, _ count: Int, _ options: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, count, nil) else { throw MacLensError.cannotSave }
        let container = PictureWriter.container(source)
        if !container.isEmpty { CGImageDestinationSetProperties(destination, container as CFDictionary) }
        for index in 0 ..< count { CGImageDestinationAddImageFromSource(destination, source, index, options as CFDictionary) }
        guard CGImageDestinationFinalize(destination) else { throw MacLensError.cannotSave }
        return data as Data
    }

    static func samePixels(_ source: CGImageSource, _ data: Data, _ count: Int) -> Bool {
        guard let written = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(written) == count else { return false }
        return (0 ..< count).allSatisfy { index in
            guard let old = CGImageSourceCreateImageAtIndex(source, index, nil), let new = CGImageSourceCreateImageAtIndex(written, index, nil) else { return false }
            return old.width == new.width && old.height == new.height && old.bitsPerPixel == new.bitsPerPixel && old.bytesPerRow == new.bytesPerRow
                && old.bitmapInfo == new.bitmapInfo && old.dataProvider?.data as Data? == new.dataProvider?.data as Data?
        }
    }
}
