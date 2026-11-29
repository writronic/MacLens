import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface

enum HighDynamicRange {
    static func decode(
        _ request: ImageRequest, _ source: CGImageSource, _ index: Int, _ properties: [CFString: Any],
        size: CGSize, target: (width: Int, height: Int)?
    ) throws -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let isFloat = properties[kCGImagePropertyIsFloat] as? Bool == true
        let fullSide = Int(max(size.width, size.height))
        let side = target.map { max($0.width, $0.height) }
        let pixels = target.map { $0.width * $0.height } ?? Int(size.width * size.height)
        switch request.dynamicRange {
        case .high:
            guard isFloat || isHighRange(source, index) else { return nil }
            guard pixels <= RasterPicture.maxPixels else { throw MacLensError.tooLarge }
            let upright = properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1
            let image = try picture(source, index, longSide: side ?? (upright ? nil : fullSide), KitAvailability.dynamicRangeOptions(.high))
            return KitAvailability.withContentHeadroom(image)
        case .standard:
            guard isFloat else { return nil }
            guard pixels <= RasterPicture.maxPixels else { throw MacLensError.tooLarge }
            let options = KitAvailability.dynamicRangeOptions(.standard)
            let image = try picture(source, index, longSide: side ?? fullSide, options)
            let opaque = CGImageSourceCreateImageAtIndex(source, index, nil).map(ImageRoute.isOpaque) ?? false
            if options.isEmpty { return try toneMapped(image, into: request.colorSpace, opaque: opaque) }
            return try ImageRoute.render(image, uprightWidth: image.width, uprightHeight: image.height, orientation: 1, into: request.colorSpace, opaque: opaque)
        }
    }

    private static func isHighRange(_ source: CGImageSource, _ index: Int) -> Bool {
        let contents = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[kCGImagePropertyFileContentsDictionary] as? [CFString: Any]
        let images = contents?[kCGImagePropertyImages] as? [[CFString: Any]] ?? []
        guard let image = images.first(where: { $0[kCGImagePropertyImageIndex] as? Int == index }) else { return false }
        let auxiliary = image[kCGImagePropertyAuxiliaryData] as? [[CFString: Any]] ?? []
        if auxiliary.contains(where: { KitAvailability.gainMapTypes.contains($0[kCGImagePropertyAuxiliaryDataType] as? String ?? "") }) { return true }
        guard let name = image[kCGImagePropertyNamedColorSpace] as? String, let space = CGColorSpace(name: name as CFString) else { return false }
        return CGColorSpaceUsesITUR_2100TF(space)
    }

    private static func picture(_ source: CGImageSource, _ index: Int, longSide: Int?, _ options: [CFString: Any]) throws -> CGImage {
        let image = if let longSide {
            CGImageSourceCreateThumbnailAtIndex(source, index, options.merging([
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longSide,
                kCGImageSourceShouldCacheImmediately: true,
            ]) { $1 } as CFDictionary)
        } else {
            CGImageSourceCreateImageAtIndex(source, index, options.merging([kCGImageSourceShouldCacheImmediately: true]) { $1 } as CFDictionary)
        }
        guard let image else { throw MacLensError.damaged }
        return image
    }

    static func toneMapped(_ image: CGImage, into space: CGColorSpace?, opaque: Bool) throws -> CGImage {
        let width = image.width
        let height = image.height
        try RasterPicture.checked(width: width, height: height)
        guard let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { throw MacLensError.cannotOpen }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        var pixels = [Float](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 32, bytesPerRow: width * 16, space: linear, bitmapInfo: info
            ) else { throw MacLensError.tooLarge }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var white: Float = 1
        for pixel in stride(from: 0, to: pixels.count, by: 4) where pixels[pixel + 3] > 0 {
            white = max(white, pixels[pixel] / pixels[pixel + 3], pixels[pixel + 1] / pixels[pixel + 3], pixels[pixel + 2] / pixels[pixel + 3])
        }
        if white > 1 {
            let whiteSquared = white * white
            for pixel in stride(from: 0, to: pixels.count, by: 4) where pixels[pixel + 3] > 0 {
                let alpha = pixels[pixel + 3]
                for channel in pixel..<pixel + 3 {
                    let value = max(0, pixels[channel] / alpha)
                    pixels[channel] = alpha * value * (1 + value / whiteSquared) / (1 + value)
                }
            }
        }
        guard let provider = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData),
              let mapped = CGImage(
                  width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16, space: linear,
                  bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { throw MacLensError.damaged }
        return try ImageRoute.render(mapped, uprightWidth: width, uprightHeight: height, orientation: 1, into: space ?? CGColorSpace(name: CGColorSpace.sRGB), opaque: opaque)
    }
}
