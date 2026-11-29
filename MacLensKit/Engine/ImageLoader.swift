import CoreGraphics
import Foundation
import ImageIO
import MacLensInterface
import UniformTypeIdentifiers

public struct ImageLoader: ImageLoading {
    public init() {}

    public func preview(_ url: URL) async throws -> ImagePreview {
        try await Self.readPreview(url)
    }

    public func load(_ request: ImageRequest) async throws -> DecodedImage {
        try await Self.decode(request)
    }

    @concurrent
    public static func warmUp() async throws -> DecodedImage {
        let side = 8
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = context.makeImage() else { throw MacLensError.cannotOpen }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw MacLensError.cannotOpen }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw MacLensError.cannotOpen }
        let bytes = data as Data
        let (source, type) = try open(bytes)
        return try decode(ImageRequest(url: URL(filePath: "/warm-up.jpg")), source, type, bytes)
    }

    @concurrent
    private static func readPreview(_ url: URL) async throws -> ImagePreview {
        if url.pathExtension.lowercased() == "livp" {
            let data = try await packageStill(url)
            let (source, type) = try open(data)
            return preview(source, type)
        }
        do {
            return try readNativePreview(url)
        } catch MacLensError.unsupportedFormat {
            let side = CGFloat(QuickLookPicture.previewSide)
            let image = try await quickLook(url, box: CGSize(width: side, height: side))
            return ImagePreview(pixelSize: QuickLookPicture.pixelSize(of: image), pageCount: 1, thumbnail: nil)
        }
    }

    static func readNativePreview(_ url: URL) throws -> ImagePreview {
        if let own = ownFormat(url) { return try previewOwn(own, readOwn(url)) }
        let (source, type) = try open(url)
        return preview(source, type)
    }

    private static func preview(_ source: CGImageSource, _ type: String, container: Int = 1) -> ImagePreview {
        let index = imageIndex(source, type, page: 0)
        let stored = imageProperties(source, index)
        let properties = turned(stored, container)
        let thumbnail = carriesPreviews(type)
            ? CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: thumbnailSide,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
            : nil
        let shown = properties[kCGImagePropertyOrientation] as? Int != stored[kCGImagePropertyOrientation] as? Int
            ? thumbnail.flatMap { try? upright($0, orientation: container, into: CGSize(width: thumbnailSide, height: thumbnailSide)) }
            : thumbnail
        return ImagePreview(pixelSize: uprightSize(properties), pixelsPerPoint: pixelsPerPoint(properties), pageCount: pageCount(source, type), thumbnail: shown)
    }

    private static let thumbnailSide = 320

    private static func turned(_ properties: [CFString: Any], _ container: Int) -> [CFString: Any] {
        guard container != 1, properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1 else { return properties }
        return properties.merging([kCGImagePropertyOrientation: container]) { $1 }
    }

    private static func upright(_ image: CGImage, orientation: Int, into box: CGSize) throws -> CGImage {
        let sideways = (5...8).contains(orientation)
        let size = CGSize(width: sideways ? image.height : image.width, height: sideways ? image.width : image.height)
        guard let target = fitted(size, into: box) else { throw MacLensError.damaged }
        return try ImageRoute.render(image, uprightWidth: target.width, uprightHeight: target.height, orientation: orientation, into: nil)
    }

    @concurrent
    private static func decode(_ request: ImageRequest) async throws -> DecodedImage {
        if request.url.pathExtension.lowercased() == "livp" {
            let data = try await packageStill(request.url)
            let (source, type) = try open(data)
            return try decode(request, source, type, data)
        }
        do {
            return try decodeNative(request)
        } catch MacLensError.unsupportedFormat {
            guard request.page == 0 else { throw MacLensError.cannotOpen }
            let side = CGFloat(QuickLookPicture.fullSide)
            let image = try await quickLook(request.url, box: request.fitting ?? CGSize(width: side, height: side))
            let rendered = try ImageRoute.render(image, uprightWidth: image.width, uprightHeight: image.height, orientation: 1, into: request.colorSpace)
            return DecodedImage(image: rendered, pixelSize: QuickLookPicture.pixelSize(of: image), isComplete: true)
        }
    }

    private static func quickLook(_ url: URL, box: CGSize) async throws -> CGImage {
        try check(url)
        guard ImageFormats.isImage(url) else { throw MacLensError.unsupportedFormat }
        return try await QuickLookPicture.image(url, box: box)
    }

    private static func packageStill(_ url: URL) async throws -> Data {
        guard let still = try await LivePhotoPackage.stillData(of: url) else { throw MacLensError.cannotOpen }
        return still
    }

    static func decodeNative(_ request: ImageRequest) throws -> DecodedImage {
        if let own = ownFormat(request.url) { return try decodeOwn(own, request) }
        let (source, type) = try open(request.url)
        return try decode(request, source, type, try readOwn(request.url))
    }

    private static func decode(_ request: ImageRequest, _ source: CGImageSource, _ type: String, _ bytes: Data, container: Int = 1) throws -> DecodedImage {
        guard request.page >= 0, request.page < pageCount(source, type) else { throw MacLensError.cannotOpen }
        let index = imageIndex(source, type, page: request.page)
        let properties = turned(imageProperties(source, index), container)
        let size = uprightSize(properties)
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let target = request.fitting.flatMap { fitted(size, into: $0) }
        if container == 1, let image = try HighDynamicRange.decode(request, source, index, properties, size: size, target: target) {
            let status = CGImageSourceGetStatusAtIndex(source, index)
            return DecodedImage(image: image, pixelSize: size, pixelsPerPoint: pixelsPerPoint(properties), isComplete: status != .statusUnexpectedEOF && status != .statusIncomplete && ImageRoute.isWhole(bytes, type: type))
        }
        let isJPEG = UTType(type)?.conforms(to: .jpeg) == true
        let factor = isJPEG ? target.flatMap { subsampleFactor(size, $0) } ?? 1 : 1
        let decodedPixels = isJPEG ? size.width * size.height / CGFloat(factor * factor) : target.map { CGFloat($0.width) * CGFloat($0.height) } ?? size.width * size.height
        guard decodedPixels <= CGFloat(RasterPicture.maxPixels) else { throw MacLensError.tooLarge }
        let full = CGImageSourceCreateImageAtIndex(source, index, nil)
        guard type != "com.microsoft.dds" || full.map(hasPixels) != false else { throw MacLensError.cannotOpen }
        let opaque = full.map(ImageRoute.isOpaque) ?? false
        let image: CGImage?
        var turn = 1
        var output: (width: Int, height: Int)?
        if isJPEG {
            image = CGImageSourceCreateImageAtIndex(source, index, jpegOptions(factor) as CFDictionary)
            turn = orientation
            output = target
        } else if let target {
            image = thumbnail(source, index, longSide: max(target.width, target.height))
        } else if orientation == 1 {
            image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        } else {
            image = thumbnail(source, index, longSide: Int(max(size.width, size.height)))
        }
        guard let image else { throw MacLensError.damaged }
        let upright = output ?? ((5...8).contains(turn) ? (width: image.height, height: image.width) : (width: image.width, height: image.height))
        let rendered = try ImageRoute.render(image, uprightWidth: upright.width, uprightHeight: upright.height, orientation: turn, into: request.colorSpace, opaque: opaque)
        if isJPEG, rendered === image { _ = image.dataProvider?.data }
        let status = CGImageSourceGetStatusAtIndex(source, index)
        let pixelSize = size.width > 0 && size.height > 0 ? size : CGSize(width: rendered.width, height: rendered.height)
        return DecodedImage(image: rendered, pixelSize: pixelSize, pixelsPerPoint: pixelsPerPoint(properties), isComplete: status != .statusUnexpectedEOF && status != .statusIncomplete && ImageRoute.isWhole(bytes, type: type))
    }

    enum OwnFormat {
        case qoi
        case wbmp
        case pcx
        case xbm
        case xpm
        case cut
        case svg
        case svgz
        case b64
        case xcf
        case psb
        case emf
        case fpx
        case wmf
        case wpg
        case pcd
        case raw
        case x3f
        case flif
        case jxl
    }

    private enum Unwrapped {
        case vector(Data)
        case source(CGImageSource, String, Data)
    }

    public static func stops(_ request: ImageRequest) -> Bool {
        switch ownFormat(request.url) {
        case .raw, .psb, .fpx, .xcf, .pcd, .flif, .jxl, .qoi, .pcx, .xpm, .xbm, .wbmp, .cut, .wpg, .svg, .svgz: true
        default: false
        }
    }

    static func ownFormat(_ url: URL) -> OwnFormat? {
        switch url.pathExtension.lowercased() {
        case "qoi": .qoi
        case "wbmp": .wbmp
        case "pcx": .pcx
        case "xbm": .xbm
        case "xpm": .xpm
        case "cut": .cut
        case "svg": .svg
        case "svgz": .svgz
        case "b64": .b64
        case "xcf": .xcf
        case "psb": .psb
        case "emf": .emf
        case "fpx": .fpx
        case "wmf": .wmf
        case "wpg": .wpg
        case "pcd": .pcd
        case "kdc", "mdc", "mef": .raw
        case "x3f": .x3f
        case "flif": .flif
        case "jxl" where !ImageFormats.readsJPEGXL: .jxl
        default: nil
        }
    }

    private static func readOwn(_ url: URL) throws -> Data {
        try check(url)
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotOpen)
        }
    }

    private static func companionPalette(_ url: URL) -> Data? {
        ["pal", "PAL"].lazy.compactMap { try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension($0), options: .mappedIfSafe) }.first
    }

    private static func unwrap(_ format: OwnFormat, _ data: Data) throws -> Unwrapped {
        switch format {
        case .svgz:
            return .vector(try VectorPicture.gunzip(data))
        case .b64:
            let bytes = try Base64Picture.bytes(data)
            if VectorPicture.isSVG(bytes) { return .vector(bytes) }
            let (source, type) = try open(bytes)
            return .source(source, type, bytes)
        case .raw, .x3f:
            let bytes = try RawPreview.jpeg(data)
            let (source, type) = try open(bytes)
            return .source(source, type, bytes)
        default:
            return .vector(data)
        }
    }

    private static func previewOwn(_ format: OwnFormat, _ data: Data) throws -> ImagePreview {
        let size: CGSize
        switch format {
        case .qoi:
            let header = try QOIPicture.header(data)
            size = CGSize(width: header.width, height: header.height)
        case .wbmp:
            let header = try WBMPPicture.header(data)
            size = CGSize(width: header.width, height: header.height)
        case .pcx: size = try PCXPicture.size(data)
        case .xbm: size = try XBMPicture.size(data)
        case .xpm: size = try XPMPicture.size(data)
        case .cut: size = try CUTPicture.size(data)
        case .xcf: size = try XCFPicture.size(data)
        case .psb: size = try PSBPicture.size(data)
        case .emf: size = try EMFPicture.size(data)
        case .fpx: size = try FPXPicture.size(data)
        case .wmf: size = try WMFPicture.size(data)
        case .wpg: size = try WPGPicture.size(data)
        case .pcd: size = try PCDPicture.size(data)
        case .flif: size = try FLIFPicture.size(data)
        case .jxl: size = try JXLPicture.size(data)
        case .raw: return try previewRaw(data)
        case .svg, .svgz, .b64, .x3f:
            switch try unwrap(format, data) {
            case .vector(let svg): size = try VectorPicture.size(svg)
            case .source(let source, let type, _): return preview(source, type)
            }
        }
        return ImagePreview(pixelSize: size, pageCount: 1, thumbnail: nil)
    }

    private static func decodeOwn(_ format: OwnFormat, _ request: ImageRequest) throws -> DecodedImage {
        let data = try readOwn(request.url)
        let image: CGImage
        var canvas: CGSize?
        var complete = true
        switch format {
        case .xcf:
            let picture = try XCFPicture.decode(data, fitting: request.fitting)
            image = picture.image
            canvas = picture.canvas
        case .psb:
            let picture = try PSBPicture.decode(data, fitting: request.fitting)
            image = picture.image
            canvas = picture.canvas
        case .fpx:
            let picture = try FPXPicture.decode(data, fitting: request.fitting)
            image = picture.image
            canvas = picture.canvas
        case .pcd:
            let picture = try PCDPicture.decode(data, fitting: request.fitting)
            image = picture.image
            canvas = picture.canvas
        case .flif:
            let picture = try FLIFPicture.decode(data, fitting: request.fitting)
            image = picture.image
            canvas = picture.canvas
        case .raw:
            do {
                let picture = try LibRawPicture.decode(data, fitting: request.fitting)
                image = picture.image
                canvas = picture.canvas
                complete = picture.isComplete
            } catch let failure as MacLensError where failure != .tooLarge {
                let shown = try rawFallback(failure, data) { try decode(request, $0, $1, $2, container: $3) }
                return failure == .damaged ? DecodedImage(image: shown.image, pixelSize: shown.pixelSize, pixelsPerPoint: shown.pixelsPerPoint, isComplete: false) : shown
            }
        case .emf:
            return try decodeVector(request, size: try EMFPicture.size(data)) { try EMFPicture.render(data, width: $0, height: $1, into: $2) }
        case .wmf:
            return try decodeVector(request, size: try WMFPicture.size(data)) { try WMFPicture.render(data, width: $0, height: $1, into: $2) }
        case .wpg:
            guard let bitmap = try WPGPicture.bitmap(data) else {
                return try decodeVector(request, size: try WPGPicture.size(data)) { try WPGPicture.render(data, width: $0, height: $1, into: $2) }
            }
            image = bitmap
        case .jxl: image = try JXLPicture.decode(data)
        case .qoi: image = try QOIPicture.decode(data)
        case .wbmp: image = try WBMPPicture.decode(data)
        case .pcx: image = try PCXPicture.decode(data)
        case .xbm: image = try XBMPicture.decode(data)
        case .xpm: image = try XPMPicture.decode(data)
        case .cut: image = try CUTPicture.decode(data, palette: companionPalette(request.url))
        case .svg, .svgz, .b64, .x3f:
            switch try unwrap(format, data) {
            case .vector(let svg):
                return try decodeVector(request, size: try VectorPicture.size(svg)) { try VectorPicture.render(svg, width: $0, height: $1, into: $2) }
            case .source(let source, let type, let bytes): return try decode(request, source, type, bytes)
            }
        }
        guard request.page == 0 else { throw MacLensError.cannotOpen }
        let size = canvas ?? CGSize(width: image.width, height: image.height)
        let target = request.fitting.flatMap { fitted(size, into: $0) } ?? (width: image.width, height: image.height)
        let rendered = try ImageRoute.render(image, uprightWidth: target.width, uprightHeight: target.height, orientation: 1, into: request.colorSpace)
        return DecodedImage(image: rendered, pixelSize: size, isComplete: complete)
    }

    private static func previewRaw(_ data: Data) throws -> ImagePreview {
        let size: CGSize
        do {
            size = try LibRawPicture.size(data)
        } catch let failure as MacLensError where failure != .tooLarge {
            return try rawFallback(failure, data) { source, type, _, container in preview(source, type, container: container) }
        }
        return ImagePreview(pixelSize: size, pageCount: 1, thumbnail: try? rawThumbnail(data))
    }

    private static func rawThumbnail(_ data: Data) throws -> CGImage {
        let box = CGSize(width: thumbnailSide, height: thumbnailSide)
        if case .source(let source, let type, _)? = try? unwrap(.raw, data),
           let thumbnail = preview(source, type, container: RawPreview.orientation(data)).thumbnail {
            return thumbnail
        }
        if let thumb = try LibRawPicture.thumbnail(data) { return try upright(thumb.image, orientation: thumb.orientation, into: box) }
        return try upright(LibRawPicture.decode(data, fitting: box).image, orientation: 1, into: box)
    }

    private static func rawFallback<T>(_ failure: MacLensError, _ data: Data, _ body: (CGImageSource, String, Data, Int) throws -> T) throws -> T {
        guard data.starts(with: [0x49, 0x49]) || data.starts(with: [0x4D, 0x4D]) else { throw failure }
        do {
            guard case .source(let source, let type, let bytes) = try unwrap(.raw, data) else { throw failure }
            return try body(source, type, bytes, RawPreview.orientation(data))
        } catch let second as MacLensError {
            throw failure == .damaged || second == .damaged ? MacLensError.damaged : second
        }
    }

    private static func decodeVector(
        _ request: ImageRequest, size: CGSize, render: (Int, Int, CGColorSpace) throws -> CGImage
    ) throws -> DecodedImage {
        guard request.page == 0 else { throw MacLensError.cannotOpen }
        let box = request.fitting ?? CGSize(width: maxVectorSide, height: maxVectorSide)
        guard let target = fitted(size, into: box, enlarging: request.fitting != nil),
              let space = request.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) else { throw MacLensError.damaged }
        let drawn = try render(target.width, target.height, space)
        let rendered = try ImageRoute.render(drawn, uprightWidth: target.width, uprightHeight: target.height, orientation: 1, into: request.colorSpace)
        return DecodedImage(image: rendered, pixelSize: size, isComplete: true, isVector: true)
    }

    private static let maxVectorSide: CGFloat = 16384

    static func fitted(_ size: CGSize, into box: CGSize, enlarging: Bool = false) -> (width: Int, height: Int)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let longSide = max(size.width, size.height)
        let longBox = min(size.width == longSide ? box.width : .infinity, size.height == longSide ? box.height : .infinity)
        let fittedLong = min(ceil(longSide * min(enlarging ? CGFloat.infinity : 1, box.width / size.width, box.height / size.height)), longBox)
        let side = { (length: CGFloat, limit: CGFloat) in max(1, Int(min(length == longSide ? fittedLong : (length * fittedLong / longSide).rounded(), limit))) }
        return (side(size.width, box.width), side(size.height, box.height))
    }

    private static func subsampleFactor(_ size: CGSize, _ target: (width: Int, height: Int)) -> Int? {
        let longSide = Int(max(size.width, size.height))
        let fittedLong = max(target.width, target.height)
        return [8, 4, 2].first(where: { longSide / $0 >= fittedLong })
    }

    private static func jpegOptions(_ factor: Int) -> [CFString: Any] {
        factor > 1 ? [kCGImageSourceSubsampleFactor: factor] : [:]
    }

    static func check(_ url: URL) throws {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let size: Int?
        do {
            size = try fresh.resourceValues(forKeys: [.fileSizeKey]).fileSize
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotOpen)
        }
        if size == 0 { throw MacLensError.emptyFile }
        guard FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else {
            throw MacLensError.noPermission
        }
    }

    static func open(_ url: URL) throws -> (CGImageSource, String) {
        try check(url)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw MacLensError.cannotOpen }
        return try typed(source, camera: UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true)
    }

    private static func open(_ data: Data) throws -> (CGImageSource, String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw MacLensError.cannotOpen }
        return try typed(source)
    }

    private static func typed(_ source: CGImageSource, camera: Bool = false) throws -> (CGImageSource, String) {
        guard let type = CGImageSourceGetType(source) else { throw MacLensError.unsupportedFormat }
        guard CGImageSourceGetCount(source) > 0 else {
            throw camera || UTType(type as String)?.conforms(to: .rawImage) == true ? MacLensError.unsupportedFormat : .damaged
        }
        return (source, type as String)
    }

    static func imageIndex(_ source: CGImageSource, _ type: String, page: Int) -> Int {
        type == UTType.tiff.identifier ? page : CGImageSourceGetPrimaryImageIndex(source)
    }

    static func pageCount(_ source: CGImageSource, _ type: String) -> Int {
        type == UTType.tiff.identifier ? CGImageSourceGetCount(source) : 1
    }

    private static func carriesPreviews(_ type: String) -> Bool {
        guard let type = UTType(type) else { return false }
        return [UTType.jpeg, .heic, .heif, .tiff, .rawImage].contains { type.conforms(to: $0) }
    }

    static func imageProperties(_ source: CGImageSource, _ index: Int) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
    }

    static func uprightSize(_ properties: [CFString: Any]) -> CGSize {
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        let turned = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func pixelsPerPoint(_ properties: [CFString: Any]) -> CGFloat {
        guard let width = properties[kCGImagePropertyDPIWidth] as? Double, let height = properties[kCGImagePropertyDPIHeight] as? Double else { return 1 }
        return width.rounded() == 144 && height.rounded() == 144 ? 2 : 1
    }

    static func hasPixels(_ image: CGImage) -> Bool {
        (image.dataProvider?.data).map(CFDataGetLength) ?? 0 > 0
    }

    static func thumbnail(_ source: CGImageSource, _ index: Int, longSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}

extension MacLensError {
    init(mapping error: Error, otherwise: MacLensError) {
        switch (error as? CocoaError)?.code {
        case .fileReadNoSuchFile, .fileNoSuchFile: self = .fileNotFound
        case .fileReadNoPermission: self = .noPermission
        case .fileReadTooLarge: self = .tooLarge
        default: self = otherwise
        }
    }
}
