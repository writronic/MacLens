import Accelerate
import CoreGraphics
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

enum ImageRoute {
    static let alphaInfo = CGImageAlphaInfo.premultipliedLast

    static func render(_ image: CGImage, uprightWidth: Int, uprightHeight: Int, orientation: Int, into requested: CGColorSpace?, opaque: Bool = false) throws -> CGImage {
        let alpha = opaque || isOpaque(image) ? CGImageAlphaInfo.noneSkipLast : alphaInfo
        let turned = (5...8).contains(orientation)
        let (width, height) = turned ? (uprightHeight, uprightWidth) : (uprightWidth, uprightHeight)
        let space = requested ?? image.colorSpace.flatMap { $0.model == .rgb && !CGColorSpaceUsesITUR_2100TF($0) ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space, let format = vImage_CGImageFormat(
            bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue)
        ) else { throw MacLensError.cannotOpen }
        let image = try readable(image, in: space, alpha: alpha)
        if orientation == 1, image.width == width, image.height == height, image.bitsPerComponent == 8, image.bitsPerPixel == 32,
           image.alphaInfo == alpha, image.byteOrderInfo == .orderDefault, image.colorSpace == space {
            return image
        }
        try RasterPicture.checked(width: width, height: height)
        try RasterPicture.checked(width: image.width, height: image.height)
        do {
            var buffer = try vImage_Buffer(cgImage: image, format: format)
            if buffer.width != width || buffer.height != height {
                buffer = try step(buffer, width: width, height: height) { vImageScale_ARGB8888(&$0, &$1, nil, vImage_Flags(kvImageNoFlags)) }
            }
            for operation in operations(orientation) {
                buffer = try step(buffer, turned: operation.turns) { source, destination in
                    switch operation {
                    case .rotate(let constant):
                        var clear: [UInt8] = [0, 0, 0, 0]
                        return vImageRotate90_ARGB8888(&source, &destination, constant, &clear, vImage_Flags(kvImageNoFlags))
                    case .mirror:
                        return vImageHorizontalReflect_ARGB8888(&source, &destination, vImage_Flags(kvImageNoFlags))
                    case .flip:
                        return vImageVerticalReflect_ARGB8888(&source, &destination, vImage_Flags(kvImageNoFlags))
                    }
                }
            }
            defer { buffer.free() }
            return try buffer.createCGImage(format: format)
        } catch let error as MacLensError {
            throw error
        } catch vImage.Error.memoryAllocationError {
            throw MacLensError.tooLarge
        } catch {
            throw MacLensError.damaged
        }
    }

