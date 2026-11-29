import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface
internal import WebP

enum WebPWriter {
    static func write(_ count: Int, container: [CFString: Any], quality: Double, to url: URL, frame: (Int) throws -> PictureWriter.Frame) throws {
        var config = WebPConfig()
        guard WebPConfigInit(&config) != 0 else { throw MacLensError.cannotSave }
        if quality >= 1 {
            config.lossless = 1
            config.exact = 1
        } else {
            config.quality = Float(max(quality, 0) * 100)
        }
        var options = WebPAnimEncoderOptions()
        guard WebPAnimEncoderOptionsInit(&options) != 0 else { throw MacLensError.cannotSave }
        let loops = (container[kCGImagePropertyWebPDictionary] as? [CFString: Any])?[kCGImagePropertyWebPLoopCount] as? Int ?? 0
        options.anim_params.loop_count = Int32(clamping: loops)
        var made: OpaquePointer?
        defer { if let made { WebPAnimEncoderDelete(made) } }
        var opening: (frame: PictureWriter.Frame, space: CGColorSpace)?
        var time = 0
        for index in 0 ..< count {
            let frame = try frame(index)
            if opening == nil {
                guard max(frame.image.width, frame.image.height) <= Int(WEBP_MAX_DIMENSION) else { throw MacLensError.cannotSave }
                let own = frame.image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
                guard let space = own ?? CGColorSpace(name: CGColorSpace.sRGB) else { throw MacLensError.cannotSave }
                opening = (frame, space)
                made = WebPAnimEncoderNew(Int32(frame.image.width), Int32(frame.image.height), &options)
            }
            guard let first = opening, let encoder = made, frame.image.width == first.frame.image.width, frame.image.height == first.frame.image.height else {
                throw MacLensError.cannotSave
            }
            var pixels = try picture(frame.image, in: first.space)
            defer { WebPPictureFree(&pixels) }
            guard WebPAnimEncoderAdd(encoder, &pixels, Int32(clamping: time), &config) != 0 else { throw MacLensError.cannotSave }
            time += delay(frame.properties)
        }
        guard let first = opening, let encoder = made, WebPAnimEncoderAdd(encoder, nil, Int32(clamping: time), nil) != 0 else { throw MacLensError.cannotSave }
        var assembled = WebPData()
        defer { WebPDataClear(&assembled) }
        guard WebPAnimEncoderAssemble(encoder, &assembled) != 0 else { throw MacLensError.cannotSave }
        let xmp = first.frame.metadata.flatMap { CGImageMetadataCreateXMPData($0, nil) as Data? }
        try chunked(assembled, icc: first.space.copyICCData() as Data?, xmp: xmp).write(to: url)
    }

    static func isLossless(_ bytes: Data) -> Bool {
        guard bytes.count >= 12, bytes.prefix(4) == Data("RIFF".utf8), bytes[8 ..< 12] == Data("WEBP".utf8) else { return false }
        var tags: Set<Data> = []
        var ranges = [(start: 12, end: bytes.count)]
        while let range = ranges.popLast() {
            var offset = range.start
            while offset + 8 <= range.end {
                let tag = bytes[offset ..< offset + 4]
                let size = (0 ..< 4).reduce(0) { $0 | Int(bytes[offset + 4 + $1]) << ($1 * 8) }
                let body = offset + 8
                tags.insert(Data(tag))
                if tag == Data("ANMF".utf8) { ranges.append((body + 16, min(body + size, range.end))) }
                offset = body + size + size % 2
            }
        }
        return tags.contains(Data("VP8L".utf8)) && !tags.contains(Data("VP8 ".utf8))
    }

    private static func delay(_ properties: [CFString: Any]) -> Int {
        let seconds = (properties[kCGImagePropertyWebPDictionary] as? [CFString: Any])?[kCGImagePropertyWebPDelayTime] as? Double ?? 0.1
        return Int((seconds * 1000).rounded())
    }

    private static func picture(_ image: CGImage, in space: CGColorSpace) throws -> WebPPicture {
        guard let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)) else {
            throw MacLensError.cannotSave
        }
        let buffer = try vImage_Buffer(cgImage: image, format: format)
        defer { buffer.free() }
        var picture = WebPPicture()
        guard WebPPictureInit(&picture) != 0 else { throw MacLensError.cannotSave }
        picture.use_argb = 1
        picture.width = Int32(image.width)
        picture.height = Int32(image.height)
        guard WebPPictureImportRGBA(&picture, buffer.data.assumingMemoryBound(to: UInt8.self), Int32(buffer.rowBytes)) != 0 else {
            WebPPictureFree(&picture)
            throw MacLensError.cannotSave
        }
        return picture
    }

    private static func chunked(_ assembled: WebPData, icc: Data?, xmp: Data?) throws -> Data {
        var assembled = assembled
        guard let mux = WebPMuxCreate(&assembled, 1) else { throw MacLensError.cannotSave }
        defer { WebPMuxDelete(mux) }
        for (tag, bytes) in [("ICCP", icc), ("XMP ", xmp)] {
            guard let bytes else { continue }
            let set = bytes.withUnsafeBytes { raw in
                var chunk = WebPData(bytes: raw.bindMemory(to: UInt8.self).baseAddress, size: raw.count)
                return WebPMuxSetChunk(mux, tag, &chunk, 1)
            }
            guard set == WEBP_MUX_OK else { throw MacLensError.cannotSave }
        }
        var file = WebPData()
        defer { WebPDataClear(&file) }
        guard WebPMuxAssemble(mux, &file) == WEBP_MUX_OK, let start = file.bytes else { throw MacLensError.cannotSave }
        return Data(bytes: start, count: file.size)
    }
}
