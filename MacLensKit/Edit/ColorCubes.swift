import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import MacLensInterface
import os

struct CubeKey: Equatable, Sendable {
    var shadows = ColorBalance()
    var midtones = ColorBalance()
    var highlights = ColorBalance()
    var solarize = 0.0
}

struct CubeCache: Sendable {
    var key = CubeKey()
    var table = Data()
    var built = 0
}

enum ColorCubes {
    static let dimension = 32

    static func mapped(_ red: Float, _ green: Float, _ blue: Float, _ key: CubeKey) -> SIMD3<Float> {
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        let shadow = max(0, 1 - 2 * luminance), highlight = max(0, 2 * luminance - 1)
        var color = SIMD3(red, green, blue)
        for (weight, balance) in zip([shadow, 1 - shadow - highlight, highlight], [key.shadows, key.midtones, key.highlights]) {
            color += weight * 0.002 * SIMD3(Float(balance.cyanRed), Float(balance.magentaGreen), Float(balance.yellowBlue))
        }
        color = color.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
        let threshold = Float(1 - key.solarize / 200)
        for channel in 0 ..< 3 where color[channel] > threshold {
            color[channel] = threshold * (1 - color[channel]) / (1 - threshold)
        }
        return color
    }

    static func table(_ key: CubeKey) -> Data {
        let last = Float(dimension - 1)
        var values: [Float] = []
        values.reserveCapacity(dimension * dimension * dimension * 4)
        for blue in 0 ..< dimension {
            for green in 0 ..< dimension {
                for red in 0 ..< dimension {
                    let color = mapped(Float(red) / last, Float(green) / last, Float(blue) / last, key)
                    values += [color.x, color.y, color.z, 1]
                }
            }
        }
        return values.withUnsafeBytes { Data($0) }
    }

    static func applied(_ image: CIImage, _ key: CubeKey, cache: OSAllocatedUnfairLock<CubeCache>) -> CIImage? {
        guard key != CubeKey() else { return image }
        let data = cache.withLock { state in
            if state.table.isEmpty || state.key != key {
                state.key = key
                state.table = table(key)
                state.built += 1
            }
            return state.table
        }
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(dimension)
        filter.cubeData = data
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return filter.outputImage
    }
}
