import Foundation
import MacLensInterface

struct CompoundFile {
    struct Entry {
        let name: String
        let type: UInt8
        let left: UInt32
        let right: UInt32
        let child: UInt32
        let start: UInt32
        let size: Int
    }

    static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    static let storage: UInt8 = 1
    static let stream: UInt8 = 2
    private static let root: UInt8 = 5
    private static let endOfChain: UInt32 = 0xFFFF_FFFE
    private static let noStream: UInt32 = 0xFFFF_FFFF
    private static let miniSectorSize = 64
    private static let miniStreamCutoff = 4096
    private static let entrySize = 128

    let entries: [Entry]
    private let data: Data
    private let sectorSize: Int
    private let fat: [UInt32]
    private let miniFAT: [UInt32]
    private let miniStream: Data

    init(_ data: Data) throws {
        guard data.starts(with: Self.signature) else { throw MacLensError.unsupportedFormat }
        self.data = data
        let header = try data.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            let major = try bytes.u16(26)
            let shift = try bytes.u16(30)
            guard try bytes.u16(28) == 0xFFFE, try bytes.u16(32) == 6,
                  major == 3 && shift == 9 || major == 4 && shift == 12 else { throw MacLensError.damaged }
            return (
                major: Int(major), sectorSize: 1 << Int(shift), fatCount: try bytes.int(44), directory: try bytes.u32(48),
                miniFAT: try bytes.u32(60), difat: try bytes.u32(68), difatCount: try bytes.int(72),
                listed: try (0..<109).map { try bytes.u32(76 + $0 * 4) }
            )
        }
        let sectorSize = header.sectorSize
        self.sectorSize = sectorSize
        guard data.count >= sectorSize else { throw MacLensError.damaged }
        let sectorCount = (data.count - sectorSize + sectorSize - 1) / sectorSize
        guard header.fatCount <= sectorCount, header.difatCount <= sectorCount else { throw MacLensError.damaged }
        var fatSectors = Array(header.listed.prefix(header.fatCount))
        var difat = header.difat
        let perDIFAT = sectorSize / 4 - 1
        for _ in 0..<header.difatCount where fatSectors.count < header.fatCount {
            let sector = try Self.sector(data, Int(difat), size: sectorSize)
            fatSectors += Array(sector.prefix(min(perDIFAT, header.fatCount - fatSectors.count)))
            difat = sector[perDIFAT]
        }
        guard fatSectors.count == header.fatCount else { throw MacLensError.damaged }
        let fat = try fatSectors.flatMap { try Self.sector(data, Int($0), size: sectorSize) }
        self.fat = fat
        let directory = try Self.read(header.directory, size: nil, table: fat, unit: sectorSize, base: sectorSize, from: data)
        let entries = try directory.withUnsafeBytes { raw in
            let bytes = MetafileBytes(bytes: raw)
            return try (0..<raw.count / Self.entrySize).map { index in
                let at = index * Self.entrySize
                let length = Int(try bytes.u16(at + 64))
                guard length <= 64, length % 2 == 0 else { throw MacLensError.damaged }
                let low = UInt64(try bytes.u32(at + 120))
                let high = header.major == 4 ? UInt64(try bytes.u32(at + 124)) : 0
                return Entry(
                    name: try bytes.utf16(at, count: max(0, length / 2 - 1)), type: try bytes.u8(at + 66),
                    left: try bytes.u32(at + 68), right: try bytes.u32(at + 72), child: try bytes.u32(at + 76),
                    start: try bytes.u32(at + 116), size: Int(clamping: high << 32 | low)
                )
            }
        }
        self.entries = entries
        guard let rootEntry = entries.first, rootEntry.type == Self.root else { throw MacLensError.damaged }
        let miniFATBytes = try Self.read(header.miniFAT, size: nil, table: fat, unit: sectorSize, base: sectorSize, from: data)
        miniFAT = miniFATBytes.withUnsafeBytes { raw in (0..<raw.count / 4).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self).littleEndian } }
        miniStream = rootEntry.size > 0
            ? try Self.read(rootEntry.start, size: rootEntry.size, table: fat, unit: sectorSize, base: sectorSize, from: data)
            : Data()
    }

    func children(of index: Int) throws -> [Int] {
        guard entries.indices.contains(index) else { throw MacLensError.damaged }
        var visited = Set<UInt32>()
        var pending = [entries[index].child]
        var found: [Int] = []
        while let next = pending.popLast() {
            guard next != Self.noStream else { continue }
            guard Int(next) < entries.count, visited.insert(next).inserted else { throw MacLensError.damaged }
            let entry = entries[Int(next)]
            found.append(Int(next))
            pending += [entry.left, entry.right]
        }
        return found
    }

    func child(_ name: String, of index: Int) throws -> Int? {
        try children(of: index).first { entries[$0].name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func stream(_ index: Int) throws -> Data {
        guard entries.indices.contains(index), entries[index].type == Self.stream else { throw MacLensError.damaged }
        let entry = entries[index]
        if entry.size < Self.miniStreamCutoff {
            return try Self.read(entry.start, size: entry.size, table: miniFAT, unit: Self.miniSectorSize, base: 0, from: miniStream)
        }
        return try Self.read(entry.start, size: entry.size, table: fat, unit: sectorSize, base: sectorSize, from: data)
    }

    private static func sector(_ data: Data, _ index: Int, size: Int) throws -> [UInt32] {
        let (offset, overflow) = (index + 1).multipliedReportingOverflow(by: size)
        guard index >= 0, !overflow, offset <= data.count - size else { throw MacLensError.damaged }
        return data.withUnsafeBytes { raw in (0..<size / 4).map { raw.loadUnaligned(fromByteOffset: offset + $0 * 4, as: UInt32.self).littleEndian } }
    }

    private static func read(_ start: UInt32, size: Int?, table: [UInt32], unit: Int, base: Int, from source: Data) throws -> Data {
        if let size { guard size >= 0, size <= source.count else { throw MacLensError.damaged } }
        var output = Data()
        output.reserveCapacity(size ?? 0)
        var visited = [Bool](repeating: false, count: table.count)
        var sector = start
        while size.map({ output.count < $0 }) ?? (sector != endOfChain) {
            guard Int(sector) < table.count, !visited[Int(sector)] else { throw MacLensError.damaged }
            visited[Int(sector)] = true
            let offset = base + Int(sector) * unit
            let length = min(unit, (size ?? Int.max) - output.count)
            guard offset <= source.count else { throw MacLensError.damaged }
            let available = min(length, source.count - offset)
            guard available == length || size == nil && available > 0 else { throw MacLensError.damaged }
            output.append(source[source.startIndex + offset ..< source.startIndex + offset + available])
            sector = table[Int(sector)]
        }
        return output
    }
}
