import CoreGraphics
import Foundation
import MacLensKit
import QuickLookThumbnailing

final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let url = request.fileURL
        let maximum = request.maximumSize
        let scale = request.scale
        nonisolated(unsafe) let handler = handler
        Task {
            do {
                let (image, size) = try await QuickLookRender.thumbnail(url, maximumSize: maximum, scale: scale)
                handler(QLThumbnailReply(contextSize: size) { context in
                    context.draw(image, in: CGRect(origin: .zero, size: size))
                    return true
                }, nil)
            } catch {
                handler(nil, error)
            }
        }
    }
}
