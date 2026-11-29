import CoreGraphics

nonisolated enum OrientedImage {
    static func render(_ image: CGImage, _ orientation: Orientation) -> CGImage? {
        guard orientation != Orientation() else { return image }
        let (width, height) = (image.width, image.height)
        let (outWidth, outHeight) = orientation.swapsSides ? (height, width) : (width, height)
        guard let space = image.colorSpace.flatMap({ $0.model == .rgb ? $0 : nil }) ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        var down = CGAffineTransform.identity
        var (w, h) = (CGFloat(width), CGFloat(height))
        for _ in 0..<orientation.turns {
            down = down.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0))
            (w, h) = (h, w)
        }
        if orientation.flipped { down = down.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)) }
        let upIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
        let upOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(outHeight))
        context.interpolationQuality = .none
        context.concatenate(upIn.concatenating(down).concatenating(upOut))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
