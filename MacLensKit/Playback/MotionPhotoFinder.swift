import Darwin
import Foundation
import ImageIO
import MacLensInterface

public struct MotionPhotoFinder: MotionPhotoFinding {
    public static let clips = FileManager.default.temporaryDirectory
        .appending(path: "com.writronic.maclens/clips/\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)

    private let folder: URL
    private let cap: UInt64

    public init(folder: URL = MotionPhotoFinder.clips, cap: UInt64 = 256 << 20) {
        self.folder = folder
        self.cap = cap
    }

    public func clip(for picture: URL) async throws -> MotionClip? {
        do {
            return try await Self.find(picture, folder: folder, cap: cap)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw Self.mapped(error)
        }
    }

    static func mapped(_ error: any Error) -> MacLensError {
        error as? MacLensError == .diskFull || MacLensError(writing: error) == .diskFull ? .diskFull : .cannotPlay
    }

    public func discard(_ clip: MotionClip) async {
        await Self.remove(clip.movie, from: folder)
    }

    @concurrent
    public static func removeLeftovers(in root: URL = MotionPhotoFinder.clips.deletingLastPathComponent()) async {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for item in items where !isRunning(item.lastPathComponent) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    static let stills: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "heic", "heif", "hif", "avif"]
    private static let window: UInt64 = 64 << 10
    private static let tail: UInt64 = 32 << 20
    private static let chunk: UInt64 = 4 << 20
    private static let samsungMarker = Data("MotionPhoto_Data".utf8)
    private static let camera = "http://ns.google.com/photos/1.0/camera/"
    private static let item = "http://ns.google.com/photos/1.0/container/item/"

    private static func isRunning(_ name: String) -> Bool {
        guard let pid = pid_t(name) else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    @concurrent
    private static func find(_ picture: URL, folder: URL, cap: UInt64) async throws -> MotionClip? {
        let kind = picture.pathExtension.lowercased()
        if kind == "livp" {
            return try await LivePhotoPackage.shared.link(of: picture, in: folder).map { MotionClip(movie: $0, kind: .livePhoto) }
        }
        guard stills.contains(kind) else { return nil }
        if let sidecar = sidecar(of: picture) { return MotionClip(movie: sidecar, kind: .livePhoto) }
        let found = try? embedded(in: picture)
        try Task.checkCancellation()
        guard let found else { return nil }
        guard found.range.upperBound - found.range.lowerBound <= cap else { throw MacLensError.cannotPlay }
        return MotionClip(movie: try copy(found.range, of: picture, quickTime: found.quickTime, into: folder), kind: .motionPhoto)
    }

    @concurrent
    private static func remove(_ movie: URL, from folder: URL) async {
        guard movie.deletingLastPathComponent().standardizedFileURL.pathComponents == folder.standardizedFileURL.pathComponents else { return }
        try? FileManager.default.removeItem(at: movie)
    }

    private static func sidecar(of picture: URL) -> URL? {
        let base = picture.deletingPathExtension()
        for kind in ["mov", "MOV", "mp4", "MP4"] {
            let url = base.appendingPathExtension(kind)
            guard let values = try? url.resourceValues(forKeys: [.nameKey, .isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, (values.fileSize ?? 0) > 0, let name = values.name else { continue }
            return url.deletingLastPathComponent().appending(path: name)
        }
        return nil
    }

    static func trailerStart(of picture: URL) throws -> UInt64? {
        guard stills.contains(picture.pathExtension.lowercased()) else { return nil }
        return try embedded(in: picture)?.trailer
    }

    private static func embedded(in picture: URL) throws -> (range: Range<UInt64>, quickTime: Bool, trailer: UInt64)? {
        let handle = try FileHandle(forReadingFrom: picture)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        if let expected = googleStart(of: picture, size: size), let found = try clip(near: expected, handle, size: size) {
            return (found.range, found.quickTime, try recordStart(found.range.lowerBound, handle, after: Data("mpvd".utf8)))
        }
        if let expected = try samsungStart(handle, size: size), let found = try clip(near: expected, handle, size: size) {
            return (found.range, found.quickTime, try recordStart(expected - UInt64(samsungMarker.count), handle, after: Data([0x10, 0, 0, 0])))
        }
        return nil
    }

    private static func recordStart(_ position: UInt64, _ handle: FileHandle, after tag: Data) throws -> UInt64 {
        guard position >= 8, try read(handle, at: position - UInt64(tag.count), count: tag.count) == tag else { return position }
        return position - 8
    }

    private static func googleStart(of picture: URL, size: UInt64) -> UInt64? {
        guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) else { return nil }
        var items: [String: String] = [:]
        var offset: String?
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary) { path, tag in
            guard let value = CGImageMetadataTagCopyValue(tag) as? String else { return true }
            let namespace = CGImageMetadataTagCopyNamespace(tag) as String?
            if namespace == item { items[path as String] = value }
            if namespace == camera, CGImageMetadataTagCopyName(tag) as String? == "MicroVideoOffset" { offset = value }
            return true
        }
        let semantic = items.first { $0.key.hasSuffix(".Semantic") && $0.value == "MotionPhoto" }
        let length = semantic.flatMap { items[String($0.key.dropLast("Semantic".count)) + "Length"] } ?? offset
        guard let back = length.flatMap({ UInt64($0) }), back > 0, back < size else { return nil }
        return size - back
    }

    private static func samsungStart(_ handle: FileHandle, size: UInt64) throws -> UInt64? {
        let floor = size > tail ? size - tail : 0
        var end = size
        while end > floor {
            try Task.checkCancellation()
            let start = end - min(chunk, end - floor)
            let bytes = try read(handle, at: start, count: Int(min(end + UInt64(samsungMarker.count - 1), size) - start))
            if let hit = bytes.range(of: samsungMarker, options: .backwards) {
                return start + UInt64(hit.upperBound - bytes.startIndex)
            }
            end = start
        }
        return nil
    }

    private static func clip(near expected: UInt64, _ handle: FileHandle, size: UInt64) throws -> (range: Range<UInt64>, quickTime: Bool)? {
        let low = max(1, expected > window ? expected - window : 0)
        let high = min(size, expected + window + 16)
        guard low < high else { return nil }
        let bytes = [UInt8](try read(handle, at: low, count: Int(high - low)))
        var best: (start: UInt64, quickTime: Bool)?
        var index = 0
        while index + 16 <= bytes.count {
            defer { index += 1 }
            guard bytes[index + 4] == 0x66, bytes[index + 5] == 0x74, bytes[index + 6] == 0x79, bytes[index + 7] == 0x70 else { continue }
            let start = low + UInt64(index)
            let length = UInt64(bytes: bytes, at: index, width: 4)
            guard length >= 16, length <= size - start else { continue }
            if best.map({ distance(start, expected) < distance($0.start, expected) }) ?? true {
                best = (start, bytes[(index + 8)..<(index + 12)].elementsEqual("qt  ".utf8))
            }
        }
        guard let best else { return nil }
        return (best.start..<(try end(of: best.start, handle, size: size)), best.quickTime)
    }

    private static func distance(_ a: UInt64, _ b: UInt64) -> UInt64 {
        a > b ? a - b : b - a
    }

    private static func end(of start: UInt64, _ handle: FileHandle, size: UInt64) throws -> UInt64 {
        var at = start
        while size - at >= 8 {
            let head = [UInt8](try read(handle, at: at, count: 16))
            guard head.count >= 8, head[4..<8].allSatisfy({ (0x20...0x7E).contains($0) }) else { break }
            let small = UInt64(bytes: head, at: 0, width: 4)
            let header: UInt64 = small == 1 ? 16 : 8
            guard head.count >= header else { break }
            let length = small == 0 ? size - at : small == 1 ? UInt64(bytes: head, at: 8, width: 8) : small
            guard length >= header, length <= size - at else { break }
            at += length
        }
        return at
    }

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }

    static func copy(_ range: Range<UInt64>, of picture: URL, quickTime: Bool, into folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clip = folder.appending(path: UUID().uuidString).appendingPathExtension(quickTime ? "mov" : "mp4")
        try Data().write(to: clip)
        do {
            let input = try FileHandle(forReadingFrom: picture)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: clip)
            defer { try? output.close() }
            try input.seek(toOffset: range.lowerBound)
            var left = range.upperBound - range.lowerBound
            while left > 0 {
                try Task.checkCancellation()
                guard let bytes = try input.read(upToCount: Int(min(left, 1 << 20))), !bytes.isEmpty else { throw MacLensError.cannotPlay }
                try output.write(contentsOf: bytes)
                left -= UInt64(bytes.count)
            }
            return clip
        } catch {
            try? FileManager.default.removeItem(at: clip)
            throw error
        }
    }
}

private extension UInt64 {
    init(bytes: [UInt8], at index: Int, width: Int) {
        self = bytes[index..<(index + width)].reduce(0) { $0 << 8 | UInt64($1) }
    }
}
