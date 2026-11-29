import CoreGraphics
import MacLensInterface

nonisolated enum TiledPicture {
    @concurrent static func draw(_ picture: CGImage, width: Int, height: Int) async throws -> CGImage {
        guard let space = picture.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { throw MacLensError.cannotSave }
        context.interpolationQuality = .none
        let tile = CGSize(width: picture.width, height: picture.height)
        for row in 0..<Int((CGFloat(height) / tile.height).rounded(.up)) {
            for column in 0..<Int((CGFloat(width) / tile.width).rounded(.up)) {
                let origin = CGPoint(x: CGFloat(column) * tile.width, y: CGFloat(height) - CGFloat(row + 1) * tile.height)
                context.draw(picture, in: CGRect(origin: origin, size: tile))
            }
        }
        guard let tiled = context.makeImage() else { throw MacLensError.cannotSave }
        return tiled
    }
}
