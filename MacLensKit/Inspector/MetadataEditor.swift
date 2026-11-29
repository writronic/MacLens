import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MacLensInterface
import UniformTypeIdentifiers

public struct MetadataEditor: MetadataEditing {
    private let writer: MetadataWriter

    public init() {
        self.init(limit: .seconds(3), step: .milliseconds(50))
    }

    init(limit: Duration, step: Duration, replace: @escaping @Sendable (URL, URL) throws -> Void = MetadataWriter.swap) {
        writer = MetadataWriter(limit: limit, step: step, replace: replace)
    }

    public func info(for url: URL) async throws -> PictureInfo {
        try await Self.read(url)
    }

    public func apply(_ change: MetadataChange, to url: URL) async throws {
        try await Self.write(change, to: url, writer: writer)
    }

    @concurrent
    private static func read(_ url: URL) async throws -> PictureInfo {
        var url = url
        url.removeAllCachedResourceValues()
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .contentAccessDateKey, .contentTypeKey])
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotReadInfo)
        }
        guard FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else { throw MacLensError.noPermission }
        var info = PictureInfo(
            typeIdentifier: values.contentType?.identifier ?? "", fileSize: Int64(values.fileSize ?? 0),
            created: values.creationDate, modified: values.contentModificationDate, accessed: values.contentAccessDate,
            pixelSize: .zero, dpi: nil, colorModel: nil, profileName: nil, bitDepth: nil, rating: 0, text: [:], dateTaken: nil,
            camera: [:], location: nil, tags: FinderTags.tags(of: url).map { FinderTag(name: $0.name, color: $0.color) }, writes: []
        )
        let opened = CGImageSourceCreateWithURL(url as CFURL, nil)
        info.writes = MetadataWriter.writes(url, opened)
        guard let source = opened, let type = CGImageSourceGetType(source), CGImageSourceGetCount(source) > 0 else {
            if VideoFormats.isListedVideo(url) { return info }
            guard ImageFormats.isImage(url), let size = try? await ImageLoader().preview(url).pixelSize else { throw MacLensError.cannotReadInfo }
            info.pixelSize = size
            exposure(embedded(url), into: &info)
            return sidecar(info, url)
        }
        if !MetadataWriter.isRaw(url) { info.typeIdentifier = type as String }
        let index = ImageLoader.imageIndex(source, type as String, page: 0)
        let properties = ImageLoader.imageProperties(source, index)
        let xmp = CGImageSourceCopyMetadataAtIndex(source, index, nil)
        info.pixelSize = ImageLoader.uprightSize(properties)
        if ImageLoader.ownFormat(url) == .raw, let size = try? await ImageLoader().preview(url).pixelSize { info.pixelSize = size }
        if let width = properties[kCGImagePropertyDPIWidth] as? Double, let height = properties[kCGImagePropertyDPIHeight] as? Double {
            info.dpi = CGSize(width: width, height: height)
        }
        info.colorModel = properties[kCGImagePropertyColorModel] as? String
        info.profileName = properties[kCGImagePropertyProfileName] as? String
        info.bitDepth = properties[kCGImagePropertyDepth] as? Int
        info.rating = min(5, max(-1, xmpText(xmp, "xmp:Rating").flatMap { Int($0) } ?? 0))
        info.text = text(properties, xmp, raw: rawFields(url))
        exposure(properties, into: &info)
        return sidecar(info, url)
    }

    private static func exposure(_ properties: [CFString: Any], into info: inout PictureInfo) {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        info.dateTaken = (exif[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(components)
        info.camera = Dictionary(uniqueKeysWithValues: CameraField.allCases.compactMap { field in
            camera(field, tiff: tiff, exif: exif).map { (field, $0) }
        })
        info.location = location(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:])
    }

    private static func embedded(_ url: URL) -> [CFString: Any] {
        if ImageLoader.ownFormat(url) == .x3f {
            return (try? RawPreview.x3fJPEG(at: url)).flatMap { try? ExifBytes.capture(in: $0, camera: true) } ?? [:]
        }
        return (try? ExifBytes.capture(at: url, camera: true)) ?? [:]
    }

    private static func sidecar(_ info: PictureInfo, _ url: URL) -> PictureInfo {
        guard let xmp = MetadataWriter.sidecarMetadata(url) else { return info }
        var info = info
        if let stars = xmpText(xmp, "xmp:Rating").flatMap({ Int($0) }) { info.rating = min(5, max(-1, stars)) }
        info.text = text([:], xmp, raw: ExifBytes.Fields()).merging(info.text) { sidecar, _ in sidecar }
        return info
    }

    static func rawFields(_ url: URL) -> ExifBytes.Fields {
        (try? ExifBytes.fields(at: url)) ?? ExifBytes.Fields()
    }

    static func text(_ properties: [CFString: Any], _ xmp: CGImageMetadata?, raw: ExifBytes.Fields) -> [MetadataText: String] {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        let candidates: [MetadataText: [String?]] = [
            .title: [xmpText(xmp, "dc:title"), iptc[kCGImagePropertyIPTCObjectName] as? String, raw.windows[ExifBytes.xpTitle]],
            .subject: [xmpText(xmp, "photoshop:Headline"), iptc[kCGImagePropertyIPTCHeadline] as? String, raw.windows[ExifBytes.xpSubject]],
            .authors: [
                xmpText(xmp, "dc:creator"), tiff[kCGImagePropertyTIFFArtist] as? String,
                (iptc[kCGImagePropertyIPTCByline] as? [String])?.joined(separator: "; "), raw.windows[ExifBytes.xpAuthor],
            ],
            .copyright: [xmpText(xmp, "dc:rights"), tiff[kCGImagePropertyTIFFCopyright] as? String, iptc[kCGImagePropertyIPTCCopyrightNotice] as? String],
            .software: [xmpText(xmp, "xmp:CreatorTool"), tiff[kCGImagePropertyTIFFSoftware] as? String],
            .comment: [
                xmpText(xmp, "dc:description"), tiff[kCGImagePropertyTIFFImageDescription] as? String,
                iptc[kCGImagePropertyIPTCCaptionAbstract] as? String, raw.windows[ExifBytes.xpComment], raw.userComment,
                exif[kCGImagePropertyExifUserComment] as? String,
            ],
        ]
        return candidates.compactMapValues { texts in
            texts.lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
    }

    static func xmpText(_ metadata: CGImageMetadata?, _ path: String) -> String? {
        guard let metadata, let tag = CGImageMetadataCopyTagWithPath(metadata, nil, path as CFString) else { return nil }
        switch CGImageMetadataTagGetType(tag) {
        case .arrayOrdered, .arrayUnordered:
            let items = CGImageMetadataTagCopyValue(tag) as? [CGImageMetadataTag] ?? []
            return items.compactMap { CGImageMetadataTagCopyValue($0) as? String }.joined(separator: "; ")
        default:
            return CGImageMetadataCopyStringValueWithPath(metadata, nil, path as CFString) as String?
        }
    }

    private static func components(_ text: String) -> DateComponents? {
        let numbers = text.split { !("0" ... "9").contains($0) }.compactMap { Int($0) }
        guard numbers.count >= 6, numbers[0] > 0 else { return nil }
        return DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4], second: numbers[5])
    }

    private static func location(_ gps: [CFString: Any]) -> PictureLocation? {
        guard let latitude = gps[kCGImagePropertyGPSLatitude] as? Double, let longitude = gps[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        let south = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S"
        let west = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W"
        let below = gps[kCGImagePropertyGPSAltitudeRef] as? Int == 1
        return PictureLocation(
            latitude: south ? -abs(latitude) : abs(latitude),
            longitude: west ? -abs(longitude) : abs(longitude),
            altitude: (gps[kCGImagePropertyGPSAltitude] as? Double).map { below ? -abs($0) : abs($0) }
        )
    }

    static func camera(_ field: CameraField, tiff: [CFString: Any], exif: [CFString: Any]) -> MetadataValue? {
        let tag = MetadataWriter.tag(field)
        let value = (tag.dictionary == kCGImagePropertyTIFFDictionary ? tiff : exif)[tag.key]
        switch tag.kind {
        case .text: return string(value)
        case .number: return number(value)
        case .code: return code(value)
        case .version: return version(value)
        }
    }

    private static func string(_ value: Any?) -> MetadataValue? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return .text(text)
    }

    private static func number(_ value: Any?) -> MetadataValue? {
        ((value as? [Any])?.first ?? value).flatMap { $0 as? Double }.map(MetadataValue.number)
    }

    private static func code(_ value: Any?) -> MetadataValue? {
        ((value as? [Any])?.first ?? value).flatMap { $0 as? Int }.map(MetadataValue.code)
    }

    private static func version(_ value: Any?) -> MetadataValue? {
        guard let digits = value as? [Int], let major = digits.first else { return string(value) }
        return .text("\(major)." + digits.dropFirst().map(String.init).joined())
    }

    @concurrent
    private static func write(_ change: MetadataChange, to url: URL, writer: MetadataWriter) async throws {
        var url = url
        url.removeAllCachedResourceValues()
        let flags: URLResourceValues
        do {
            flags = try url.resourceValues(forKeys: [.isUserImmutableKey, .volumeIsReadOnlyKey, .labelNumberKey])
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotChangeFile)
        }
        var values = URLResourceValues()
        switch change {
        case .rating, .text, .dateTaken, .camera, .removeLocation, .removeAll: return try await writer.write(change, to: url, flags: flags)
        case .created(let date): values.creationDate = date
        case .modified(let date): values.contentModificationDate = date
        case .accessed(let date): values.contentAccessDate = date
        case .tags: break
        }
        if flags.volumeIsReadOnly == true { throw MacLensError.readOnlyVolume }
        if flags.isUserImmutable == true { throw MacLensError.fileLocked }
        if case .tags(let tags) = change {
            let label = try writeTags(tags, to: url)
            guard label != flags.labelNumber ?? 0 else { return }
            values.labelNumber = label
        }
        do {
            try url.setResourceValues(values)
        } catch {
            throw MacLensError(writing: error)
        }
    }

    private static func writeTags(_ tags: [FinderTag], to url: URL) throws -> Int {
        let path = url.path(percentEncoded: false)
        if tags.isEmpty {
            guard removexattr(path, FinderTags.attribute, 0) == 0 || errno == ENOATTR else { throw MacLensError(writingErrno: errno) }
        } else {
            guard let data = try? PropertyListSerialization.data(fromPropertyList: tags.map { "\($0.name)\n\($0.color)" }, format: .binary, options: 0)
            else { throw MacLensError.cannotChangeFile }
            guard data.withUnsafeBytes({ setxattr(path, FinderTags.attribute, $0.baseAddress, $0.count, 0, 0) }) == 0 else {
                throw MacLensError(writingErrno: errno)
            }
        }
        return tags.map(\.color).last { (1 ... 7).contains($0) } ?? 0
    }
}

