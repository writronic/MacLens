import Foundation

struct RARDecoder {
    static let windowSize = 1 << 22
    static let mask = windowSize - 1
    static let controlCap = 1024

    private var window = [UInt8](repeating: 0, count: windowSize)
    private(set) var written = 0
    private var taken = 0
    private var bits = RARBits([])
    private(set) var ppm = RARPPMd()
    private(set) var lz = RARLZ()
    private(set) var isPPM = true
    private(set) var escape: UInt8 = 2
    private var needsHeader = true
    private(set) var ended = true
    private var entryStart = 0
    private var unpacked: UInt64 = 0
    private var controls = 0
    private(set) var ppmBlocks = 0
    private(set) var lzBlocks = 0
    private(set) var filters = RARFilters()
    private var ready: [UInt8] = []
    private var readyStart = 0
    var scripted: [UInt8]?

    mutating func begin(_ next: RARBits, size: UInt64, reset: Bool) throws {
        if reset {
            needsHeader = true
            escape = 2
            ppm.invalidate()
            lz.reset()
            filters.reset()
        } else {
            try drain()
        }
        ready = []
        bits = next
        unpacked = size
        entryStart = written
        taken = written
        ended = false
        controls = 0
    }

    mutating func read(into buffer: inout [UInt8], count wanted: Int) throws -> Int {
        let count = try fill(wanted)
        if taken < readyStart + ready.count {
            buffer.replaceSubrange(0..<count, with: ready[(taken - readyStart)...].prefix(count))
        } else {
            for index in 0..<count {
                buffer[index] = window[(taken + index) & Self.mask]
            }
        }
        taken += count
        return count
    }

    mutating func skip(_ wanted: Int) throws -> Int {
        let count = try fill(wanted)
        taken += count
        return count
    }

    mutating func readHeader() throws {
        bits.align()
        isPPM = try bits.bits(1) == 1
        guard isPPM else {
            lzBlocks += 1
            try lz.readTables(&bits)
            needsHeader = false
            return
        }
        ppmBlocks += 1
        let flags = Int(try bits.bits(7))
        let memory = flags & 0x20 != 0 ? (Int(try bits.byte()) + 1) << 20 : 0
        if flags & 0x40 != 0 { escape = try bits.byte() }
        if flags & 0x20 != 0 {
            var order = (flags & 0x1F) + 1
            if order > 16 { order = 16 + (order - 16) * 3 }
            guard order > 1 else { throw ArchiveFailure.damaged }
            try ppm.startRange(&bits)
            ppm.start(memory: memory, order: order)
        } else {
            guard ppm.isValid else { throw ArchiveFailure.damaged }
            try ppm.startRange(&bits)
        }
        needsHeader = false
    }

    private mutating func fill(_ wanted: Int) throws -> Int {
        let wanted = min(wanted, Self.windowSize / 2)
        while true {
            if taken < readyStart + ready.count { return min(wanted, readyStart + ready.count - taken) }
            let next = filters.next
            if written == taken, ended { return 0 }
            if next <= taken, written > taken {
                try runFilter()
                continue
            }
            if next > taken, written - taken >= wanted || written >= next || ended { return min(wanted, written - taken, next - taken) }
            try step()
        }
    }

    private mutating func runFilter() throws {
        let start = filters.next
        guard start == taken, let length = filters.queue.first?.length else { throw ArchiveFailure.damaged }
        while written < start + length {
            guard !ended else { throw ArchiveFailure.damaged }
            try step()
        }
        var data = [UInt8](repeating: 0, count: length)
        for index in 0..<length { data[index] = window[(start + index) & Self.mask] }
        try filters.run(&data, at: start - entryStart)
        ready = data
        readyStart = start
    }

    private mutating func drain() throws {
        while try skip(RARBits.chunk) > 0 {
            let produced = UInt64(taken - entryStart)
            if produced > unpacked, produced - unpacked > UInt64(Self.windowSize) { throw ArchiveFailure.damaged }
            if Task.isCancelled { throw CancellationError() }
        }
    }

    private mutating func symbol() throws -> UInt8 {
        guard scripted != nil else { return try ppm.decode(&bits) }
        guard let byte = scripted?.first else { throw ArchiveFailure.damaged }
        scripted?.removeFirst()
        return byte
    }

    private mutating func filterByte() throws -> UInt8 {
        try isPPM ? symbol() : bits.byte()
    }

    private mutating func defineFilter() throws {
        let flags = try filterByte()
        var count = Int(flags & 7) + 1
        if count == 7 {
            count += Int(try filterByte())
        } else if count == 8 {
            count = Int(try filterByte()) << 8
            count |= Int(try filterByte())
        }
        var code = [flags]
        for _ in 0..<count { code.append(try filterByte()) }
        try filters.define(code, at: written)
        try control()
    }

    private mutating func step() throws {
        if needsHeader { try readHeader() }
        guard isPPM else { return try stepLZ() }
        let byte = try symbol()
        guard byte == escape else {
            put(byte)
            return
        }
        switch try symbol() {
        case 0:
            try control()
            needsHeader = true
        case 2:
            needsHeader = true
            ended = true
        case 3:
            try defineFilter()
        case 4:
            var distance = 0
            for _ in 0..<3 {
                distance = distance << 8 | Int(try symbol())
            }
            copy(distance + 2, length: Int(try symbol()) + 32)
        case 5:
            copy(1, length: Int(try symbol()) + 4)
        default:
            put(escape)
        }
    }

    private mutating func stepLZ() throws {
        switch try lz.next(&bits) {
        case .literal(let byte):
            put(byte)
        case .match(let distance, let length):
            copy(distance, length: length)
        case .nothing:
            try control()
        case .newTable:
            try control()
            needsHeader = true
        case .endOfFile(let newTable):
            needsHeader = newTable
            ended = true
        case .filter:
            try defineFilter()
        }
    }

    private mutating func control() throws {
        controls += 1
        guard controls <= Self.controlCap else { throw ArchiveFailure.damaged }
        if Task.isCancelled { throw CancellationError() }
    }

    private mutating func put(_ byte: UInt8) {
        window[written & Self.mask] = byte
        written += 1
        controls = 0
    }

    private mutating func copy(_ distance: Int, length: Int) {
        for _ in 0..<length {
            window[written & Self.mask] = window[(written - distance) & Self.mask]
            written += 1
        }
        controls = 0
    }
}
