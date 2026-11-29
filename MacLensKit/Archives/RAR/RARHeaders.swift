import Darwin
import Foundation
import MacLensInterface
import zlib

struct RARSource {
    let handle: FileHandle
    let size: UInt64

    init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        size = try handle.seekToEnd()
    }

    func bytes(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw ArchiveFailure.damaged }
        return [UInt8](data)
    }
}

struct RARCursor {
    let bytes: [UInt8]
    var index: Int

    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= bytes.count - index else { throw ArchiveFailure.damaged }
        defer { index += count }
        return Array(bytes[index..<index + count])
    }

    mutating func byte() throws -> UInt8 {
        UInt8(try number(1))
    }

    mutating func number(_ count: Int) throws -> UInt64 {
        try take(count).reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}

struct RARBlock {
    let offset: UInt64
    let type: UInt8
    let flags: UInt16
    let header: [UInt8]
    let dataSize: UInt64

    var dataStart: UInt64 { offset + UInt64(header.count) }
}

struct RAREntry {
    let path: String
    let isRegular: Bool
    let isEncrypted: Bool
    let modified: Date
    let size: Int64
    let flags: UInt16
    let version: UInt8
    let method: UInt8
    let crc: UInt32
    let dataStart: UInt64
    let packedSize: UInt64
    let unpacked: UInt64

    var isStored: Bool { method == RARHeaders.stored }
    var isCoded: Bool { !isStored && packedSize > 0 }
    var isSolid: Bool { flags & RARHeaders.solidEntry != 0 }
}

