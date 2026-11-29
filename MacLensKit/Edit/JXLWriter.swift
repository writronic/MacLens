import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface
internal import JXL

enum JXLWriter {
    static func write(_ count: Int, quality: Double, to url: URL, frame: (Int) throws -> PictureWriter.Frame) throws {
        guard count == 1 else { throw MacLensError.cannotSave }
        try encoded([frame(0)], quality: quality).write(to: url)
    }

    static func encoded(_ frames: [PictureWriter.Frame], quality: Double, orientation: Int = 1) throws -> Data {
        guard let first = frames.first, let encoder = JxlEncoderCreate(nil) else { throw MacLensError.cannotSave }
        defer { JxlEncoderDestroy(encoder) }
        let image = first.image
        let runner = JxlResizableParallelRunnerCreate(nil)
        defer { JxlResizableParallelRunnerDestroy(runner) }
        JxlResizableParallelRunnerSetThreads(runner, Int(JxlResizableParallelRunnerSuggestThreads(UInt64(image.width), UInt64(image.height))))
        let lossless = quality >= 1
        let bits = image.bitsPerComponent > 8 ? 16 : 8
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let own = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard let space = own ?? CGColorSpace(name: CGColorSpace.sRGB), let icc = space.copyICCData() as Data? else { throw MacLensError.cannotSave }
        var info = JxlBasicInfo()
        JxlEncoderInitBasicInfo(&info)
        info.xsize = UInt32(image.width)
        info.ysize = UInt32(image.height)
        info.bits_per_sample = UInt32(bits)
        info.num_extra_channels = alpha ? 1 : 0
        info.alpha_bits = alpha ? UInt32(bits) : 0
        info.uses_original_profile = lossless ? JXL_TRUE : JXL_FALSE
        info.orientation = JxlOrientation(rawValue: numericCast(orientation))
        if frames.count > 1 {
            info.have_animation = JXL_TRUE
            info.animation.tps_numerator = 10
            info.animation.tps_denominator = 1
        }
        guard JxlEncoderSetParallelRunner(encoder, JxlResizableParallelRunner, runner) == JXL_ENC_SUCCESS,
              JxlEncoderSetBasicInfo(encoder, &info) == JXL_ENC_SUCCESS,
              icc.withUnsafeBytes({ JxlEncoderSetICCProfile(encoder, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) == JXL_ENC_SUCCESS
        else { throw MacLensError.cannotSave }
        if let xmp = first.metadata.flatMap({ CGImageMetadataCreateXMPData($0, nil) as Data? }) {
            guard JxlEncoderUseBoxes(encoder) == JXL_ENC_SUCCESS,
                  xmp.withUnsafeBytes({ JxlEncoderAddBox(encoder, "xml ", $0.bindMemory(to: UInt8.self).baseAddress, $0.count, JXL_FALSE) }) == JXL_ENC_SUCCESS
            else { throw MacLensError.cannotSave }
        }
        guard let settings = JxlEncoderFrameSettingsCreate(encoder, nil),
              JxlEncoderFrameSettingsSetOption(settings, JXL_ENC_FRAME_SETTING_EFFORT, 7) == JXL_ENC_SUCCESS,
              (lossless ? JxlEncoderSetFrameLossless(settings, JXL_TRUE)
                  : JxlEncoderSetFrameDistance(settings, JxlEncoderDistanceFromQuality(Float(max(quality, 0) * 100)))) == JXL_ENC_SUCCESS
        else { throw MacLensError.cannotSave }
        for frame in frames {
            guard frame.image.width == image.width, frame.image.height == image.height else { throw MacLensError.cannotSave }
            if frames.count > 1 {
                var header = JxlFrameHeader()
                JxlEncoderInitFrameHeader(&header)
                header.duration = 1
                guard JxlEncoderSetFrameHeader(settings, &header) == JXL_ENC_SUCCESS else { throw MacLensError.cannotSave }
            }
            try add(frame.image, bits: bits, alpha: alpha, in: space, to: settings)
        }
        JxlEncoderCloseInput(encoder)
        return try output(encoder)
    }

    static func isLossless(_ bytes: Data) -> Bool {
        info(bytes)?.uses_original_profile == JXL_TRUE
    }

    static func isAnimated(_ bytes: Data) -> Bool {
        info(bytes)?.have_animation == JXL_TRUE
    }

    private static func info(_ bytes: Data) -> JxlBasicInfo? {
        guard let decoder = JxlDecoderCreate(nil) else { return nil }
        defer { JxlDecoderDestroy(decoder) }
        return bytes.withUnsafeBytes { raw in
            var info = JxlBasicInfo()
            guard let start = raw.bindMemory(to: UInt8.self).baseAddress,
                  JxlDecoderSubscribeEvents(decoder, Int32(JXL_DEC_BASIC_INFO.rawValue)) == JXL_DEC_SUCCESS,
                  JxlDecoderSetInput(decoder, start, raw.count) == JXL_DEC_SUCCESS
            else { return nil }
            JxlDecoderCloseInput(decoder)
            guard JxlDecoderProcessInput(decoder) == JXL_DEC_BASIC_INFO, JxlDecoderGetBasicInfo(decoder, &info) == JXL_DEC_SUCCESS else { return nil }
            return info
        }
    }

    private static func add(_ image: CGImage, bits: Int, alpha: Bool, in space: CGColorSpace, to settings: OpaquePointer) throws {
        let channels = alpha ? 4 : 3
        let order = bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0
        let layout = CGBitmapInfo(rawValue: (alpha ? CGImageAlphaInfo.last : .none).rawValue | order)
        guard let format = vImage_CGImageFormat(bitsPerComponent: bits, bitsPerPixel: bits * channels, colorSpace: space, bitmapInfo: layout) else {
            throw MacLensError.cannotSave
        }
        let buffer = try vImage_Buffer(cgImage: image, format: format)
        defer { buffer.free() }
        var pixels = JxlPixelFormat(num_channels: UInt32(channels), data_type: bits == 16 ? JXL_TYPE_UINT16 : JXL_TYPE_UINT8, endianness: JXL_LITTLE_ENDIAN, align: buffer.rowBytes)
        guard JxlEncoderAddImageFrame(settings, &pixels, buffer.data, buffer.rowBytes * Int(buffer.height)) == JXL_ENC_SUCCESS else { throw MacLensError.cannotSave }
    }

    private static func output(_ encoder: OpaquePointer) throws -> Data {
        var data = Data(count: 1 << 16)
        var written = 0
        while true {
            var available = data.count - written
            let status = data.withUnsafeMutableBytes { raw -> JxlEncoderStatus in
                guard let start = raw.bindMemory(to: UInt8.self).baseAddress else { return JXL_ENC_ERROR }
                var next: UnsafeMutablePointer<UInt8>? = start + written
                return JxlEncoderProcessOutput(encoder, &next, &available)
            }
            written = data.count - available
            switch status {
            case JXL_ENC_SUCCESS: return data.prefix(written)
            case JXL_ENC_NEED_MORE_OUTPUT: data.count *= 2
            default: throw MacLensError.cannotSave
            }
        }
    }
}
