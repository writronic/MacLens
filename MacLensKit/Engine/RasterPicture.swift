import CoreGraphics
import Foundation
import MacLensInterface

enum RasterPicture {
    static let maxPixels = 400_000_000

    static func image(_ pixels: Data, width: Int, height: Int, space: CGColorSpace, alpha: CGImageAlphaInfo) throws -> CGImage {
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue), provider: provider, decode: nil,
                  shouldInterpolate: false, intent: .defaultIntent
              ) else { throw MacLensError.damaged }
        return image
    }

    static func checked(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw MacLensError.damaged }
        guard width <= maxPixels, height <= maxPixels, width * height <= maxPixels else { throw MacLensError.tooLarge }
    }

    static func workSize(width: Int, height: Int, fitting: CGSize?) throws -> (width: Int, height: Int) {
        do {
            try checked(width: width, height: height)
            return (width, height)
        } catch MacLensError.tooLarge {
            guard let fitting else { throw MacLensError.tooLarge }
            let scale = min(1, fitting.width / CGFloat(width), fitting.height / CGFloat(height))
            guard scale > 0 else { throw MacLensError.tooLarge }
            let size = (
                width: max(1, Int((CGFloat(width) * scale).rounded())),
                height: max(1, Int((CGFloat(height) * scale).rounded()))
            )
            try checked(width: size.width, height: size.height)
            return size
        }
    }

    static func sRGB(width: Int, height: Int, alpha: CGImageAlphaInfo = ImageRoute.alphaInfo, _ fill: (UnsafeMutableRawBufferPointer) throws -> Void) throws -> CGImage {
        try checked(width: width, height: height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw MacLensError.cannotOpen }
        var output = Data(count: width * height * 4)
        try output.withUnsafeMutableBytes { try fill($0) }
        return try image(output, width: width, height: height, space: space, alpha: alpha)
    }

    static func indexed(_ indices: [UInt8], width: Int, height: Int, stride: Int, palette: [UInt8]) throws -> CGImage {
        try sRGB(width: width, height: height) { out in
            for row in 0..<height {
                try Task.checkCancellation()
                for column in 0..<width {
                    let index = Int(indices[row * stride + column]) * 3
                    let offset = (row * width + column) * 4
                    if index + 2 < palette.count {
                        out[offset] = palette[index]
                        out[offset + 1] = palette[index + 1]
                        out[offset + 2] = palette[index + 2]
                    }
                    out[offset + 3] = 255
                }
            }
        }
    }
}
