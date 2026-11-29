import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface

enum KitAvailability {
    static func dynamicRangeOptions(_ range: ImageDynamicRange) -> [CFString: Any] {
        guard #available(macOS 14, *) else { return [:] }
        return [kCGImageSourceDecodeRequest: range == .high ? kCGImageSourceDecodeToHDR : kCGImageSourceDecodeToSDR]
    }

    static var gainMapTypes: [String] {
        guard #available(macOS 15, *) else { return [kCGImageAuxiliaryDataTypeHDRGainMap as String] }
        return [kCGImageAuxiliaryDataTypeISOGainMap as String, kCGImageAuxiliaryDataTypeHDRGainMap as String]
    }

    static func contentHeadroom(_ image: CGImage) -> Float? {
        guard #available(macOS 15, *) else { return nil }
        return image.contentHeadroom
    }

    static func withContentHeadroom(_ image: CGImage) -> CGImage {
        guard #available(macOS 15, *), image.contentHeadroom == 0 else { return image }
        return CGImageCreateCopyWithContentHeadroom(defaultHeadroom, image) ?? image
    }

    private static let defaultHeadroom: Float = 1000 / 203
}
