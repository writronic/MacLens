import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MacLensInterface
import UniformTypeIdentifiers

struct MetadataWriter: Sendable {
    let limit: Duration
    let step: Duration
    let replace: @Sendable (URL, URL) throws -> Void

    static let swap: @Sendable (URL, URL) throws -> Void = { original, staged in
        var status = stat()
        guard lstat(original.path(percentEncoded: false), &status) == 0 else { throw MacLensError(writingErrno: errno) }
        guard status.st_nlink > 1 else {
            try PictureWriter.keepingQuarantine(of: original) { _ = try FileManager.default.replaceItemAt(original, withItemAt: staged) }
            return
        }
        let before = try Data(contentsOf: original)
        do {
            try Data(contentsOf: staged).write(to: original)
        } catch {
            try? before.write(to: original)
            throw error
        }
    }

    static let writableCamera: Set<CameraField> = [
        .make, .model, .lensMake, .lensModel, .exposureTime, .fNumber, .maxAperture, .exposureBias, .exposureProgram, .isoSpeed,
        .focalLength, .focalLength35mm, .digitalZoom, .meteringMode, .flashEnergy, .lightSource, .whiteBalance, .contrast,
        .saturation, .sharpness, .brightness,
    ]

    enum Kind {
        case text, number, code, version
    }

    static func tag(_ field: CameraField) -> (dictionary: CFString, key: CFString, kind: Kind) {
        let tiff = kCGImagePropertyTIFFDictionary, exif = kCGImagePropertyExifDictionary
        switch field {
        case .make: return (tiff, kCGImagePropertyTIFFMake, .text)
        case .model: return (tiff, kCGImagePropertyTIFFModel, .text)
        case .lensMake: return (exif, kCGImagePropertyExifLensMake, .text)
        case .lensModel: return (exif, kCGImagePropertyExifLensModel, .text)
        case .exposureTime: return (exif, kCGImagePropertyExifExposureTime, .number)
        case .fNumber: return (exif, kCGImagePropertyExifFNumber, .number)
        case .maxAperture: return (exif, kCGImagePropertyExifMaxApertureValue, .number)
        case .exposureBias: return (exif, kCGImagePropertyExifExposureBiasValue, .number)
        case .exposureProgram: return (exif, kCGImagePropertyExifExposureProgram, .code)
        case .isoSpeed: return (exif, kCGImagePropertyExifISOSpeedRatings, .number)
        case .focalLength: return (exif, kCGImagePropertyExifFocalLength, .number)
        case .focalLength35mm: return (exif, kCGImagePropertyExifFocalLenIn35mmFilm, .number)
        case .digitalZoom: return (exif, kCGImagePropertyExifDigitalZoomRatio, .number)
        case .meteringMode: return (exif, kCGImagePropertyExifMeteringMode, .code)
        case .flash: return (exif, kCGImagePropertyExifFlash, .code)
        case .flashEnergy: return (exif, kCGImagePropertyExifFlashEnergy, .number)
        case .lightSource: return (exif, kCGImagePropertyExifLightSource, .code)
        case .whiteBalance: return (exif, kCGImagePropertyExifWhiteBalance, .code)
        case .contrast: return (exif, kCGImagePropertyExifContrast, .code)
        case .saturation: return (exif, kCGImagePropertyExifSaturation, .code)
        case .sharpness: return (exif, kCGImagePropertyExifSharpness, .code)
        case .brightness: return (exif, kCGImagePropertyExifBrightnessValue, .number)
        case .colorSpace: return (exif, kCGImagePropertyExifColorSpace, .code)
        case .compression: return (tiff, kCGImagePropertyTIFFCompression, .code)
        case .compressedBitsPerPixel: return (exif, kCGImagePropertyExifCompressedBitsPerPixel, .number)
        case .photometricInterpretation: return (tiff, kCGImagePropertyTIFFPhotometricInterpretation, .code)
        case .resolutionUnit: return (tiff, kCGImagePropertyTIFFResolutionUnit, .code)
        case .exifVersion: return (exif, kCGImagePropertyExifVersion, .version)
        }
    }

    static func path(_ field: MetadataText) -> String {
        switch field {
        case .title: "dc:title"
        case .subject: "photoshop:Headline"
        case .authors: "dc:creator"
        case .copyright: "dc:rights"
        case .software: "xmp:CreatorTool"
        case .comment: "dc:description"
        }
    }

    static func isRaw(_ url: URL) -> Bool {
        switch ImageLoader.ownFormat(url) {
        case .raw, .x3f: true
        default: UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true
        }
    }

    static func sidecar(of url: URL) -> URL {
        let own = url.appendingPathExtension("xmp")
        guard isRaw(url), FileManager.default.fileExists(atPath: own.path(percentEncoded: false)) || hasTwin(url) else {
            return url.deletingPathExtension().appendingPathExtension("xmp")
        }
        return own
    }

