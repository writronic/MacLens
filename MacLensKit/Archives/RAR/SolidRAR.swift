import Foundation
import zlib

final class SolidRAR {
    let entries: [RAREntry]
    private let throwawayCap: UInt64
    private let source: RARSource
    private var decoder: RARDecoder?
    private var decoded: Int?
    private var broken = false
    private var position = 0
    private var selected: RAREntry?
    private var started = false
    private var offset: UInt64 = 0
    private var left: UInt64 = 0
    private var crc: uLong = 0

    init(_ url: URL, cap: Int64 = ArchiveFile.Limits().entrySize) throws {
        throwawayCap = UInt64(clamping: cap)
        source = try RARSource(url)
        guard let main = try RARHeaders.mainHeader(source), main.flags & RARHeaders.lockedHeaders == 0 else { throw ArchiveFailure.damaged }
        var found: [RAREntry] = []
        try RARHeaders.walk(source, from: main.end) { block in
            if block.type == RARHeaders.fileType {
                found.append(try RARHeaders.entry(block))
            } else if block.type == RARHeaders.serviceType {
                try RARHeaders.checkCRC(block)
            }
            return false
        }
        entries = found
    }

    var descriptor: Int32 { source.handle.fileDescriptor }
    var decodedBytes: Int { decoder?.written ?? 0 }
    var ppmBlocks: Int { decoder?.ppmBlocks ?? 0 }
    var lzBlocks: Int { decoder?.lzBlocks ?? 0 }

    func select(_ position: Int) -> RAREntry? {
        self.position = position
        selected = entries.indices.contains(position) ? entries[position] : nil
        offset = selected?.dataStart ?? 0
        left = selected.map { $0.isCoded ? $0.unpacked : $0.packedSize } ?? 0
        crc = 0
        started = false
        return selected
    }

    func read(into buffer: inout [UInt8]) -> Int {
        guard let entry = selected else { return ArchiveFile.fatal }
        guard !entry.isEncrypted, entry.flags & RARHeaders.split == 0 else { return ArchiveFile.failed }
        guard entry.isCoded else { return copyStored(entry, into: &buffer) }
        guard left > 0 else { return UInt32(crc) == entry.crc ? 0 : ArchiveFile.failed }
        do {
            if !started {
                try prepare(position)
                started = true
            }
            let count = try decoder!.read(into: &buffer, count: Int(min(UInt64(buffer.count), left)))
            guard count > 0 else { return ArchiveFile.failed }
            crc = crc32(crc, buffer, uInt(count))
            left -= UInt64(count)
            return count
        } catch {
            broken = true
            return ArchiveFile.fatal
        }
    }

    private func copyStored(_ entry: RAREntry, into buffer: inout [UInt8]) -> Int {
        guard entry.packedSize == entry.unpacked else { return ArchiveFile.failed }
        guard left > 0 else { return UInt32(crc) == entry.crc ? 0 : ArchiveFile.failed }
        let count = Int(min(UInt64(buffer.count), left))
        guard let bytes = try? source.bytes(at: offset, count: count) else { return ArchiveFile.fatal }
        buffer.replaceSubrange(0..<count, with: bytes)
        crc = crc32(crc, bytes, uInt(count))
        offset += UInt64(count)
        left -= UInt64(count)
        return count
    }

    private func prepare(_ target: Int) throws {
        guard !broken else { throw ArchiveFailure.damaged }
        var pending: [Int] = []
        var continuing = false
        var index = target
        while true {
            let entry = entries[index]
            if entry.isCoded {
                if index == decoded {
                    continuing = true
                    break
                }
                pending.append(index)
                if !entry.isSolid { break }
            }
            guard index > 0 else { break }
            index -= 1
        }
        if continuing, let decoded, entries[decoded].unpacked > throwawayCap { throw ArchiveFailure.damaged }
        if decoder == nil { decoder = RARDecoder() }
        let first = pending.last
        for index in pending.reversed() {
            let entry = entries[index]
            guard !entry.isEncrypted, entry.flags & RARHeaders.split == 0 else { throw ArchiveFailure.damaged }
            try decoder!.begin(RARBits(source, at: entry.dataStart, size: entry.packedSize), size: entry.unpacked, reset: index == first && !continuing)
            decoded = index
            if index != target { try discard(entry.unpacked) }
        }
    }

    private func discard(_ size: UInt64) throws {
        guard size <= throwawayCap else { throw ArchiveFailure.damaged }
        var left = size
        while left > 0 {
            let count = try decoder!.skip(Int(min(left, UInt64(RARBits.chunk))))
            guard count > 0 else { return }
            left -= UInt64(count)
            if Task.isCancelled { throw CancellationError() }
        }
    }
}
