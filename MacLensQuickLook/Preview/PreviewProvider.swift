import CoreGraphics
import Foundation
import MacLensKit
import QuickLookUI

final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let (image, size) = try await QuickLookRender.preview(request.fileURL)
        return QLPreviewReply(contextSize: size, isBitmap: true) { context, _ in
            context.draw(image, in: CGRect(origin: .zero, size: size))
        }
    }
}