    static func existingSidecar(of url: URL) -> URL? {
        guard isRaw(url) else { return nil }
        return [url.appendingPathExtension("xmp"), url.deletingPathExtension().appendingPathExtension("xmp")].first {
            FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
        }
    }

    static func hasTwin(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.contains { name in
            let other = folder.appending(component: name)
            return name.caseInsensitiveCompare(url.lastPathComponent) != .orderedSame
                && other.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(base) == .orderedSame && isRaw(other)
        }
    }

    static func sidecarMetadata(_ url: URL) -> CGImageMetadata? {
        guard let sidecar = existingSidecar(of: url), let data = try? Data(contentsOf: sidecar) else { return nil }
        return CGImageMetadataCreateFromXMPData(data as CFData)
    }

    static func writes(_ url: URL, _ source: CGImageSource?) -> MetadataWrites {
        if isRaw(url) { return [.xmp, .removeAll] }
        guard let source, let type = CGImageSourceGetType(source) else { return [] }
        switch type as String {
        case UTType.jpeg.identifier: return [.xmp, .exif, .removeAll, .removeLocation]
        case UTType.tiff.identifier: return [.xmp, .removeAll, .removeLocation]
        case "com.adobe.photoshop-image", UTType.heic.identifier, UTType.heif.identifier: return [.xmp, .removeLocation]
        case UTType.png.identifier:
            let xmp = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap { CGImageMetadataCopyTagWithPath($0, nil, "iio:hasXMP" as CFString) }
            return xmp == nil ? [] : [.xmp]
        default: return []
        }
    }

    static func needs(_ change: MetadataChange) -> MetadataWrites {
        switch change {
        case .rating, .text: .xmp
        case .dateTaken, .camera: .exif
        case .removeAll: .removeAll
        case .removeLocation: .removeLocation
        case .created, .modified, .accessed, .tags: []
        }
    }
}

