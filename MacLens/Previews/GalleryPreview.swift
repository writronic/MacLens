import CoreGraphics
import Foundation
import MacLensInterface

nonisolated struct PreviewThumbnailLoader: ThumbnailLoading {
    func facts(of url: URL) async throws -> FileFacts {
        FileFacts(pixelSize: CGSize(width: 1500, height: 1000), byteCount: 2_400_000, modified: Date(timeIntervalSince1970: 1_762_128_000), tagColors: [])
    }

    func thumbnail(of url: URL, fitting box: CGSize, filling: Bool) async throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: max(1, Int(box.width)), height: max(1, Int(box.height)), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { throw MacLensError.cannotOpen }
        context.setFillColor(red: 0.43, green: 0.66, blue: 0.86, alpha: 1)
        context.fill(CGRect(origin: .zero, size: box))
        guard let image = context.makeImage() else { throw MacLensError.cannotOpen }
        return image
    }
}
