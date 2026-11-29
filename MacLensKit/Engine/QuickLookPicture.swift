import CoreGraphics
import Foundation
import MacLensInterface
import QuickLookThumbnailing

enum QuickLookPicture {
    static let previewSide = 256
    static let fullSide = 4096

    @concurrent
    static func image(_ url: URL, box: CGSize) async throws -> CGImage {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: box, scale: 1, representationTypes: .thumbnail)
        let representation: QLThumbnailRepresentation
        do {
            representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MacLensError.unsupportedFormat
        }
        guard representation.type == .thumbnail else { throw MacLensError.unsupportedFormat }
        return representation.cgImage
    }

    static func pixelSize(of image: CGImage) -> CGSize {
        let scale = CGFloat(fullSide) / CGFloat(max(image.width, image.height))
        return CGSize(width: max(1, (CGFloat(image.width) * scale).rounded()), height: max(1, (CGFloat(image.height) * scale).rounded()))
    }
}
