import CoreGraphics
import Foundation
import MacLensInterface
internal import JXL

enum JXLPicture {
    static let maxBoxBytes = 1 << 26

    static func size(_ data: Data) throws -> CGSize {
        try decoding(data, events: JXL_DEC_BASIC_INFO.rawValue) { decoder in
            guard JxlDecoderProcessInput(decoder) == JXL_DEC_BASIC_INFO else { throw MacLensError.damaged }
            let info = try basicInfo(decoder)
            return CGSize(width: Int(info.xsize), height: Int(info.ysize))
        }
    }

    static func isWhole(_ data: Data) -> Bool {
        (try? decoding(data + [0], events: JXL_DEC_FULL_IMAGE.rawValue) { decoder in
            while true {
                switch JxlDecoderProcessInput(decoder) {
                case JXL_DEC_NEED_IMAGE_OUT_BUFFER:
                    guard JxlDecoderSkipCurrentFrame(decoder) == JXL_DEC_SUCCESS else { return false }
                case JXL_DEC_SUCCESS:
                    return JxlDecoderReleaseInput(decoder) > 0
                default:
                    return false
                }
            }
        }) ?? false
    }

    static func decode(_ data: Data) throws -> CGImage {
        try decoding(data, events: JXL_DEC_BASIC_INFO.rawValue | JXL_DEC_COLOR_ENCODING.rawValue | JXL_DEC_FULL_IMAGE.rawValue) { decoder in
            let runner = JxlResizableParallelRunnerCreate(nil)
            defer { JxlResizableParallelRunnerDestroy(runner) }
            guard JxlDecoderSetParallelRunner(decoder, JxlResizableParallelRunner, runner) == JXL_DEC_SUCCESS,
                  JxlDecoderSetUnpremultiplyAlpha(decoder, JXL_TRUE) == JXL_DEC_SUCCESS
            else { throw MacLensError.damaged }
            var info = JxlBasicInfo()
            var space: CGColorSpace?
            var format = JxlPixelFormat()
            var pixels: NSMutableData?
            while true {
                try Task.checkCancellation()
                switch JxlDecoderProcessInput(decoder) {
                case JXL_DEC_BASIC_INFO:
                    info = try basicInfo(decoder)
                    try RasterPicture.checked(width: Int(info.xsize), height: Int(info.ysize))
                    JxlResizableParallelRunnerSetThreads(runner, Int(JxlResizableParallelRunnerSuggestThreads(UInt64(info.xsize), UInt64(info.ysize))))
                case JXL_DEC_COLOR_ENCODING:
                    let gray = info.num_color_channels == 1
                    var encoding = JxlColorEncoding()
                    let linear = JxlDecoderGetColorAsEncodedProfile(decoder, JXL_COLOR_PROFILE_TARGET_DATA, &encoding) == JXL_DEC_SUCCESS
                        && encoding.transfer_function == JXL_TRANSFER_FUNCTION_LINEAR
                    format = JxlPixelFormat(
                        num_channels: UInt32((gray ? 1 : 3) + (info.alpha_bits > 0 ? 1 : 0)),
                        data_type: info.bits_per_sample > 8 || linear ? JXL_TYPE_UINT16 : JXL_TYPE_UINT8, endianness: JXL_LITTLE_ENDIAN, align: 0
                    )
                    space = profile(decoder, components: gray ? 1 : 3) ?? CGColorSpace(name: gray ? CGColorSpace.genericGrayGamma2_2 : CGColorSpace.sRGB)
                case JXL_DEC_NEED_IMAGE_OUT_BUFFER:
                    var count = 0
                    guard JxlDecoderImageOutBufferSize(decoder, &format, &count) == JXL_DEC_SUCCESS, let buffer = NSMutableData(length: count),
                          JxlDecoderSetImageOutBuffer(decoder, &format, buffer.mutableBytes, count) == JXL_DEC_SUCCESS
                    else { throw MacLensError.damaged }
                    pixels = buffer
                case JXL_DEC_FULL_IMAGE:
                    guard let pixels, let space else { throw MacLensError.damaged }
                    return try image(pixels, info, format, space)
                default:
                    throw MacLensError.damaged
                }
            }
        }
    }

    static func metadata(_ data: Data) throws -> (xmp: Data?, exif: Data?) {
        try decoding(data, events: boxEvents) { try readBoxes($0) { throw MacLensError.damaged } }
    }

    static func metadata(at url: URL) throws -> (xmp: Data?, exif: Data?) {
        try ExifBytes.withSource(at: url) { file in
            guard let decoder = JxlDecoderCreate(nil) else { throw MacLensError.damaged }
            defer { JxlDecoderDestroy(decoder) }
            guard JxlDecoderSubscribeEvents(decoder, Int32(boxEvents)) == JXL_DEC_SUCCESS else { throw MacLensError.damaged }
            var position = 0
            var input = NSMutableData()
            func feed() throws {
                try autoreleasepool {
                    let unused = JxlDecoderReleaseInput(decoder)
                    guard position < file.size else { throw MacLensError.damaged }
                    let next = try file.bytes(position, min(1 << 20, file.size - position))
                    position += next.count
                    let joined = NSMutableData(data: (input as Data).suffix(unused))
                    joined.append(next)
                    input = joined
                    guard JxlDecoderSetInput(decoder, joined.bytes.assumingMemoryBound(to: UInt8.self), joined.length) == JXL_DEC_SUCCESS else {
                        throw MacLensError.damaged
                    }
                    if position == file.size { JxlDecoderCloseInput(decoder) }
                }
            }
            try feed()
            return try readBoxes(decoder, more: feed)
        }
    }

