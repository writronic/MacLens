import CoreGraphics
import Foundation
import MacLensInterface

public enum QuickLookRender {
    public static let previewBox = CGSize(width: 4096, height: 4096)

    @concurrent
    public static func image(_ url: URL, box: CGSize) async throws -> DecodedImage {
        try ImageLoader.decodeNative(ImageRequest(url: url, fitting: box))
    }

    public static func preview(_ url: URL) async throws -> (image: CGImage, size: CGSize) {
        let decoded = try await image(url, box: previewBox)
        return (decoded.image, previewContextSize(decoded.image))
    }

    public static func thumbnail(_ url: URL, maximumSize: CGSize, scale: CGFloat) async throws -> (image: CGImage, size: CGSize) {
        let decoded = try await image(url, box: thumbnailBox(maximumSize: maximumSize, scale: scale))
        return (decoded.image, thumbnailContextSize(decoded.image, maximumSize: maximumSize))
    }

    public static func thumbnailBox(maximumSize: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: maximumSize.width * scale, height: maximumSize.height * scale)
    }

    public static func thumbnailContextSize(_ image: CGImage, maximumSize: CGSize) -> CGSize {
        let fit = min(maximumSize.width / CGFloat(image.width), maximumSize.height / CGFloat(image.height))
        let side = { (length: Int, limit: CGFloat) in min(limit, max(1, (CGFloat(length) * fit).rounded())) }
        return CGSize(width: side(image.width, maximumSize.width), height: side(image.height, maximumSize.height))
    }

    public static func previewContextSize(_ image: CGImage) -> CGSize {
        CGSize(width: image.width, height: image.height)
    }
}
