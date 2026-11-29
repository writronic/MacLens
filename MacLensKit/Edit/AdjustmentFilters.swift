import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import MacLensInterface
import os

enum AdjustmentFilters {
    static func clamped(_ given: Adjustments) -> Adjustments {
        var kept = Adjustments()
        kept.hue = value(given.hue, -180 ... 180, kept.hue)
        kept.saturation = value(given.saturation, -100 ... 100, kept.saturation)
        kept.temperature = value(given.temperature, -100 ... 100, kept.temperature)
        kept.tint = value(given.tint, -100 ... 100, kept.tint)
        kept.vibrance = value(given.vibrance, -100 ... 100, kept.vibrance)
        kept.brightness = value(given.brightness, -100 ... 100, kept.brightness)
        kept.contrast = value(given.contrast, -100 ... 100, kept.contrast)
        kept.exposure = value(given.exposure, -2 ... 2, kept.exposure)
        kept.highlights = value(given.highlights, -100 ... 100, kept.highlights)
        kept.shadows = value(given.shadows, -100 ... 100, kept.shadows)
        kept.blacks = value(given.blacks, -50 ... 50, kept.blacks)
        kept.whites = value(given.whites, -50 ... 50, kept.whites)
        kept.gamma = value(given.gamma, 0.3 ... 3, kept.gamma)
        kept.dehaze = value(given.dehaze, 0 ... 100, kept.dehaze)
        kept.clarity = value(given.clarity, 0 ... 100, kept.clarity)
        kept.grain = value(given.grain, 0 ... 100, kept.grain)
        kept.sharpen = value(given.sharpen, 0 ... 100, kept.sharpen)
        kept.vignette = value(given.vignette, 0 ... 100, kept.vignette)
        kept.blur = value(given.blur, 0 ... 30, kept.blur)
        kept.sketch = value(given.sketch, 0 ... 6, kept.sketch)
        kept.posterize = value(given.posterize, 0 ... 32, kept.posterize)
        kept.solarize = value(given.solarize, 0 ... 100, kept.solarize)
        kept.shadowBalance = balance(given.shadowBalance)
        kept.midtoneBalance = balance(given.midtoneBalance)
        kept.highlightBalance = balance(given.highlightBalance)
        kept.blackAndWhite = given.blackAndWhite
        kept.negative = given.negative
        kept.oldMovie = given.oldMovie
        return kept
    }

    static func value(_ given: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        given.isFinite ? min(max(given, range.lowerBound), range.upperBound) : fallback
    }

    static func balance(_ given: ColorBalance) -> ColorBalance {
        var kept = ColorBalance()
        kept.cyanRed = value(given.cyanRed, -100 ... 100, 0)
        kept.magentaGreen = value(given.magentaGreen, -100 ... 100, 0)
        kept.yellowBlue = value(given.yellowBlue, -100 ... 100, 0)
        return kept
    }