    static func isOpaque(_ image: CGImage) -> Bool {
        [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    private static func readable(_ image: CGImage, in space: CGColorSpace, alpha: CGImageAlphaInfo) throws -> CGImage {
        let isHighRange = image.colorSpace.map(CGColorSpaceUsesITUR_2100TF) ?? false
        guard image.pixelFormatInfo != .packed || isHighRange else { return image }
        try RasterPicture.checked(width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue
        ) else { throw MacLensError.tooLarge }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let drawn = context.makeImage() else { throw MacLensError.damaged }
        return drawn
    }

    static func isWhole(_ bytes: Data, type: String) -> Bool {
        if type == "public.mpo-image" { return jpegEnd(bytes) != nil }
        guard let type = UTType(type) else { return true }
        if type.conforms(to: .png) { return pngEnds(bytes) }
        if type.conforms(to: UTType("public.heif-standard") ?? .heic) { return boxesEnd(bytes) }
        if type.conforms(to: .jpeg) { return jpegEnd(bytes) != nil }
        if type.conforms(to: .bmp) { return bitmapEnds(bytes) }
        if let jpeg2000 = UTType("public.jpeg-2000"), type.conforms(to: jpeg2000) { return codestreamEnds(bytes) }
        if let jpegXL = UTType("public.jpeg-xl"), type.conforms(to: jpegXL) { return JXLPicture.isWhole(bytes) }
        if let photoshop = UTType("com.adobe.photoshop-image"), type.conforms(to: photoshop) { return PSBPicture.isWhole(bytes) }
        if let targa = UTType("com.truevision.tga-image"), type.conforms(to: targa) { return targaEnds(bytes) }
        return true
    }

    static func jpegEnd(_ bytes: Data) -> Int? {
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, raw.starts(with: [0xFF, 0xD8]) else { return 0 }
            var offset = 2
            var scanning = false
            while offset < raw.count {
                if scanning {
                    guard let mark = memchr(base + offset, 0xFF, raw.count - offset) else { return nil }
                    offset = base.distance(to: mark)
                }
                guard raw[offset] == 0xFF else { return offset }
                guard offset + 1 < raw.count else { return nil }
                let marker = raw[offset + 1]
                switch marker {
                case 0xD9: return offset + 2
                case 0xFF: offset += 1
                case 0x00, 0x01, 0xD0...0xD8: offset += 2
                default:
                    guard offset + 3 < raw.count else { return nil }
                    let length = Int(raw[offset + 2]) << 8 | Int(raw[offset + 3])
                    guard length >= 2 else { return offset }
                    offset += 2 + length
                    scanning = marker == 0xDA
                }
            }
            return nil
        }
    }

    private static func pngEnds(_ bytes: Data) -> Bool {
        var offset = 8
        while let length = number(bytes, offset, 4) {
            guard length <= bytes.count - offset - 12 else { return false }
            if number(bytes, offset + 4, 4) == 0x4945_4E44 { return true }
            offset += 12 + length
        }
        return false
    }

    private static func bitmapEnds(_ bytes: Data) -> Bool {
        guard bytes.starts(with: [0x42, 0x4D]) else { return true }
        let core = number(bytes, 14, 4, little: true) == 12
        guard let start = number(bytes, 10, 4, little: true), let width = number(bytes, 18, core ? 2 : 4, little: true),
              let height = number(bytes, core ? 20 : 22, core ? 2 : 4, little: true), let bits = number(bytes, core ? 24 : 28, 2, little: true)
        else { return false }
        let compression = core ? 0 : number(bytes, 30, 4, little: true) ?? 0
        let rows = Double(Int32(truncatingIfNeeded: height).magnitude)
        let pixels = [0, 3, 6].contains(compression) ? Double((width * bits + 31) / 32 * 4) * rows : Double(number(bytes, 34, 4, little: true) ?? 0)
        return Double(start) + pixels <= Double(bytes.count)
    }

    private static func targaEnds(_ bytes: Data) -> Bool {
        guard let idLength = number(bytes, 0, 1), let mapType = number(bytes, 1, 1), let kind = number(bytes, 2, 1),
              let mapLength = number(bytes, 5, 2, little: true), let entryBits = number(bytes, 7, 1),
              let width = number(bytes, 12, 2, little: true), let height = number(bytes, 14, 2, little: true), let depth = number(bytes, 16, 1)
        else { return false }
        guard [1, 2, 3, 9, 10, 11].contains(kind), depth > 0 else { return true }
        let size = (depth + 7) / 8
        let start = 18 + idLength + (mapType == 1 ? mapLength * ((entryBits + 7) / 8) : 0)
        guard kind > 8 else { return start + width * height * size <= bytes.count }
        return bytes.withUnsafeBytes { raw in
            var offset = start
            var left = width * height
            while left > 0 {
                guard offset < raw.count else { return false }
                let packet = Int(raw[offset])
                offset += 1 + (packet < 0x80 ? packet + 1 : 1) * size
                left -= packet & 0x7F + 1
            }
            return offset <= raw.count
        }
    }

    private static func codestreamEnds(_ bytes: Data) -> Bool {
        let ends = bytes.suffix(2).elementsEqual([0xFF, 0xD9])
        return bytes.starts(with: [0xFF, 0x4F, 0xFF, 0x51]) ? ends : boxesEnd(bytes, open: ends)
    }

    private static func boxesEnd(_ bytes: Data, open: Bool = true) -> Bool {
        var offset = 0
        while let size = number(bytes, offset, 4), number(bytes, offset + 4, 4) != nil {
            let length = size == 1 ? number(bytes, offset + 8, 8) ?? 0 : size
            if length == 0 && size == 0 { return open }
            guard length >= 8, length <= bytes.count - offset else { return false }
            offset += length
        }
        return true
    }

    private static func number(_ bytes: Data, _ offset: Int, _ count: Int, little: Bool = false) -> Int? {
        guard offset >= 0, offset + count <= bytes.count else { return nil }
        let start = bytes.startIndex + offset
        let field = bytes[start..<start + count]
        return little ? field.reversed().reduce(0) { $0 << 8 | Int($1) } : field.reduce(0) { $0 << 8 | Int($1) }
    }

    private enum Operation {
        case rotate(UInt8)
        case mirror
        case flip

        var turns: Bool {
            if case .rotate(let constant) = self { constant != UInt8(kRotate180DegreesClockwise) } else { false }
        }
    }

    private static func operations(_ orientation: Int) -> [Operation] {
        let quarter = Operation.rotate(UInt8(kRotate90DegreesClockwise))
        switch orientation {
        case 2: return [.mirror]
        case 3: return [.rotate(UInt8(kRotate180DegreesClockwise))]
        case 4: return [.flip]
        case 5: return [quarter, .mirror]
        case 6: return [quarter]
        case 7: return [quarter, .flip]
        case 8: return [.rotate(UInt8(kRotate270DegreesClockwise))]
        default: return []
        }
    }

    private static func step(_ source: vImage_Buffer, turned: Bool, _ run: (inout vImage_Buffer, inout vImage_Buffer) -> vImage_Error) throws -> vImage_Buffer {
        try step(source, width: Int(turned ? source.height : source.width), height: Int(turned ? source.width : source.height), run)
    }

    private static func step(_ source: vImage_Buffer, width: Int, height: Int, _ run: (inout vImage_Buffer, inout vImage_Buffer) -> vImage_Error) throws -> vImage_Buffer {
        var source = source
        defer { source.free() }
        var destination = try vImage_Buffer(width: width, height: height, bitsPerPixel: 32)
        guard run(&source, &destination) == kvImageNoError else {
            destination.free()
            throw MacLensError.damaged
        }
        return destination
    }
}