extension MetadataWriter {
    func write(_ change: MetadataChange, to link: URL, flags: URLResourceValues) async throws {
        let url = Self.isRaw(link) ? link : link.resolvingSymlinksInPath()
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        guard Self.writes(url, source).contains(Self.needs(change)) else { throw MacLensError.formatCannotStore }
        let edits = try Self.edits(change)
        if flags.volumeIsReadOnly == true { throw MacLensError.readOnlyVolume }
        let target = Self.isRaw(url) ? Self.sidecar(of: url) : url
        if (try? target.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true { throw MacLensError.fileLocked }
        let manager = FileManager.default
        guard manager.isWritableFile(atPath: url.deletingLastPathComponent().path(percentEncoded: false)),
              !manager.fileExists(atPath: target.path(percentEncoded: false)) || manager.isWritableFile(atPath: target.path(percentEncoded: false))
        else { throw MacLensError.noPermission }
        if Self.isRaw(url) {
            let seed = Self.existingSidecar(of: url)
            try await coordinating(target) { try Self.writeSidecar(change, edits, $0, seed: seed) }
            return
        }
        let folder: URL
        do {
            folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        } catch {
            throw MacLensError(writing: error)
        }
        defer { try? manager.removeItem(at: folder) }
        let staged = folder.appending(component: url.lastPathComponent)
        try await coordinating(url) { file in
            try? manager.removeItem(at: staged)
            try Self.stage(change, edits, from: file, to: staged)
            try replace(file, staged)
        }
    }

    struct Edits {
        var xmp: [(path: String, value: CFTypeRef)] = []
        var properties: [(dictionary: CFString, key: CFString, value: CFTypeRef)] = []
    }

    static func edits(_ change: MetadataChange) throws -> Edits {
        var edits = Edits()
        switch change {
        case .rating(let stars):
            guard (0 ... 5).contains(stars) else { throw MacLensError.formatCannotStore }
            edits.xmp = [("xmp:Rating", stars as CFNumber)]
        case .text(let field, let text):
            edits.xmp = [(path(field), text as CFString)]
        case .dateTaken(let date):
            let text: CFTypeRef = try date.map { try stamp($0) as CFString } ?? kCFNull
            edits.properties = [
                (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal, text),
                (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFDateTime, text),
            ]
        case .camera(let field, let value):
            guard writableCamera.contains(field) else { throw MacLensError.formatCannotStore }
            let tag = tag(field)
            let encoded = try encode(value, as: tag.kind)
            if field == .isoSpeed {
                let iso = encoded is NSNull ? encoded : [encoded] as CFArray
                edits.properties = [(tag.dictionary, tag.key, iso)]
                edits.xmp = [("exifEX:PhotographicSensitivity", encoded)]
            } else {
                edits.properties = [(tag.dictionary, tag.key, encoded)]
            }
        case .removeLocation, .removeAll, .created, .modified, .accessed, .tags:
            break
        }
        return edits
    }

    static func stamp(_ date: DateComponents) throws -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let year = date.year, let month = date.month, let day = date.day, let hour = date.hour, let minute = date.minute,
              let second = date.second, (1 ... 9999).contains(year), date.isValidDate(in: calendar)
        else { throw MacLensError.formatCannotStore }
        return String(format: "%04d:%02d:%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
    }

    static func encode(_ value: MetadataValue?, as kind: Kind) throws -> CFTypeRef {
        switch (kind, value) {
        case (_, nil): return kCFNull
        case (.text, .text(let text)): return text as CFString
        case (.code, .code(let code)): return code as CFNumber
        case (.number, .number(let number)):
            guard number.isFinite, abs(number) < 1_000_000_000 else { throw MacLensError.formatCannotStore }
            return number == number.rounded() ? Int(number) as CFNumber : rational(number) as CFString
        default: throw MacLensError.formatCannotStore
        }
    }

    static func rational(_ value: Double) -> String {
        var (numerator, previousNumerator, denominator, previousDenominator) = (1, 0, 0, 1)
        var rest = abs(value)
        for _ in 0 ..< 32 {
            let whole = Int(rest.rounded(.down))
            let next = (whole * numerator + previousNumerator, whole * denominator + previousDenominator)
            guard next.1 <= 1_000_000 else { break }
            (previousNumerator, numerator, previousDenominator, denominator) = (numerator, next.0, denominator, next.1)
            let fraction = rest - Double(whole)
            guard fraction > 1e-12 else { break }
            rest = 1 / fraction
        }
        return "\(value < 0 ? "-" : "")\(numerator)/\(denominator)"
    }
}

extension MetadataWriter {
    static func stage(_ change: MetadataChange, _ edits: Edits, from file: URL, to staged: URL) throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let type = CGImageSourceGetType(source) else {
            throw MacLensError.fileNotFound
        }
        let movie = try MotionPhotoFinder.trailerStart(of: file)
        let metadata = CGImageMetadataCreateMutable()
        var options: [CFString: Any] = [kCGImageDestinationMergeMetadata: true]
        for edit in edits.xmp { CGImageMetadataSetValueWithPath(metadata, nil, edit.path as CFString, edit.value) }
        for edit in edits.properties { CGImageMetadataSetValueMatchingImageProperty(metadata, edit.dictionary, edit.key, edit.value) }
        switch change {
        case .text(.comment, _) where type as String == UTType.jpeg.identifier:
            CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyExifDictionary, kCGImagePropertyExifUserComment, kCFNull)
        case .text(.subject, let text) where text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            CGImageMetadataSetValueWithPath(metadata, nil, "Iptc4xmpExt:Headline" as CFString, kCFNull)
        case .removeLocation:
            options[kCGImageMetadataShouldExcludeGPS] = true
        case .removeAll:
            options[kCGImageMetadataShouldExcludeGPS] = true
            if let present = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                CGImageMetadataEnumerateTagsUsingBlock(present, nil, nil) { path, _ in
                    if path as String != "tiff:Orientation" { CGImageMetadataSetValueWithPath(metadata, nil, path, kCFNull) }
                    return true
                }
            }
        default:
            break
        }
        options[kCGImageDestinationMetadata] = metadata
        try PictureWriter.encoding(type, count: CGImageSourceGetCount(source), to: staged, otherwise: .cannotChangeFile) { destination in
            var failure: Unmanaged<CFError>?
            let copied: Bool
            if case .removeAll = change, type as String == UTType.tiff.identifier {
                let stripped: [CFString: CFTypeRef] = [
                    kCGImagePropertyTIFFDictionary: kCFNull, kCGImagePropertyExifDictionary: kCFNull,
                    kCGImagePropertyGPSDictionary: kCFNull, kCGImagePropertyIPTCDictionary: kCFNull,
                ]
                for index in 0 ..< CGImageSourceGetCount(source) { CGImageDestinationAddImageFromSource(destination, source, index, stripped as CFDictionary) }
                copied = CGImageDestinationFinalize(destination)
            } else {
                copied = CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &failure)
            }
            guard copied else { throw failure.map { MacLensError(writing: $0.takeRetainedValue()) } ?? MacLensError.cannotChangeFile }
        }
        guard let written = CGImageSourceCreateWithURL(staged as CFURL, nil), keeps(source, written), took(change, written, staged) else {
            throw MacLensError.formatCannotStore
        }
        if let movie { try PictureWriter.append(Data(contentsOf: file, options: .mappedIfSafe), from: movie, to: staged) }
    }

    static func keeps(_ source: CGImageSource, _ written: CGImageSource) -> Bool {
        let types = [kCGImageAuxiliaryDataTypeDisparity, kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypePortraitEffectsMatte, kCGImageAuxiliaryDataTypeHDRGainMap]
        let shape = { (image: CGImageSource) in
            (0 ..< CGImageSourceGetCount(image)).map { index in
                [ImageLoader.imageProperties(image, index)[kCGImagePropertyProfileName] as? String ?? ""]
                    + types.map { CGImageSourceCopyAuxiliaryDataInfoAtIndex(image, index, $0) == nil ? "" : $0 as String }
            }
        }
        return shape(source) == shape(written)
    }

    static func took(_ change: MetadataChange, _ written: CGImageSource, _ file: URL) -> Bool {
        let properties = ImageLoader.imageProperties(written, 0)
        let xmp = CGImageSourceCopyMetadataAtIndex(written, 0, nil)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        switch change {
        case .rating(let stars):
            return MetadataEditor.xmpText(xmp, "xmp:Rating").flatMap { Int($0) } == stars
        case .text(let field, let text):
            let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return MetadataEditor.text(properties, xmp, raw: MetadataEditor.rawFields(file))[field] == (wanted.isEmpty ? nil : wanted)
        case .dateTaken(let date):
            return exif[kCGImagePropertyExifDateTimeOriginal] as? String == date.flatMap { try? stamp($0) }
        case .camera(let field, let value):
            switch (MetadataEditor.camera(field, tiff: tiff, exif: exif), value) {
            case (.number(let read), .number(let wanted)): return abs(read - wanted) <= 1e-6 * max(1, abs(wanted))
            case (let read, let wanted): return read == wanted
            }
        case .removeLocation:
            return properties[kCGImagePropertyGPSDictionary] == nil
        case .removeAll:
            return properties[kCGImagePropertyGPSDictionary] == nil && MetadataEditor.xmpText(xmp, "xmp:Rating") == nil
        case .created, .modified, .accessed, .tags:
            return true
        }
    }
}

