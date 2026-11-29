internal import CArchive
import Darwin
import Foundation
import MacLensInterface

enum ArchiveFailure: Error, Equatable, Sendable {
    case damaged
    case passwordRequired
    case wrongPassword
    case unsupportedEncryption
    case unreadableEntry
    case noSpace
    case brokenStream
}

struct ArchiveFile: Sendable {
    struct Entry: Sendable, Equatable {
        let path: String
        let position: Int
        let isRegular: Bool
        let isEncrypted: Bool
        let modified: Date?
        let size: Int64?
    }

    struct Listing: Sendable, Equatable {
        let entries: [Entry]
        let isSeekable: Bool
        let takesPassword: Bool
        let identity: [Int]?
        let broken: Entry?
    }

    struct Limits: Sendable {
        var entrySize: Int64 = 1 << 34
        var freeFloor: Int64 = 1 << 29
        var spaceCheckStep: Int64 = 1 << 26
        var availableBytes: @Sendable (URL, Int64) -> Int64? = { ArchiveFile.availableBytes(at: $0, enough: $1) }
    }

    typealias Stop = (failure: ArchiveFailure, ended: Bool)

    enum Source {
        case libarchive(OpaquePointer, Int32)
        case rar(SolidRAR)
    }

    let url: URL
    let password: String?
    let limits: Limits

    init(_ url: URL, password: String? = nil, limits: Limits = Limits()) {
        self.url = url
        self.password = password
        self.limits = limits
    }

    func list() throws -> Listing {
        var found: [Entry] = []
        var seekable = false
        var takesPassword = false
        var identity: [Int]?
        var broken: Entry?
        do {
            try walk { entry, source in
                if found.isEmpty {
                    identity = Self.identity(of: source)
                    takesPassword = Self.takesPassword(source)
                    if case .libarchive(let archive, _) = source { seekable = Self.isSeekable(archive) }
                }
                found.append(entry)
                return false
            }
        } catch ArchiveFailure.brokenStream {
            guard found.count > 1 else { throw ArchiveFailure.damaged }
            broken = found.removeLast()
        }
        return Listing(entries: found, isSeekable: seekable, takesPassword: takesPassword, identity: identity, broken: broken)
    }

    func read(_ files: [Int: URL], identity: [Int]? = nil, report: (Entry, Result<URL, ArchiveFailure>) -> Void) throws {
        var left = files.count
        guard left > 0 else { return }
        var buffer = [UInt8](repeating: 0, count: Self.blockSize)
        var untilCheck: Int64 = 0
        try walk { entry, source in
            guard let file = files[entry.position] else { return false }
            let (result, ended) = write(entry, from: source, to: file, buffer: &buffer, untilCheck: &untilCheck)
            try Task.checkCancellation()
            guard identity == nil || Self.identity(of: source) == identity else {
                try? FileManager.default.removeItem(at: file)
                throw ArchiveFailure.damaged
            }
            report(entry, result.map { file })
            if ended, case .failure(let failure) = result { throw failure }
            left -= 1
            return left == 0
        }
    }

    func data(at position: Int, limit: Int) throws -> Data {
        var data = Data()
        var found = false
        var buffer = [UInt8](repeating: 0, count: Self.blockSize)
        try walk { entry, source in
            guard entry.position == position else { return false }
            guard entry.isRegular, !entry.isEncrypted else { return true }
            while true {
                let count = Self.read(from: source, into: &buffer)
                if count == 0 {
                    found = true
                    break
                }
                guard count > 0 else { return true }
                guard data.count + count <= limit else { throw MacLensError.tooLarge }
                data.append(contentsOf: buffer[..<count])
            }
            return true
        }
        guard found else { throw ArchiveFailure.unreadableEntry }
        return data
    }

    private static let blockSize = 1 << 16
    private static let endOfArchive: Int32 = 1
    private static let warning: Int32 = -20
    private static let retry: Int32 = -10
    static let fatal = -30
    static let failed = -25
    private static let formatMask: Int32 = 0xff0000
    private static let zipFormat: Int32 = 0x50000
    private static let rawFormat: Int32 = 0x90000
    private static let tarFormat: Int32 = 0x30000
    private static let isoFormat: Int32 = 0x40000

