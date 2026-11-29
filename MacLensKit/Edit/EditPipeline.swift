import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import MacLensInterface
import os

enum EditPipeline {
    static let shapes: [(mirrored: Bool, turns: Int)] = [(false, 0), (true, 0), (false, 2), (true, 2), (true, 3), (false, 1), (true, 1), (false, 3)]

    static func orientation(_ start: Int, turns: Int, flipped: Bool) -> Int32 {
        let shape = shapes[(1 ... 8).contains(start) ? start - 1 : 0]
        let total = shape.turns + turns
        let mirrored = shape.mirrored != flipped
        let rotation = ((flipped ? -total : total) % 4 + 4) % 4
        return Int32((shapes.firstIndex { $0.mirrored == mirrored && $0.turns == rotation } ?? 0) + 1)
    }

    static func edited(
        _ picture: CGImage, orientation start: Int32 = 1, edit: PictureEdit, scale: CGSize = CGSize(width: 1, height: 1),
        cubes: OSAllocatedUnfairLock<CubeCache> = OSAllocatedUnfairLock(initialState: CubeCache()), context: () -> CIContext
    ) throws -> CGImage {
        var drawn = edit
        drawn.reencodes = false
        drawn.onlyPage = nil
        drawn.editedPage = nil
        guard start != 1 || drawn != PictureEdit() else { return picture }
        var image = zeroed(CIImage(cgImage: picture).oriented(forExifOrientation: start))
        if let crop = edit.crop {
            let bounds = CGRect(origin: .zero, size: image.extent.size)
            let box = pixels(CGRect(x: crop.minX * scale.width, y: crop.minY * scale.height, width: crop.width * scale.width, height: crop.height * scale.height))
                .intersection(bounds)
            guard !box.isNull, box.width >= 1, box.height >= 1 else { throw MacLensError.cannotEdit }
            image = zeroed(image.cropped(to: CGRect(x: box.minX, y: bounds.height - box.maxY, width: box.width, height: box.height)))
        }
        if let size = edit.size {
            let target = CGSize(width: (size.width * scale.width).rounded(), height: (size.height * scale.height).rounded())
            guard target.width >= 1, target.height >= 1 else { throw MacLensError.cannotEdit }
            if target != image.extent.size { image = try scaled(image, to: target) }
        }
        image = try AdjustmentFilters.applied(image, edit.adjustments, cubes: cubes)
        let turned = orientation(1, turns: edit.quarterTurns, flipped: edit.flipped)
        if turned != 1 { image = zeroed(image.oriented(forExifOrientation: turned)) }
        return try render(image, context(), like: picture)
    }

    static func scaled(_ image: CIImage, to size: CGSize) throws -> CIImage {
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image.clampedToExtent()
        filter.scale = Float(size.height / image.extent.height)
        filter.aspectRatio = Float((size.width / image.extent.width) / (size.height / image.extent.height))
        guard let output = filter.outputImage else { throw MacLensError.cannotEdit }
        return output.cropped(to: CGRect(origin: .zero, size: size))
    }

    static func render(_ image: CIImage, _ context: CIContext, like source: CGImage) throws -> CGImage {
        let space = source.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        let wide = source.bitsPerComponent > 8
        let format: CIFormat = ImageRoute.isOpaque(source) ? (wide ? .RGBX16 : .RGBX8) : (wide ? .RGBA16 : .RGBA8)
        guard let space, let rendered = context.createCGImage(image, from: image.extent, format: format, colorSpace: space) else { throw MacLensError.cannotEdit }
        guard let own = source.colorSpace, [.monochrome, .cmyk].contains(own.model), ImageRoute.isOpaque(source),
              let drawn = CGContext(
                  data: nil, width: rendered.width, height: rendered.height, bitsPerComponent: rendered.bitsPerComponent, bytesPerRow: 0, space: own,
                  bitmapInfo: CGImageAlphaInfo.none.rawValue
              )
        else { return rendered }
        drawn.draw(rendered, in: CGRect(x: 0, y: 0, width: rendered.width, height: rendered.height))
        return drawn.makeImage() ?? rendered
    }

    static func zeroed(_ image: CIImage) -> CIImage {
        image.extent.origin == .zero ? image : image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    static func pixels(_ rect: CGRect) -> CGRect {
        let rect = rect.standardized
        let minX = rect.minX.rounded(), minY = rect.minY.rounded()
        return CGRect(x: minX, y: minY, width: rect.maxX.rounded() - minX, height: rect.maxY.rounded() - minY)
    }
}