extension MacLensError {
    init(writing error: any Error) {
        switch (error as? CocoaError)?.code {
        case .fileWriteVolumeReadOnly: self = .readOnlyVolume
        case .fileWriteOutOfSpace: self = .diskFull
        case .fileWriteNoPermission: self = .noPermission
        default:
            var current: NSError? = error as NSError
            while let error = current, error.domain != NSPOSIXErrorDomain { current = error.userInfo[NSUnderlyingErrorKey] as? NSError }
            self = current.map { MacLensError(writingErrno: Int32($0.code)) } ?? MacLensError(mapping: error, otherwise: .cannotChangeFile)
        }
    }

    init(saving error: any Error) {
        self = error as? MacLensError == .diskFull || MacLensError(writing: error) == .diskFull ? .diskFull : .cannotSave
    }

    init(afterFailedWrite otherwise: @autoclosure () -> MacLensError) {
        self = MacLensError(writingErrno: errno) == .diskFull ? .diskFull : otherwise()
    }

    init(writingErrno code: Int32) {
        switch code {
        case ENOENT: self = .fileNotFound
        case EACCES, EPERM: self = .noPermission
        case EROFS: self = .readOnlyVolume
        case ENOSPC, EDQUOT: self = .diskFull
        case EBUSY, ETXTBSY, EAGAIN: self = .fileBusy
        default: self = .cannotChangeFile
        }
    }
}
