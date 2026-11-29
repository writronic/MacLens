import CoreGraphics
import CoreImage
import CoreVideo
import Darwin
import Foundation
import ImageIO
import MacLensInterface
import os
import UniformTypeIdentifiers

enum PictureWriter {
    static let log = Logger(subsystem: "com.writronic.maclens", category: "save")

    struct Frame {
        let image: CGImage
        let properties: [CFString: Any]
        let metadata: CGImageMetadata?
        var auxiliary: (type: CFString, info: [CFString: Any])?
    }

    static let lossless: Set<String> = [UTType.jpeg.identifier, UTType.heic.identifier, UTType.tiff.identifier]

    static func writable() -> [PictureFormat] {
        let types = imageIOTypes()
        return PictureFormat.allCases.filter { types.contains($0.rawValue) || $0 == .webp || $0 == .jpegXL }
    }

    static func imageIOTypes() -> [String] {
        CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
    }

    static func save(
        _ source: PictureSource, edit: PictureEdit, as format: PictureFormat, quality: Double, to destination: URL, editor: PictureEditor, keeping kept: KeptMetadata?
    ) async throws -> SavedPicture {
        guard writable().contains(format) else { throw MacLensError.cannotSave }
        var read: URL?
        if case .file(let url) = source, url.standardizedFileURL.path != destination.standardizedFileURL.path { read = url }
        return try await stage(destination, reading: read, editor: editor) { staged in
            switch source {
            case .image(let picture):
                let image = try EditPipeline.edited(picture, edit: edit, context: editor.context)
                try write(1, container: [:], as: format, quality: quality, to: staged) { _ in
                    Frame(image: image, properties: upright(kept?.properties ?? [:], image), metadata: metadata(kept?.metadata, image))
                }
            case .file(let url):
                try encode(url, edit: edit, as: format, quality: quality, to: staged, context: editor.context)
            }
        }
    }

    static func stage(_ destination: URL, reading source: URL? = nil, editor: PictureEditor, _ write: (URL) throws -> Void) async throws -> SavedPicture {
        var backup: URL?
        try await MetadataWriter.coordinate(destination.resolvingSymlinksInPath(), reading: source, until: ContinuousClock.now + editor.waits) { file in
            backup = try replace(file, editor: editor, with: write)
        }
        return SavedPicture(url: destination, backup: backup)
    }

    static func replace(
        _ destination: URL, editor: PictureEditor,
        replacing: (URL, URL) throws -> Void = { _ = try FileManager.default.replaceItemAt($0, withItemAt: $1, backupItemName: nil, options: []) },
        with write: (URL) throws -> Void
    ) throws -> URL? {
        let manager = FileManager.default
        let folder = try replacementFolder(near: destination)
        defer { try? manager.removeItem(at: folder) }
        let staged = folder.appending(component: destination.lastPathComponent)
        try write(staged)
        try Task.checkCancellation()
        guard manager.fileExists(atPath: destination.path(percentEncoded: false)) else {
            try manager.moveItem(at: staged, to: destination)
            return nil
        }
        let kept = try replacementFolder(near: destination)
        let backup = kept.appending(component: destination.lastPathComponent)
        do {
            try manager.copyItem(at: destination, to: backup)
        } catch {
            discard(kept, holding: backup)
            throw MacLensError(saving: error)
        }
        do {
            try keepingQuarantine(of: destination) { try replacing(destination, staged) }
        } catch {
            if manager.contentsEqual(atPath: destination.path(percentEncoded: false), andPath: backup.path(percentEncoded: false)) {
                discard(kept, holding: backup)
            } else {
                restore(backup, to: destination, after: error)
            }
            throw MacLensError(saving: error)
        }
        editor.keep(kept)
        return backup
    }

    private static func discard(_ kept: URL, holding backup: URL) {
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: backup.path(percentEncoded: false))
        try? FileManager.default.removeItem(at: kept)
    }

    private static func restore(_ backup: URL, to destination: URL, after error: any Error) {
        log.error("A replace failed and moved the original away: \(String(describing: error))")
        do {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: backup.path(percentEncoded: false))
            try BatchResizer.keep(backup, in: destination.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: backup.deletingLastPathComponent())
        } catch {
            log.error("Could not put the original back beside its file: \(String(describing: error))")
        }
    }

    static func keepingQuarantine(of url: URL, _ replace: () throws -> Void) rethrows {
        let path = url.path(percentEncoded: false)
        let length = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0)
        var quarantine = [UInt8](repeating: 0, count: max(length, 0))
        let flagged = length > 0 && getxattr(path, "com.apple.quarantine", &quarantine, length, 0, 0) == length
        try replace()
        if flagged { _ = setxattr(path, "com.apple.quarantine", quarantine, length, 0, 0) }
    }

    static func replacementFolder(near url: URL) throws -> URL {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url.deletingLastPathComponent(), create: true)
    }
}

