import Foundation
import MacLensInterface
internal import TurboJPEG

enum JPEGTransform {
    static func optimized(_ bytes: Data) throws -> [Data] {
        let handle = try instance(TJINIT_TRANSFORM)
        defer { tj3Destroy(handle) }
        var transforms = [TJXOPT_OPTIMIZE, TJXOPT_OPTIMIZE | TJXOPT_PROGRESSIVE].map { options in
            var transform = tjtransform()
            transform.op = Int32(TJXOP_NONE.rawValue)
            transform.options = options
            return transform
        }
        var buffers = [UnsafeMutablePointer<UInt8>?](repeating: nil, count: transforms.count)
        var sizes = [Int](repeating: 0, count: transforms.count)
        defer { buffers.forEach { tj3Free($0) } }
        let result = bytes.withUnsafeBytes { raw in
            tj3Transform(handle, raw.bindMemory(to: UInt8.self).baseAddress, raw.count, Int32(transforms.count), &buffers, &sizes, &transforms)
        }
        guard result == 0 else { throw MacLensError.cannotSave }
        return try zip(buffers, sizes).map { buffer, size in
            guard let buffer, size > 0 else { throw MacLensError.cannotSave }
            return Data(bytes: buffer, count: size)
        }
    }

    static func baseline(rgb: [UInt8], width: Int, height: Int, icc: Data?) throws -> Data {
        let handle = try instance(TJINIT_COMPRESS)
        defer { tj3Destroy(handle) }
        guard tj3Set(handle, Int32(TJPARAM_QUALITY.rawValue), 90) == 0, tj3Set(handle, Int32(TJPARAM_SUBSAMP.rawValue), Int32(TJSAMP_420.rawValue)) == 0,
              tj3Set(handle, Int32(TJPARAM_OPTIMIZE.rawValue), 0) == 0 else { throw MacLensError.cannotSave }
        if let icc {
            var profile = [UInt8](icc)
            guard tj3SetICCProfile(handle, &profile, profile.count) == 0 else { throw MacLensError.cannotSave }
        }
        var buffer: UnsafeMutablePointer<UInt8>?
        var size = 0
        defer { tj3Free(buffer) }
        guard tj3Compress8(handle, rgb, Int32(width), Int32(width * 3), Int32(height), Int32(TJPF_RGB.rawValue), &buffer, &size) == 0, let buffer else {
            throw MacLensError.cannotSave
        }
        return Data(bytes: buffer, count: size)
    }

    private static func instance(_ kind: TJINIT) throws -> tjhandle {
        guard let handle = tj3InitVersion(Int32(kind.rawValue), TURBOJPEG_VERSION_NUMBER) else { throw MacLensError.cannotSave }
        guard tj3Set(handle, Int32(TJPARAM_STOPONWARNING.rawValue), 1) == 0 else {
            tj3Destroy(handle)
            throw MacLensError.cannotSave
        }
        return handle
    }
}