    static func applied(_ input: CIImage, _ adjustments: Adjustments, cubes: OSAllocatedUnfairLock<CubeCache>) throws -> CIImage {
        let given = clamped(adjustments)
        guard given != Adjustments() else { return input }
        let extent = input.extent
        let unit = Double(max(extent.width, extent.height)) / 1000
        var image = input
        func step(_ needed: Bool, _ filter: (CIImage) -> CIImage?) throws {
            guard needed else { return }
            guard let output = filter(image) else { throw MacLensError.cannotEdit }
            image = output
        }
        try step(given.exposure != 0) { image in
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = image
            filter.ev = Float(given.exposure)
            return filter.outputImage
        }
        try step(given.brightness != 0 || given.contrast != 0) { image in
            perceptual(image) { controls($0, brightness: given.brightness / 200, contrast: pow(4, given.contrast / 100)) }
        }
        try step(given.gamma != 1) { image in
            perceptual(image) { image in
                let filter = CIFilter.gammaAdjust()
                filter.inputImage = image
                filter.power = Float(1 / given.gamma)
                return filter.outputImage
            }
        }
        try step(given.shadows != 0 || given.highlights < 0) { image in
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            filter.highlightAmount = Float(1 + min(0, given.highlights) / 100)
            filter.shadowAmount = Float(given.shadows / 100)
            return filter.outputImage
        }
        try step(given.highlights > 0) { image in
            let lift = given.highlights / 100
            return curve(image, [0, 0.25, 0.5 + 0.05 * lift, 0.75 + 0.1 * lift, 1])
        }
        try step(given.blacks != 0 || given.whites != 0) { image in
            let blacks = given.blacks / 100, whites = given.whites / 100
            return curve(image, [0.5 * blacks, 0.25 + 0.25 * blacks, 0.5, 0.75 + 0.25 * whites, 1 + 0.5 * whites])
        }
        try step(given.hue != 0) { image in
            let filter = CIFilter.hueAdjust()
            filter.inputImage = image
            filter.angle = Float(given.hue * .pi / 180)
            return filter.outputImage
        }
        try step(given.saturation != 0) { controls($0, saturation: 1 + given.saturation / 100) }
        try step(given.temperature != 0 || given.tint != 0) { image in
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 6500, y: 0)
            filter.targetNeutral = CIVector(x: 6500 - 30 * given.temperature, y: -given.tint)
            return filter.outputImage
        }
        try step(given.vibrance != 0) { image in
            let filter = CIFilter.vibrance()
            filter.inputImage = image
            filter.amount = Float(given.vibrance / 100)
            return filter.outputImage
        }
        try step(given.dehaze != 0) { image in
            let haze = given.dehaze / 100
            let cleared = curve(image, [0, 0.25, 0.5, 0.75, 1].map { $0 - 0.1 * haze * (1 - $0) }).flatMap { image in
                perceptual(image) { controls($0, contrast: 1 + 0.2 * haze, saturation: 1 + 0.3 * haze) }
            }
            return cleared.flatMap { unsharp($0, radius: 50 * unit, intensity: 0.3 * haze) }
        }
        try step(given.clarity != 0) { unsharp($0, radius: 30 * unit, intensity: 0.5 * given.clarity / 100) }
        try step(given.grain != 0) { grained($0, given.grain / 100, unit: unit) }
        try step(given.negative) { image in perceptual(image) { image in
            let filter = CIFilter.colorInvert()
            filter.inputImage = image
            return filter.outputImage
        } }
        try step(given.blackAndWhite) { image in
            let filter = CIFilter.photoEffectMono()
            filter.inputImage = image
            return filter.outputImage
        }
        try step(given.oldMovie) { image in
            let filter = CIFilter.sepiaTone()
            filter.inputImage = image
            filter.intensity = 1
            return filter.outputImage.flatMap { grained($0, 0.4, unit: unit) }
        }
        try step(given.blur != 0) { image in
            local(image) { image in
                let filter = CIFilter.gaussianBlur()
                filter.inputImage = image
                filter.radius = Float(given.blur * unit)
                return filter.outputImage
            }
        }
        try step(given.sharpen != 0) { image in
            perceptual(image) { image in
                local(image) { image in
                    let filter = CIFilter.sharpenLuminance()
                    filter.inputImage = image
                    filter.sharpness = Float(given.sharpen / 100)
                    filter.radius = Float(1.69 * unit)
                    return filter.outputImage
                }
            }
        }
        try step(given.vignette != 0) { image in
            let filter = CIFilter.vignette()
            filter.inputImage = image
            filter.intensity = Float(given.vignette / 100 * 1.5)
            filter.radius = 1
            return filter.outputImage
        }
        try step(given.sketch != 0) { image in
            keepingAlpha(local(image) { image in
                let filter = CIFilter.lineOverlay()
                filter.inputImage = image
                filter.edgeIntensity = Float(given.sketch)
                return filter.outputImage?.composited(over: CIImage(color: .white))
            }, of: image)
        }
        try step(given.posterize != 0) { image in
            perceptual(image) { image in
                let filter = CIFilter.colorPosterize()
                filter.inputImage = image
                filter.levels = Float(max(2, given.posterize.rounded()))
                return filter.outputImage
            }
        }
        let key = CubeKey(shadows: given.shadowBalance, midtones: given.midtoneBalance, highlights: given.highlightBalance, solarize: given.solarize)
        try step(key != CubeKey()) { ColorCubes.applied($0, key, cache: cubes) }
        return image.cropped(to: extent)
    }

    static func perceptual(_ image: CIImage, _ filter: (CIImage) -> CIImage?) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.extendedSRGB), let encoded = image.matchedFromWorkingSpace(to: space) else { return nil }
        return filter(encoded)?.matchedToWorkingSpace(from: space)
    }

    static func local(_ image: CIImage, _ filter: (CIImage) -> CIImage?) -> CIImage? {
        filter(image.clampedToExtent())?.cropped(to: image.extent)
    }

    static func controls(_ image: CIImage, brightness: Double = 0, contrast: Double = 1, saturation: Double = 1) -> CIImage? {
        let filter = CIFilter.colorControls()
        filter.inputImage = image
        filter.brightness = Float(brightness)
        filter.contrast = Float(contrast)
        filter.saturation = Float(saturation)
        return filter.outputImage
    }

    static func curve(_ image: CIImage, _ heights: [Double]) -> CIImage? {
        let filter = CIFilter.toneCurve()
        filter.inputImage = image
        filter.point0 = CGPoint(x: 0, y: heights[0])
        filter.point1 = CGPoint(x: 0.25, y: heights[1])
        filter.point2 = CGPoint(x: 0.5, y: heights[2])
        filter.point3 = CGPoint(x: 0.75, y: heights[3])
        filter.point4 = CGPoint(x: 1, y: heights[4])
        return filter.outputImage
    }

    static func unsharp(_ image: CIImage, radius: Double, intensity: Double) -> CIImage? {
        perceptual(image) { image in
            local(image) { image in
                let filter = CIFilter.unsharpMask()
                filter.inputImage = image
                filter.radius = Float(radius)
                filter.intensity = Float(intensity)
                return filter.outputImage
            }
        }
    }

    static func grained(_ image: CIImage, _ amount: Double, unit: Double) -> CIImage? {
        let spread = CGFloat(amount / 2)
        let grey = CIVector(x: spread, y: 0, z: 0, w: 0)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = CIFilter.randomGenerator().outputImage?.transformed(by: CGAffineTransform(scaleX: unit, y: unit))
        matrix.rVector = grey
        matrix.gVector = grey
        matrix.bVector = grey
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        matrix.biasVector = CIVector(x: 0.5 - spread / 2, y: 0.5 - spread / 2, z: 0.5 - spread / 2, w: 1)
        let blend = CIFilter.softLightBlendMode()
        blend.inputImage = matrix.outputImage?.cropped(to: image.extent)
        blend.backgroundImage = image
        return keepingAlpha(blend.outputImage, of: image)
    }

    static func keepingAlpha(_ result: CIImage?, of image: CIImage) -> CIImage? {
        let filter = CIFilter.sourceInCompositing()
        filter.inputImage = result
        filter.backgroundImage = image
        return filter.outputImage
    }
}
