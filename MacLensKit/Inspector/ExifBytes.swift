import Foundation
import ImageIO
import MacLensInterface

enum ExifBytes {
    struct Fields: Equatable {
        var userComment: String?
        var windows: [UInt16: String] = [:]
    }

    static let xpTitle: UInt16 = 0x9C9B
    static let xpComment: UInt16 = 0x9C9C
    static let xpAuthor: UInt16 = 0x9C9D
    static let xpSubject: UInt16 = 0x9C9F

    static func fields(in file: Data) throws -> Fields {
        try fields(Source(file))
    }

    static func fields(at url: URL) throws -> Fields {
        try withSource(at: url) { try fields($0) }
    }

    static func capture(at url: URL, camera: Bool = false) throws -> [CFString: Any] {
        try withSource(at: url) { try capture($0, camera: camera) }
    }

    static func withSource<T>(at url: URL, _ body: (Source) throws -> T) throws -> T {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw MacLensError(mapping: error, otherwise: .cannotReadInfo)
        }
        defer { try? handle.close() }
        return try body(Source(handle))
    }

    private static func fields(_ file: Source) throws -> Fields {
        guard let tiff = try tiff(in: file) else { return Fields() }
        var fields = Fields()
        var exif: Int?
        for entry in try tiff.entries(at: tiff.u32(4)) {
            switch entry.tag {
            case 0x8769: exif = try tiff.u32(entry.field)
            case xpTitle, xpComment, xpAuthor, xpSubject: fields.windows[entry.tag] = try unicode(tiff.value(entry), bigEndian: false)
            default: break
            }
        }
        guard let exif else { return fields }
        for entry in try tiff.entries(at: exif) where entry.tag == 0x9286 {
            fields.userComment = try comment(tiff.value(entry), bigEndian: tiff.bigEndian)
        }
        return fields
    }

    static func capture(in file: Data, camera: Bool = false) throws -> [CFString: Any] {
        try capture(Source(file), camera: camera)
    }

    private static func capture(_ file: Source, camera: Bool = false) throws -> [CFString: Any] {
        guard let tiff = try tiff(in: file) else { return [:] }
        let root = try tiff.entries(at: tiff.u32(4))
        func pointed(_ tag: UInt16) -> [Entry] {
            root.first { $0.tag == tag }.flatMap { entry in try? tiff.entries(at: tiff.u32(entry.field)) } ?? []
        }
        let dates: [UInt16: CFString] = [0x9003: kCGImagePropertyExifDateTimeOriginal, 0x9004: kCGImagePropertyExifDateTimeDigitized]
        var exif: [CFString: Any] = [:]
        var main: [CFString: Any] = [:]
        for entry in root + pointed(0x8769) {
            if let key = dates[entry.tag], let date = ascii(entry, tiff) { exif[key] = date }
            guard camera, let field = cameraTags[entry.tag], let value = cameraValue(field, entry, tiff) else { continue }
            let tag = MetadataWriter.tag(field)
            if tag.dictionary == kCGImagePropertyTIFFDictionary { main[tag.key] = value } else { exif[tag.key] = value }
        }
        let gps = location(pointed(0x8825), tiff)
        var captured: [CFString: Any] = [:]
        if !exif.isEmpty { captured[kCGImagePropertyExifDictionary] = exif }
        if !gps.isEmpty { captured[kCGImagePropertyGPSDictionary] = gps }
        if let stamp = root.first(where: { $0.tag == 0x0132 }).flatMap({ ascii($0, tiff) }) { main[kCGImagePropertyTIFFDateTime] = stamp }
        if !main.isEmpty { captured[kCGImagePropertyTIFFDictionary] = main }
        return captured
    }

    private static func location(_ entries: [Entry], _ tiff: Tiff) -> [CFString: Any] {
        var gps: [CFString: Any] = [:]
        for entry in entries {
            switch entry.tag {
            case 1: gps[kCGImagePropertyGPSLatitudeRef] = ascii(entry, tiff)
            case 2: gps[kCGImagePropertyGPSLatitude] = degrees(entry, tiff)
            case 3: gps[kCGImagePropertyGPSLongitudeRef] = ascii(entry, tiff)
            case 4: gps[kCGImagePropertyGPSLongitude] = degrees(entry, tiff)
            case 5: gps[kCGImagePropertyGPSAltitudeRef] = entry.type == 1 ? (try? tiff.value(entry))?.first.map { Int($0) } : nil
            case 6: gps[kCGImagePropertyGPSAltitude] = rationals(entry, 1, tiff)?[0]
            default: break
            }
        }
        return gps
    }

    private static let cameraTags: [UInt16: CameraField] = [
        0x010F: .make, 0x0110: .model, 0x829A: .exposureTime, 0x829D: .fNumber, 0x8827: .isoSpeed, 0x920A: .focalLength,
    ]

    private static func cameraValue(_ field: CameraField, _ entry: Entry, _ tiff: Tiff) -> Any? {
        if MetadataWriter.tag(field).kind == .text { return ascii(entry, tiff) }
        switch entry.type {
        case 3 where entry.count == 1: return (try? tiff.u16(entry.field)).map(Double.init)
        case 4 where entry.count == 1: return (try? tiff.u32(entry.field)).map(Double.init)
        default: return rationals(entry, 1, tiff)?[0]
        }
    }

    private static func ascii(_ entry: Entry, _ tiff: Tiff) -> String? {
        guard entry.type == 2, let value = try? tiff.value(entry) else { return nil }
        return text(value, .ascii)
    }

    private static func degrees(_ entry: Entry, _ tiff: Tiff) -> Double? {
        rationals(entry, 3, tiff).map { $0[0] + $0[1] / 60 + $0[2] / 3600 }
    }

    private static func rationals(_ entry: Entry, _ count: Int, _ tiff: Tiff) -> [Double]? {
        guard entry.type == 5, entry.count == count, let start = try? tiff.u32(entry.field) else { return nil }
        let values = (0 ..< count).compactMap { index -> Double? in
            guard let top = try? tiff.u32(start + 8 * index), let bottom = try? tiff.u32(start + 8 * index + 4), bottom != 0 else { return nil }
            return Double(top) / Double(bottom)
        }
        return values.count == count ? values : nil
    }

    private static func tiff(in file: Source) throws -> Tiff? {
        let head = try Array(file.bytes(0, min(4, file.size)))
        if head == [0x49, 0x49, 0x2A, 0x00] || head == [0x4D, 0x4D, 0x00, 0x2A] { return try Tiff(file) }
        guard head.starts(with: [0xFF, 0xD8]) else { return nil }
        var offset = 2
        while offset + 4 <= file.size {
            let marker = try file.bytes(offset, 4)
            guard marker[0] == 0xFF else { throw MacLensError.damaged }
            if marker[1] == 0xFF {
                offset += 1
                continue
            }
            if marker[1] == 0xDA || marker[1] == 0xD9 { return nil }
            let length = Int(marker[2]) << 8 | Int(marker[3])
            guard length >= 2 else { throw MacLensError.damaged }
            let body = offset + 4
            if marker[1] == 0xE1, length >= 8, try file.bytes(body, 6) == Data("Exif\0\0".utf8) {
                return try Tiff(Source(file.bytes(body + 6, length - 8)))
            }
            offset = body + length - 2
        }
        throw MacLensError.damaged
    }

    private static func comment(_ value: Data, bigEndian: Bool) -> String? {
        guard value.count >= 8 else { return nil }
        let body = value.dropFirst(8)
        switch Array(value.prefix(8)) {
        case Array("UNICODE\0".utf8): return unicode(body, bigEndian: bigEndian)
        case Array("JIS\0\0\0\0\0".utf8): return text(body, .iso2022JP)
        default: return text(body, .utf8) ?? text(body, .isoLatin1)
        }
    }

    private static func unicode(_ value: Data, bigEndian: Bool) -> String? {
        let even = value.prefix(value.count & ~1)
        switch Array(even.prefix(2)) {
        case [0xFE, 0xFF]: return text(even.dropFirst(2), .utf16BigEndian)
        case [0xFF, 0xFE]: return text(even.dropFirst(2), .utf16LittleEndian)
        default: return text(even, bigEndian ? .utf16BigEndian : .utf16LittleEndian)
        }
    }

    private static func text(_ bytes: Data, _ encoding: String.Encoding) -> String? {
        guard let decoded = String(data: bytes, encoding: encoding) else { return nil }
        let text = decoded.filter { $0 != "\0" }.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private struct Entry {
        let tag: UInt16
        let type: Int
        let count: Int
        let field: Int
    }

    struct Source {
        let size: Int
        let read: (Int, Int) throws -> Data

        init(_ data: Data) {
            size = data.count
            read = { offset, count in
                let start = data.startIndex + offset
                return data.subdata(in: start ..< start + count)
            }
        }

        init(_ handle: FileHandle) throws {
            do {
                size = try Int(handle.seekToEnd())
            } catch {
                throw MacLensError(mapping: error, otherwise: .cannotReadInfo)
            }
            read = { offset, count in
                let data: Data?
                do {
                    try handle.seek(toOffset: UInt64(offset))
                    data = try handle.read(upToCount: count)
                } catch {
                    throw MacLensError(mapping: error, otherwise: .cannotReadInfo)
                }
                guard let data, data.count == count else { throw MacLensError.damaged }
                return data
            }
        }

        func bytes(_ offset: Int, _ count: Int) throws -> Data {
            guard offset >= 0, count >= 0, offset <= size - count else { throw MacLensError.damaged }
            return count == 0 ? Data() : try read(offset, count)
        }
    }

    private struct Tiff {
        static let unitSizes = [3: 2, 4: 4, 5: 8, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4]

        let file: Source
        let bigEndian: Bool

        init(_ file: Source) throws {
            self.file = file
            switch try Array(file.bytes(0, 2)) {
            case [0x49, 0x49]: bigEndian = false
            case [0x4D, 0x4D]: bigEndian = true
            default: throw MacLensError.damaged
            }
            guard try u16(2) == 42 else { throw MacLensError.damaged }
        }

        func bytes(_ offset: Int, _ count: Int) throws -> Data {
            try file.bytes(offset, count)
        }

        func number(_ bytes: Data, _ offset: Int, _ width: Int) -> Int {
            let start = bytes.startIndex + offset
            let ordered = Array(bytes[start ..< start + width])
            return (bigEndian ? ordered : ordered.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }

        func u16(_ offset: Int) throws -> Int {
            try number(bytes(offset, 2), 0, 2)
        }

        func u32(_ offset: Int) throws -> Int {
            try number(bytes(offset, 4), 0, 4)
        }

        func entries(at directory: Int) throws -> [Entry] {
            let table = try bytes(directory + 2, 12 * u16(directory))
            return stride(from: 0, to: table.count, by: 12).map { at in
                Entry(tag: UInt16(number(table, at, 2)), type: number(table, at + 2, 2), count: number(table, at + 4, 4), field: directory + 2 + at + 8)
            }
        }

        func value(_ entry: Entry) throws -> Data {
            let length = entry.count * (Self.unitSizes[entry.type] ?? 1)
            return try bytes(length <= 4 ? entry.field : u32(entry.field), length)
        }
    }
}