extension MetadataWriter {
    final class Coordinator: @unchecked Sendable {
        let coordinator = NSFileCoordinator()
    }

    func coordinating(_ url: URL, _ body: (URL) throws -> Void) async throws {
        let deadline = ContinuousClock.now + limit
        while true {
            do {
                return try await Self.coordinate(url, until: deadline, body)
            } catch {
                let mapped = error as? MacLensError ?? MacLensError(writing: error)
                guard mapped == .fileBusy, ContinuousClock.now + step <= deadline else { throw mapped }
                try await Task.sleep(for: step)
            }
        }
    }

    static func coordinate(_ url: URL, reading source: URL? = nil, until deadline: ContinuousClock.Instant, _ body: (URL) throws -> Void) async throws {
        let wrapper = Coordinator()
        let timer = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            wrapper.coordinator.cancel()
        }
        defer { timer.cancel() }
        var failure: (any Error)?
        var coordination: NSError?
        func access(_ file: URL) {
            do {
                try body(file)
            } catch {
                failure = error
            }
        }
        if let source {
            wrapper.coordinator.coordinate(readingItemAt: source, options: [], writingItemAt: url, options: .forReplacing, error: &coordination) { _, file in access(file) }
        } else {
            wrapper.coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordination) { access($0) }
        }
        if let failure { throw failure }
        guard let coordination else { return }
        throw coordination.domain == NSCocoaErrorDomain && coordination.code == NSUserCancelledError
            ? MacLensError.fileBusy : MacLensError(writing: coordination)
    }

    static func writeSidecar(_ change: MetadataChange, _ edits: Edits, _ file: URL, seed: URL?) throws {
        let manager = FileManager.default
        let exists = manager.fileExists(atPath: file.path(percentEncoded: false))
        if case .removeAll = change {
            guard exists else { return }
            do {
                try manager.removeItem(at: file)
            } catch {
                throw MacLensError(writing: error)
            }
            return
        }
        let metadata: CGMutableImageMetadata
        if let source = exists ? file : seed {
            let data: Data
            do {
                data = try Data(contentsOf: source)
            } catch {
                throw MacLensError(mapping: error, otherwise: .cannotChangeFile)
            }
            guard let present = CGImageMetadataCreateFromXMPData(data as CFData), let copy = CGImageMetadataCreateMutableCopy(present) else {
                throw MacLensError.cannotChangeFile
            }
            metadata = copy
        } else {
            metadata = CGImageMetadataCreateMutable()
        }
        for edit in edits.xmp {
            guard CGImageMetadataSetValueWithPath(metadata, nil, edit.path as CFString, edit.value) else { throw MacLensError.formatCannotStore }
        }
        guard let data = CGImageMetadataCreateXMPData(metadata, nil) as Data? else { throw MacLensError.cannotChangeFile }
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            throw MacLensError(writing: error)
        }
    }
}