    private func walk(_ visit: (Entry, Source) throws -> Bool) throws {
        let source = try open()
        defer {
            if case .libarchive(let archive, let descriptor) = source {
                archive_read_free(archive)
                close(descriptor)
            }
        }
        var position = 0
        while true {
            try Task.checkCancellation()
            guard let entry = try next(position, in: source) else { return }
            if try visit(entry, source) { return }
            if case .libarchive(let archive, let descriptor) = source, archive_read_data_skip(archive) < Self.warning {
                throw Self.failure(archive, descriptor)
            }
            position += 1
        }
    }

    private func open() throws -> Source {
        if let flags = RARHeaders.mainFlags(url) {
            guard flags & RARHeaders.lockedHeaders == 0 else { throw ArchiveFailure.unsupportedEncryption }
            return .rar(try SolidRAR(url, cap: limits.entrySize))
        }
        let descriptor = Darwin.open(url.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: throw CocoaError(.fileReadNoSuchFile)
            case EACCES, EPERM: throw CocoaError(.fileReadNoPermission)
            default: throw ArchiveFailure.damaged
            }
        }
        guard let archive = archive_read_new() else {
            close(descriptor)
            throw ArchiveFailure.damaged
        }
        archive_read_support_filter_all(archive)
        archive_read_support_format_zip_seekable(archive)
        archive_read_support_format_rar(archive)
        archive_read_support_format_rar5(archive)
        archive_read_support_format_7zip(archive)
        archive_read_support_format_tar(archive)
        archive_read_support_format_iso9660(archive)
        archive_read_support_format_cab(archive)
        archive_read_support_format_raw(archive)
        if let password { archive_read_add_passphrase(archive, password) }
        guard archive_read_open_fd(archive, descriptor, Self.blockSize) == 0 else {
            archive_read_free(archive)
            close(descriptor)
            throw ArchiveFailure.damaged
        }
        return .libarchive(archive, descriptor)
    }

    private func next(_ position: Int, in source: Source) throws -> Entry? {
        switch source {
        case .rar(let rar):
            return rar.select(position).map {
                Entry(path: $0.path, position: position, isRegular: $0.isRegular, isEncrypted: $0.isEncrypted, modified: $0.modified, size: $0.size)
            }
        case .libarchive(let archive, let descriptor):
            var header: OpaquePointer?
            let status = archive_read_next_header(archive, &header)
            if status == Self.endOfArchive { return nil }
            guard status >= Self.warning, status != Self.retry, let header else { throw Self.failure(archive, descriptor) }
            if position == 0, Self.isBareRaw(archive) { throw ArchiveFailure.damaged }
            return Entry(
                path: name(of: header, in: archive),
                position: position,
                isRegular: archive_entry_filetype(header) == S_IFREG,
                isEncrypted: archive_entry_is_encrypted(header) != 0,
                modified: archive_entry_mtime_is_set(header) != 0 ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(header))) : nil,
                size: archive_entry_size_is_set(header) != 0 ? archive_entry_size(header) : nil
            )
        }
    }

    private static func read(from source: Source, into buffer: inout [UInt8]) -> Int {
        switch source {
        case .libarchive(let archive, _): buffer.withUnsafeMutableBytes { archive_read_data(archive, $0.baseAddress, $0.count) }
        case .rar(let rar): rar.read(into: &buffer)
        }
    }

    private static func takesPassword(_ source: Source) -> Bool {
        guard case .libarchive(let archive, _) = source else { return false }
        return archive_format(archive) & formatMask == zipFormat
    }

    private func write(_ entry: Entry, from source: Source, to file: URL, buffer: inout [UInt8], untilCheck: inout Int64) -> (Result<Void, ArchiveFailure>, ended: Bool) {
        guard entry.isRegular else { return (.failure(.unreadableEntry), false) }
        if entry.isEncrypted {
            guard Self.takesPassword(source) else { return (.failure(.unsupportedEncryption), false) }
            guard password != nil else { return (.failure(.passwordRequired), false) }
        }
        guard hasRoom(for: file, untilCheck: &untilCheck) else { return (.failure(.noSpace), true) }
        let handle: FileHandle
        do {
            try Data().write(to: file)
            handle = try FileHandle(forWritingTo: file)
        } catch {
            let refusal = Self.stop(writing: error)
            return (.failure(refusal.failure), refusal.ended)
        }
        let stop = copy(entry, from: source, to: handle, file: file, buffer: &buffer, untilCheck: &untilCheck)
        try? handle.close()
        guard let stop else { return (.success(()), false) }
        try? FileManager.default.removeItem(at: file)
        return (.failure(stop.failure), stop.ended)
    }

    private func copy(_ entry: Entry, from source: Source, to handle: FileHandle, file: URL, buffer: inout [UInt8], untilCheck: inout Int64) -> Stop? {
        var total: Int64 = 0
        while !Task.isCancelled {
            let count = Self.read(from: source, into: &buffer)
            guard count != 0 else { return nil }
            guard count > 0 else { return (entry.isEncrypted ? .wrongPassword : .unreadableEntry, count == Self.fatal) }
            total += Int64(count)
            guard total <= limits.entrySize else { return (.unreadableEntry, false) }
            untilCheck -= Int64(count)
            guard hasRoom(for: file, untilCheck: &untilCheck) else { return (.noSpace, true) }
            do { try handle.write(contentsOf: buffer[..<count]) } catch { return Self.stop(writing: error) }
        }
        return (.unreadableEntry, false)
    }

    private func hasRoom(for file: URL, untilCheck: inout Int64) -> Bool {
        guard untilCheck <= 0 else { return true }
        untilCheck = limits.spaceCheckStep
        return limits.availableBytes(file.deletingLastPathComponent(), limits.freeFloor).map { $0 >= limits.freeFloor } ?? true
    }

    static func stop(writing error: any Error) -> Stop {
        MacLensError(writing: error) == .diskFull ? (.noSpace, true) : (.unreadableEntry, false)
    }

    private static func availableBytes(at folder: URL, enough: Int64) -> Int64? {
        var fresh = folder
        fresh.removeAllCachedResourceValues()
        if let plain = (try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity, Int64(plain) >= enough {
            return Int64(plain)
        }
        return (try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    private func name(of header: OpaquePointer, in archive: OpaquePointer) -> String {
        let path = Self.path(of: header)
        guard path == "data", archive_format(archive) & Self.formatMask == Self.rawFormat else { return path }
        return url.deletingPathExtension().lastPathComponent
    }

    private static func identity(of source: Source) -> [Int]? {
        let descriptor = switch source {
        case .libarchive(_, let descriptor): descriptor
        case .rar(let rar): rar.descriptor
        }
        var file = stat()
        guard fstat(descriptor, &file) == 0 else { return nil }
        return [Int(file.st_dev), Int(truncatingIfNeeded: file.st_ino), Int(file.st_size), file.st_mtimespec.tv_sec, file.st_mtimespec.tv_nsec]
    }

    private static func failure(_ archive: OpaquePointer, _ descriptor: Int32) -> ArchiveFailure {
        var file = stat()
        guard !isSeekable(archive), fstat(descriptor, &file) == 0, archive_filter_bytes(archive, -1) < file.st_size else { return .damaged }
        return .brokenStream
    }

    private static func isBareRaw(_ archive: OpaquePointer) -> Bool {
        archive_format(archive) & formatMask == rawFormat && isUncompressed(archive)
    }

    private static func isSeekable(_ archive: OpaquePointer) -> Bool {
        let format = archive_format(archive) & formatMask
        return format == zipFormat || ((format == tarFormat || format == isoFormat) && isUncompressed(archive))
    }

    private static func isUncompressed(_ archive: OpaquePointer) -> Bool {
        archive_filter_count(archive) == 1 && archive_filter_code(archive, 0) == 0
    }

    private static func path(of header: OpaquePointer) -> String {
        if let utf8 = archive_entry_pathname_utf8(header) { return String(cString: utf8) }
        guard let raw = archive_entry_pathname(header) else { return "" }
        return name(cString: raw)
    }

    static func name(cString raw: UnsafePointer<CChar>) -> String {
        String(validatingCString: raw) ?? String(cString: raw, encoding: dosLatinUS) ?? String(cString: raw)
    }

    private static let dosLatinUS = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
}
