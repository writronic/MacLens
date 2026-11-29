import Accelerate
import CoreGraphics
import Foundation
internal import LibRaw
import MacLensInterface

enum LibRawPicture {
    static let maxRawMemoryMB: UInt32 = 2048
    @TaskLocal static var bitmapStarts: (@Sendable (_ image: Bool, _ raw: Bool) -> Void)?

    struct Picture {
        let image: CGImage
        let canvas: CGSize
        let isComplete: Bool
    }

    private final class Marks {
        var damaged = false
    }

    static func size(_ data: Data) throws -> CGSize {
        try opened(data) { raw, _ in
            try check(libraw_adjust_sizes_info_only(raw))
            return CGSize(width: Int(raw.pointee.sizes.iwidth), height: Int(raw.pointee.sizes.iheight))
        }
    }

    static func decode(_ data: Data, fitting: CGSize?) throws -> Picture {
        let canvas = try size(data)
        try RasterPicture.checked(width: Int(canvas.width), height: Int(canvas.height))
        let half = fitting.map { min($0.width / canvas.width, $0.height / canvas.height) <= 0.5 } ?? false
        return try opened(data) { raw, marks in
            let image = try develop(raw, half: half)
            return Picture(image: image, canvas: canvas, isComplete: !marks.damaged)
        }
    }

    static func thumbnail(_ data: Data) throws -> (image: CGImage, orientation: Int)? {
        try opened(data) { raw, _ in
            guard libraw_unpack_thumb(raw) == LIBRAW_SUCCESS.rawValue else { return nil }
            var code: Int32 = 0
            guard let thumb = libraw_dcraw_make_mem_thumb(raw, &code) else { return nil }
            defer { libraw_dcraw_clear_mem(thumb) }
            guard thumb.pointee.type == LIBRAW_IMAGE_BITMAP else { return nil }
            return (try bitmap(thumb), orientation(raw.pointee.sizes.flip))
        }
    }

    static func bayer(_ samples: [UInt8], width: Int, height: Int, half: Bool) throws -> CGImage {
        var samples = samples
        return try prepared { raw, _ in
            raw.pointee.params.use_camera_wb = 0
            return try samples.withUnsafeMutableBytes { buffer in
                try check(libraw_open_bayer(
                    raw, buffer.baseAddress?.assumingMemoryBound(to: UInt8.self), UInt32(buffer.count), UInt16(width), UInt16(height),
                    0, 0, 0, 0, 0, UInt8(LIBRAW_OPENBAYER_RGGB.rawValue), 0, 0, 0
                ))
                return try develop(raw, half: half)
            }
        }
    }

    static var release: (major: Int, minor: Int, patch: Int) {
        let number = Int(libraw_versionNumber())
        return (number >> 16, number >> 8 & 0xFF, number & 0xFF)
    }

    static var readsX3F: Bool { libraw_capabilities() & UInt32(LIBRAW_CAPS_X3FTOOLS.rawValue) != 0 }

    static var cameras: [String] {
        guard let list = libraw_cameraList() else { return [] }
        return (0..<Int(libraw_cameraCount())).compactMap { list[$0].map { String(cString: $0) } }
    }

    static var memoryCap: UInt32 {
        (try? prepared { raw, _ in raw.pointee.rawparams.max_raw_memory_mb }) ?? 0
    }

    private static func develop(_ raw: UnsafeMutablePointer<libraw_data_t>, half: Bool) throws -> CGImage {
        raw.pointee.params.half_size = half ? 1 : 0
        try check(libraw_unpack(raw))
        try check(libraw_dcraw_process(raw))
        var code: Int32 = 0
        guard let processed = libraw_dcraw_make_mem_image(raw, &code) else {
            try check(code)
            throw MacLensError.damaged
        }
        defer { libraw_dcraw_clear_mem(processed) }
        libraw_recycle(raw)
        bitmapStarts?(raw.pointee.image != nil, raw.pointee.rawdata.raw_alloc != nil)
        return try bitmap(processed)
    }

    private static func bitmap(_ processed: UnsafeMutablePointer<libraw_processed_image_t>) throws -> CGImage {
        let width = Int(processed.pointee.width)
        let height = Int(processed.pointee.height)
        guard processed.pointee.type == LIBRAW_IMAGE_BITMAP, processed.pointee.colors == 3, processed.pointee.bits == 8,
              Int(processed.pointee.data_size) >= width * height * 3,
              let offset = MemoryLayout<libraw_processed_image_t>.offset(of: \.data) else { throw MacLensError.damaged }
        let pixels = UnsafeMutableRawPointer(processed) + offset
        return try RasterPicture.sRGB(width: width, height: height, alpha: .noneSkipLast) { out in
            var source = vImage_Buffer(data: pixels, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 3)
            var target = vImage_Buffer(data: out.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
            guard vImageConvert_RGB888toRGBA8888(&source, nil, 255, &target, false, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
                throw MacLensError.damaged
            }
        }
    }

    private static func orientation(_ flip: Int32) -> Int {
        switch flip {
        case 3: 3
        case 5: 8
        case 6: 6
        default: 1
        }
    }

    private static func opened<T>(_ data: Data, _ body: (UnsafeMutablePointer<libraw_data_t>, Marks) throws -> T) throws -> T {
        try data.withUnsafeBytes { bytes in
            try prepared { raw, marks in
                try check(libraw_open_buffer(raw, bytes.baseAddress, bytes.count))
                return try body(raw, marks)
            }
        }
    }

    private static func prepared<T>(_ body: (UnsafeMutablePointer<libraw_data_t>, Marks) throws -> T) throws -> T {
        guard let raw = libraw_init(0) else { throw MacLensError.tooLarge }
        defer { libraw_close(raw) }
        let marks = Marks()
        return try withExtendedLifetime(marks) {
            libraw_set_dataerror_handler(raw, { context, _, _ in
                if let context { Unmanaged<Marks>.fromOpaque(context).takeUnretainedValue().damaged = true }
            }, Unmanaged.passUnretained(marks).toOpaque())
            libraw_set_progress_handler(raw, { _, _, _, _ in Task.isCancelled ? 1 : 0 }, nil)
            raw.pointee.rawparams.max_raw_memory_mb = maxRawMemoryMB
            raw.pointee.params.gamm.0 = 1 / 2.4
            raw.pointee.params.gamm.1 = 12.92
            raw.pointee.params.no_auto_bright = 1
            raw.pointee.params.use_camera_wb = 1
            return try body(raw, marks)
        }
    }

    private static func check(_ code: Int32) throws {
        switch code {
        case LIBRAW_SUCCESS.rawValue: return
        case LIBRAW_FILE_UNSUPPORTED.rawValue, LIBRAW_NOT_IMPLEMENTED.rawValue: throw MacLensError.unsupportedFormat
        case LIBRAW_TOO_BIG.rawValue, LIBRAW_UNSUFFICIENT_MEMORY.rawValue, LIBRAW_MEMPOOL_OVERFLOW.rawValue: throw MacLensError.tooLarge
        case LIBRAW_CANCELLED_BY_CALLBACK.rawValue: throw CancellationError()
        default: throw MacLensError.damaged
        }
    }
}