extension PictureWriter {
    static func encode(_ url: URL, edit: PictureEdit, as format: PictureFormat, quality: Double, to staged: URL, context: () -> CIContext) throws {
        try ImageLoader.check(url)
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), let type = CGImageSourceGetType(source) as String?,
              CGImageSourceGetCount(source) > 0, ImageRoute.isWhole(bytes, type: type)
        else { throw MacLensError.cannotSave }
        if edit.onlyPage == nil, format == .jpegXL, type == format.rawValue, JXLWriter.isAnimated(bytes) { throw MacLensError.cannotSave }
        let frames = UTType(type)?.conforms(to: .jpeg) == true ? 1 : CGImageSourceGetCount(source)
        let sameCoding = type == format.rawValue && !edit.reencodes
        let quality = sameCoding && (format == .webp && WebPWriter.isLossless(bytes) || format == .jpegXL && JXLWriter.isLossless(bytes)) ? 1 : quality
        let reshaped = edit.crop != nil || edit.size != nil || edit.adjustments != Adjustments()
        if frames > 1, edit.onlyPage == nil {
            let page = ImageLoader.pageCount(source, type) > 1 ? edit.editedPage : nil
            guard !reshaped, format.rawValue == type, page.map({ (0 ..< frames).contains($0) }) ?? true else { throw MacLensError.cannotSave }
            try write(frames, container: container(source), as: format, quality: quality, to: staged) { index in
                let picture = try decoded(source, index)
                let present = CGImageSourceCopyMetadataAtIndex(source, index, nil)
                guard page == nil || page == index else { return Frame(image: picture, properties: ImageLoader.imageProperties(source, index), metadata: present) }
                let image = try EditPipeline.edited(picture, orientation: orientation(source, index), edit: edit, context: context)
                return Frame(image: image, properties: upright(ImageLoader.imageProperties(source, index), image), metadata: metadata(present, image))
            }
            return
        }
        let index = edit.onlyPage.map { ImageLoader.imageIndex(source, type, page: $0) } ?? CGImageSourceGetPrimaryImageIndex(source)
        let picture = try decoded(source, index)
        let trailer = try frames == 1 && type == format.rawValue ? MotionPhotoFinder.trailerStart(of: url) : nil
        if frames == 1, !reshaped, !edit.reencodes, format.rawValue == type, lossless.contains(type), copied(source, index, edit: edit, type: type, to: staged) {
            return try append(bytes, from: trailer, to: staged)
        }
        let image = try EditPipeline.edited(picture, orientation: orientation(source, index), edit: edit, context: context)
        let properties = upright(ImageLoader.imageProperties(source, index), image)
        let map = [PictureFormat.heic, .jpeg].contains(format) ? gainMap(source, index, of: picture, edit: edit, context: context) : nil
        try write(1, container: [:], as: format, quality: quality, to: staged) { _ in
            Frame(image: image, properties: properties, metadata: metadata(CGImageSourceCopyMetadataAtIndex(source, index, nil), image), auxiliary: map)
        }
        try append(bytes, from: trailer, to: staged)
    }

    static func append(_ bytes: Data, from start: UInt64?, to staged: URL) throws {
        guard let start else { return }
        let trailer = bytes.dropFirst(Int(start))
        guard !trailer.isEmpty else { return }
        do {
            let output = try FileHandle(forUpdating: staged)
            defer { try? output.close() }
            let end = try output.seekToEnd()
            let probe = min(trailer.count, 64 << 10)
            if end >= UInt64(probe) {
                try output.seek(toOffset: end - UInt64(probe))
                if try output.read(upToCount: probe) == trailer.suffix(probe) { return }
                try output.seekToEnd()
            }
            for offset in stride(from: trailer.startIndex, to: trailer.endIndex, by: 4 << 20) {
                try Task.checkCancellation()
                try output.write(contentsOf: trailer[offset ..< min(offset + (4 << 20), trailer.endIndex)])
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            throw MacLensError(saving: error)
        }
    }

    static func gainMap(_ source: CGImageSource, _ index: Int, of picture: CGImage, edit: PictureEdit, context: () -> CIContext) -> (type: CFString, info: [CFString: Any])? {
        guard let type = KitAvailability.gainMapTypes.first(where: { CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, $0 as CFString) != nil }),
              var info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, type as CFString) as? [CFString: Any],
              let data = info[kCGImageAuxiliaryDataInfoData] as? Data,
              var description = info[kCGImageAuxiliaryDataInfoDataDescription] as? [String: Any],
              description["PixelFormat"] as? UInt32 == kCVPixelFormatType_OneComponent8,
              let width = description["Width"] as? Int, let height = description["Height"] as? Int, let stride = description["BytesPerRow"] as? Int,
              width > 0, height > 0, stride >= width, data.count >= stride * height, let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let gray = [UInt8](data)
        var rgb = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            for column in 0 ..< width {
                for channel in 0 ..< 3 { rgb[(row * width + column) * 4 + channel] = gray[row * stride + column] }
            }
        }
        var shape = PictureEdit()
        shape.crop = edit.crop
        shape.size = edit.size
        shape.quarterTurns = edit.quarterTurns
        shape.flipped = edit.flipped
        let start = orientation(source, index)
        let ratio = CGSize(width: CGFloat(width) / CGFloat(picture.width), height: CGFloat(height) / CGFloat(picture.height))
        let scale = (5 ... 8).contains(start) ? CGSize(width: ratio.height, height: ratio.width) : ratio
        let info8 = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let provider = CGDataProvider(data: Data(rgb) as CFData),
              let map = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: info8,
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let edited = try? EditPipeline.edited(map, orientation: start, edit: shape, scale: scale, context: context),
              let drawn = CGContext(
                  data: nil, width: edited.width, height: edited.height, bitsPerComponent: 8, bytesPerRow: edited.width * 4, space: space, bitmapInfo: info8.rawValue
              )
        else { return nil }
        drawn.draw(edited, in: CGRect(x: 0, y: 0, width: edited.width, height: edited.height))
        guard let pixels = drawn.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        description["Width"] = edited.width
        description["Height"] = edited.height
        description["BytesPerRow"] = edited.width
        info[kCGImageAuxiliaryDataInfoData] = Data((0 ..< edited.width * edited.height).map { pixels[$0 * 4] })
        info[kCGImageAuxiliaryDataInfoDataDescription] = description
        return (type as CFString, info)
    }

    static func copied(_ source: CGImageSource, _ index: Int, edit: PictureEdit, type: String, to staged: URL) -> Bool {
        let start = ImageLoader.imageProperties(source, index)[kCGImagePropertyOrientation] as? Int ?? 1
        let turned = EditPipeline.orientation(start, turns: edit.quarterTurns, flipped: edit.flipped)
        errno = 0
        if let destination = CGImageDestinationCreateWithURL(staged as CFURL, type as CFString, 1, nil),
           CGImageDestinationCopyImageSource(destination, source, [kCGImageDestinationOrientation: turned] as CFDictionary, nil),
           MacLensError(afterFailedWrite: .cannotSave) != .diskFull {
            return true
        }
        try? FileManager.default.removeItem(at: staged)
        return false
    }

    static func write(
        _ count: Int, container: [CFString: Any], as format: PictureFormat, quality: Double, to url: URL, frame: (Int) throws -> Frame
    ) throws {
        if !imageIOTypes().contains(format.rawValue) {
            switch format {
            case .webp: return try WebPWriter.write(count, container: container, quality: min(max(quality, 0), 1), to: url, frame: frame)
            case .jpegXL: return try JXLWriter.write(count, quality: min(max(quality, 0), 1), to: url, frame: frame)
            default: break
            }
        }
        try encoding(format.rawValue as CFString, count: count, to: url, otherwise: .cannotSave) { destination in
            if !container.isEmpty { CGImageDestinationSetProperties(destination, container as CFDictionary) }
            for index in 0 ..< count {
                let frame = try frame(index)
                var properties = frame.properties
                properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1)
                CGImageDestinationAddImageAndMetadata(destination, frame.image, frame.metadata, properties as CFDictionary)
                if let auxiliary = frame.auxiliary { CGImageDestinationAddAuxiliaryDataInfo(destination, auxiliary.type, auxiliary.info as CFDictionary) }
            }
            guard CGImageDestinationFinalize(destination) else { throw MacLensError.cannotSave }
        }
    }

    static func encoding(_ type: CFString, count: Int, to url: URL, otherwise: MacLensError, _ body: (CGImageDestination) throws -> Void) throws {
        let path = url.path(percentEncoded: false)
        let file = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        guard file >= 0 else { throw MacLensError(afterFailedWrite: otherwise) }
        let sink = FileSink(file)
        let finished = Result {
            guard let consumer = sink.consumer(), let destination = CGImageDestinationCreateWithDataConsumer(consumer, type, count, nil) else { throw otherwise }
            try body(destination)
        }
        let closed = close(file) == 0 ? 0 : errno
        let code = sink.failure != 0 ? sink.failure : closed
        if case .success = finished, code == 0 { return }
        unlink(path)
        if case .failure(let error) = finished, code == 0 { throw error }
        throw MacLensError(writingErrno: code) == .diskFull ? MacLensError.diskFull : otherwise
    }

    final class FileSink {
        let file: Int32
        var failure: Int32 = 0

        init(_ file: Int32) { self.file = file }

        func consumer() -> CGDataConsumer? {
            var callbacks = CGDataConsumerCallbacks(putBytes: { info, buffer, count in
                guard let info else { return 0 }
                let sink = Unmanaged<FileSink>.fromOpaque(info).takeUnretainedValue()
                var done = 0
                while done < count, sink.failure == 0 {
                    let wrote = Darwin.write(sink.file, buffer + done, count - done)
                    if wrote > 0 { done += wrote } else if errno != EINTR { sink.failure = wrote < 0 ? errno : EIO }
                }
                return done
            }, releaseConsumer: { info in
                if let info { Unmanaged<FileSink>.fromOpaque(info).release() }
            })
            return CGDataConsumer(info: Unmanaged.passRetained(self).toOpaque(), cbks: &callbacks)
        }
    }

    static func decoded(_ source: CGImageSource, _ index: Int) throws -> CGImage {
        let size = ImageLoader.uprightSize(ImageLoader.imageProperties(source, index))
        guard size.width * size.height <= CGFloat(RasterPicture.maxPixels),
              let image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw MacLensError.cannotSave }
        let status = CGImageSourceGetStatusAtIndex(source, index)
        guard status != .statusUnexpectedEOF, status != .statusIncomplete else { throw MacLensError.cannotSave }
        return image
    }

    static func orientation(_ source: CGImageSource, _ index: Int) -> Int32 {
        Int32(ImageLoader.imageProperties(source, index)[kCGImagePropertyOrientation] as? Int ?? 1)
    }

    static func upright(_ properties: [CFString: Any], _ image: CGImage) -> [CFString: Any] {
        var properties = properties
        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyPixelWidth] = image.width
        properties[kCGImagePropertyPixelHeight] = image.height
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = image.width
            exif[kCGImagePropertyExifPixelYDimension] = image.height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        return properties
    }

    static func metadata(_ present: CGImageMetadata?, _ image: CGImage) -> CGImageMetadata? {
        guard let present, let metadata = CGImageMetadataCreateMutableCopy(present) else { return nil }
        CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Orientation" as CFString, 1 as CFNumber)
        for (path, value) in [("exif:PixelXDimension", image.width), ("exif:PixelYDimension", image.height)]
            where CGImageMetadataCopyTagWithPath(metadata, nil, path as CFString) != nil {
            CGImageMetadataSetValueWithPath(metadata, nil, path as CFString, value as CFNumber)
        }
        return metadata
    }

    static func container(_ source: CGImageSource) -> [CFString: Any] {
        let all = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] ?? [:]
        let loops = [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFLoopCount), (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGLoopCount),
                     (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSLoopCount), (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPLoopCount)]
        var kept: [CFString: Any] = [:]
        for (dictionary, key) in loops {
            if let value = (all[dictionary] as? [CFString: Any])?[key] { kept[dictionary] = [key: value] }
        }
        return kept
    }
}