    private static let boxEvents = JXL_DEC_BOX.rawValue | JXL_DEC_BOX_COMPLETE.rawValue

    private static func readBoxes(_ decoder: OpaquePointer, more: () throws -> Void) throws -> (xmp: Data?, exif: Data?) {
        guard JxlDecoderSetDecompressBoxes(decoder, JXL_TRUE) == JXL_DEC_SUCCESS else { throw MacLensError.damaged }
        var boxes: [String: Data] = [:]
        var name = ""
        var buffer: NSMutableData?
        while true {
            switch JxlDecoderProcessInput(decoder) {
            case JXL_DEC_NEED_MORE_INPUT:
                try more()
            case JXL_DEC_BOX:
                var type: JxlBoxType = (0, 0, 0, 0)
                let read = withUnsafeMutableBytes(of: &type) { JxlDecoderGetBoxType(decoder, $0.baseAddress?.assumingMemoryBound(to: CChar.self), JXL_TRUE) }
                guard read == JXL_DEC_SUCCESS else { throw MacLensError.damaged }
                name = String(decoding: withUnsafeBytes(of: type) { Array($0) }, as: UTF8.self)
                buffer = nil
                guard ["xml ", "Exif"].contains(name), boxes[name] == nil else { continue }
                guard let fresh = NSMutableData(length: 1 << 16),
                      JxlDecoderSetBoxBuffer(decoder, fresh.mutableBytes.assumingMemoryBound(to: UInt8.self), fresh.length) == JXL_DEC_SUCCESS
                else { throw MacLensError.damaged }
                buffer = fresh
            case JXL_DEC_BOX_NEED_MORE_OUTPUT:
                guard let box = buffer, box.length < maxBoxBytes else { throw MacLensError.damaged }
                let used = box.length - JxlDecoderReleaseBoxBuffer(decoder)
                box.length *= 2
                guard JxlDecoderSetBoxBuffer(decoder, box.mutableBytes.assumingMemoryBound(to: UInt8.self) + used, box.length - used) == JXL_DEC_SUCCESS else {
                    throw MacLensError.damaged
                }
            case JXL_DEC_BOX_COMPLETE:
                guard let box = buffer else { throw MacLensError.damaged }
                box.length -= JxlDecoderReleaseBoxBuffer(decoder)
                boxes[name] = box as Data
                buffer = nil
            case JXL_DEC_SUCCESS:
                return (boxes["xml "], boxes["Exif"].flatMap(tiff))
            default:
                throw MacLensError.damaged
            }
        }
    }

    private static func tiff(_ box: Data) -> Data? {
        guard box.count > 4 else { return nil }
        let offset = box.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        return box.count > 4 + offset ? Data(box.dropFirst(4 + offset)) : nil
    }

    private static func decoding<T>(_ data: Data, events: UInt32, _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let decoder = JxlDecoderCreate(nil) else { throw MacLensError.damaged }
        defer { JxlDecoderDestroy(decoder) }
        return try data.withUnsafeBytes { raw in
            guard let start = raw.bindMemory(to: UInt8.self).baseAddress,
                  JxlDecoderSubscribeEvents(decoder, Int32(events)) == JXL_DEC_SUCCESS,
                  JxlDecoderSetInput(decoder, start, raw.count) == JXL_DEC_SUCCESS
            else { throw MacLensError.damaged }
            JxlDecoderCloseInput(decoder)
            return try body(decoder)
        }
    }

    private static func basicInfo(_ decoder: OpaquePointer) throws -> JxlBasicInfo {
        var info = JxlBasicInfo()
        guard JxlDecoderGetBasicInfo(decoder, &info) == JXL_DEC_SUCCESS else { throw MacLensError.damaged }
        return info
    }

    private static func profile(_ decoder: OpaquePointer, components: Int) -> CGColorSpace? {
        var size = 0
        guard JxlDecoderGetICCProfileSize(decoder, JXL_COLOR_PROFILE_TARGET_DATA, &size) == JXL_DEC_SUCCESS else { return nil }
        var icc = Data(count: size)
        let read = icc.withUnsafeMutableBytes { JxlDecoderGetColorAsICCProfile(decoder, JXL_COLOR_PROFILE_TARGET_DATA, $0.bindMemory(to: UInt8.self).baseAddress, size) }
        guard read == JXL_DEC_SUCCESS, let space = CGColorSpace(iccData: icc as CFData), space.numberOfComponents == components else { return nil }
        return space
    }

    private static func image(_ pixels: NSData, _ info: JxlBasicInfo, _ format: JxlPixelFormat, _ space: CGColorSpace) throws -> CGImage {
        let bits = format.data_type == JXL_TYPE_UINT16 ? 16 : 8
        let channels = Int(format.num_channels)
        let alpha = info.alpha_bits > 0 ? CGImageAlphaInfo.last : .none
        let order = bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                  width: Int(info.xsize), height: Int(info.ysize), bitsPerComponent: bits, bitsPerPixel: bits * channels, bytesPerRow: Int(info.xsize) * channels * bits / 8,
                  space: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | order), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw MacLensError.damaged }
        return image
    }
}