enum RARHeaders {
    static let marker: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]
    static let blockCap = 1 << 20
    static let lockedHeaders: UInt16 = 0x0080
    static let longBlock: UInt16 = 0x8000
    static let split: UInt16 = 0x0003
    static let password: UInt16 = 0x0004
    static let solidEntry: UInt16 = 0x0010
    static let large: UInt16 = 0x0100
    static let unicode: UInt16 = 0x0200
    static let salt: UInt16 = 0x0400
    static let extTime: UInt16 = 0x1000
    static let fileType: UInt8 = 0x74
    static let serviceType: UInt8 = 0x7A
    static let endType: UInt8 = 0x7B
    static let stored: UInt8 = 0x30
    static let decodedVersions: Set<UInt8> = [29, 36]

    static func takesSolidReader(_ url: URL) -> Bool {
        mainFlags(url).map { $0 & lockedHeaders == 0 } ?? false
    }

    static func mainFlags(_ url: URL) -> UInt16? {
        guard let source = try? RARSource(url), let main = try? mainHeader(source) else { return nil }
        return main.flags
    }

    static func mainHeader(_ source: RARSource) throws -> (flags: UInt16, end: UInt64)? {
        guard source.size >= 20 else { return nil }
        var cursor = RARCursor(bytes: try source.bytes(at: 0, count: 14), index: 0)
        guard try cursor.take(7) == marker else { return nil }
        _ = try cursor.take(2)
        guard try cursor.byte() == 0x73 else { return nil }
        let flags = UInt16(try cursor.number(2))
        let size = try cursor.number(2)
        guard size >= 13, size <= source.size - 7 else { return nil }
        return (flags, 7 + size)
    }

    static func walk(_ source: RARSource, from start: UInt64, _ visit: (RARBlock) throws -> Bool) throws {
        var offset = start
        var count = 0
        while offset <= source.size, source.size - offset >= 7 {
            count += 1
            guard count <= blockCap else { throw ArchiveFailure.damaged }
            let head = try source.bytes(at: offset, count: 7)
            var cursor = RARCursor(bytes: head, index: 2)
            let type = try cursor.byte()
            let flags = UInt16(try cursor.number(2))
            let size = Int(try cursor.number(2))
            guard (0x72...0x7B).contains(type) else { throw ArchiveFailure.damaged }
            let isFile = type == fileType || type == serviceType
            let minimum = isFile ? 32 : (flags & longBlock != 0 ? 11 : 7)
            guard size >= minimum, UInt64(size) <= source.size - offset else { throw ArchiveFailure.damaged }
            let header = head + (try source.bytes(at: offset + 7, count: size - 7))
            var fields = RARCursor(bytes: header, index: 7)
            var dataSize: UInt64 = 0
            if isFile {
                dataSize = try fields.number(4)
                if flags & large != 0 {
                    fields.index = 32
                    dataSize |= try fields.number(4) << 32
                }
            } else if flags & longBlock != 0 {
                dataSize = try fields.number(4)
            }
            guard dataSize <= source.size - offset - UInt64(size) else { throw ArchiveFailure.damaged }
            if try visit(RARBlock(offset: offset, type: type, flags: flags, header: header, dataSize: dataSize)) { return }
            if type == endType { return }
            offset += UInt64(size) + dataSize
        }
    }

    static func checkCRC(_ block: RARBlock) throws {
        let rest = Array(block.header.dropFirst(2))
        var cursor = RARCursor(bytes: block.header, index: 0)
        let stored = try cursor.number(2)
        guard UInt64(crc32(0, rest, uInt(rest.count)) & 0xFFFF) == stored else { throw ArchiveFailure.damaged }
    }

    static func entry(_ block: RARBlock) throws -> RAREntry {
        var cursor = RARCursor(bytes: block.header, index: 11)
        var unpacked = try cursor.number(4)
        let host = try cursor.byte()
        let crc = UInt32(try cursor.number(4))
        let dosTime = UInt32(try cursor.number(4))
        let version = try cursor.byte()
        let method = try cursor.byte()
        if method != stored, !decodedVersions.contains(version) { throw MacLensError.unsupportedFormat }
        try checkCRC(block)
        let nameSize = Int(try cursor.number(2))
        let attributes = UInt32(try cursor.number(4))
        if block.flags & large != 0 {
            _ = try cursor.take(4)
            unpacked |= try cursor.number(4) << 32
        }
        let nameField = try cursor.take(nameSize)
        if block.flags & salt != 0 { _ = try cursor.take(8) }
        var modified = dosDate(dosTime)
        if block.flags & extTime != 0 { modified = try extendedTime(&cursor, modified: modified) }
        let mode = try self.mode(host: host, attributes: attributes)
        let isLink = mode & S_IFMT == S_IFLNK
        guard let size = Int64(exactly: isLink ? 0 : unpacked) else { throw ArchiveFailure.damaged }
        return RAREntry(
            path: name(nameField, unicode: block.flags & unicode != 0),
            isRegular: mode & S_IFMT == S_IFREG,
            isEncrypted: block.flags & password != 0,
            modified: Date(timeIntervalSince1970: TimeInterval(modified)),
            size: size,
            flags: block.flags,
            version: version,
            method: method,
            crc: crc,
            dataStart: block.dataStart,
            packedSize: block.dataSize,
            unpacked: unpacked
        )
    }

    static func mode(host: UInt8, attributes: UInt32) throws -> mode_t {
        switch host {
        case 0, 1, 2: attributes & 0x10 != 0 ? S_IFDIR : S_IFREG
        case 3, 4, 5: mode_t(truncatingIfNeeded: attributes)
        default: throw ArchiveFailure.damaged
        }
    }

    static func dosDate(_ dos: UInt32) -> Int {
        var parts = tm()
        parts.tm_sec = Int32(2 * (dos & 0x1F))
        parts.tm_min = Int32((dos >> 5) & 0x3F)
        parts.tm_hour = Int32((dos >> 11) & 0x1F)
        parts.tm_mday = Int32((dos >> 16) & 0x1F)
        parts.tm_mon = Int32((dos >> 21) & 0x0F) - 1
        parts.tm_year = Int32((dos >> 25) & 0x7F) + 80
        parts.tm_isdst = -1
        return mktime(&parts)
    }

    static func extendedTime(_ cursor: inout RARCursor, modified: Int) throws -> Int {
        let flags = try cursor.number(2)
        var result = modified
        for index in stride(from: 3, through: 0, by: -1) {
            let mode = flags >> (index * 4)
            guard mode & 8 != 0 else { continue }
            var stamp = index == 3 ? result : 0
            if stamp == 0 { stamp = dosDate(UInt32(try cursor.number(4))) }
            _ = try cursor.take(Int(mode & 3))
            if mode & 4 != 0 { stamp += 1 }
            if index == 3 { result = stamp }
        }
        return result
    }

    static func name(_ field: [UInt8], unicode: Bool) -> String {
        guard unicode, let zero = field.firstIndex(of: 0) else {
            let bytes = field.prefix { $0 != 0 }.map { $0 == 0x5C ? CChar(0x2F) : CChar(bitPattern: $0) }
            return ArchiveFile.name(cString: bytes + [0])
        }
        let units = unicodeName(field, from: zero + 1).map { $0 == 0x5C ? 0x2F : $0 }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }

    static func unicodeName(_ field: [UInt8], from start: Int) -> [UInt16] {
        let end = field.count
        var offset = start
        var units: [UInt16] = []
        let high = offset < end ? UInt16(field[offset]) : 0
        if offset < end { offset += 1 }
        var flagByte: UInt8 = 0
        var flagBits = 0
        while offset < end, units.count < end {
            if flagBits == 0 {
                flagByte = field[offset]
                offset += 1
                flagBits = 8
            }
            flagBits -= 2
            switch (flagByte >> flagBits) & 3 {
            case 0:
                guard offset < end else { continue }
                units.append(UInt16(field[offset]))
                offset += 1
            case 1:
                guard offset < end else { continue }
                units.append(high << 8 | UInt16(field[offset]))
                offset += 1
            case 2:
                guard offset + 1 < end else {
                    offset = end
                    continue
                }
                units.append(UInt16(field[offset + 1]) << 8 | UInt16(field[offset]))
                offset += 2
            default:
                guard offset < end else { continue }
                var length = field[offset]
                offset += 1
                var extra: UInt8 = 0
                var upper: UInt16 = 0
                if length & 0x80 != 0 {
                    guard offset < end else { continue }
                    extra = field[offset]
                    offset += 1
                    upper = high
                }
                length = (length & 0x7F) + 2
                while length > 0, units.count < end {
                    units.append(upper << 8 | UInt16(field[units.count] &+ extra))
                    length -= 1
                }
            }
        }
        return units
    }
}
