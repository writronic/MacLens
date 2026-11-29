import CoreGraphics

nonisolated enum GrayPicture {
    @concurrent static func made(from picture: CGImage) async -> CGImage? {
        copy(of: picture)
    }

    static func copy(of picture: CGImage) -> CGImage? {
        let rect = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let context = CGContext(
                  data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.draw(picture, in: rect)
        return context.makeImage()
    }
}
