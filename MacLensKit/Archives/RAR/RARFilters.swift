import Foundation
import zlib

struct RARFilters {
    enum Kind {
        case e8, e8e9, itanium, delta, rgb, audio
    }

    struct Program {
        let kind: Kind?
        var length: Int
    }

    struct Block {
        let start: Int
        let length: Int
        let kind: Kind?
        let registers: [UInt32]
    }

    static let kinds: [UInt64: Kind] = [
        0x35_AD57_6887: .e8, 0x39_3CD7_E57E: .e8e9, 0x78_3769_893F: .itanium,
        0x1D_0E06_077D: .delta, 0x95_1C2C_5DC8: .rgb, 0xD8_BC85_E701: .audio,
    ]
    static let blockCap = 0x3C000
    static let chainCap = 16 * blockCap
    static let programCap = 1024
    static let queueCap = 8192
    static let codeCap = 0x10000
    static let globalCap = 0x2000 - 0x40
    static let fileSize: UInt32 = 0x100_0000
    static let itaniumMasks = [4, 4, 6, 6, 0, 0, 7, 7, 4, 4, 0, 0, 4, 4, 0, 0]

    private(set) var programs: [Program] = []
    private(set) var queue: ArraySlice<Block> = []
    private var last = 0

    var next: Int { queue.first?.start ?? .max }

    mutating func reset() {
        programs = []
        queue = []
        last = 0
    }

    mutating func define(_ code: [UInt8], at position: Int) throws {
        guard let flags = code.first else { throw ArchiveFailure.damaged }
        var reader = Reader(bytes: code)
        if flags & 0x80 != 0 {
            let value = try reader.number()
            if value == 0 {
                programs = []
                queue = []
            }
            last = value == 0 ? 0 : Int(value) - 1
        }
        let number = last
        guard number <= programs.count else { throw ArchiveFailure.damaged }
        var start = position + Int(try reader.number())
        if flags & 0x40 != 0 { start += 258 }
        let isNew = number == programs.count
        var length = isNew ? 0 : programs[number].length
        if flags & 0x20 != 0 { length = Int(try reader.number()) }
        guard length <= Self.blockCap else { throw ArchiveFailure.damaged }
        var registers = [UInt32](repeating: 0, count: 7)
        if flags & 0x10 != 0 {
            let mask = try reader.bits(7)
            for index in 0..<7 where mask & 1 << index != 0 {
                registers[index] = try reader.number()
            }
        }
        if isNew {
            let size = Int(try reader.number())
            guard (1...Self.codeCap).contains(size), programs.count < Self.programCap else { throw ArchiveFailure.damaged }
            var bytes = [UInt8](repeating: 0, count: size)
            for index in 0..<size { bytes[index] = UInt8(try reader.bits(8)) }
            guard bytes.dropFirst().reduce(0, ^) == bytes[0] else { throw ArchiveFailure.damaged }
            let fingerprint = UInt64(size) << 32 | UInt64(crc32(0, bytes, uInt(size)))
            programs.append(Program(kind: Self.kinds[fingerprint], length: length))
        } else {
            programs[number].length = length
        }
        if flags & 0x08 != 0 {
            let size = Int(try reader.number())
            guard size <= Self.globalCap else { throw ArchiveFailure.damaged }
            for _ in 0..<size { _ = try reader.bits(8) }
        }
        guard queue.count < Self.queueCap, start >= queue.last?.start ?? start else { throw ArchiveFailure.damaged }
        queue.append(Block(start: start, length: length, kind: programs[number].kind, registers: registers))
    }

    mutating func run(_ data: inout [UInt8], at position: Int) throws {
        guard let first = queue.popFirst() else { throw ArchiveFailure.damaged }
        try Self.apply(first, to: &data, at: position)
        var work = data.count
        while let chained = queue.first, chained.start == first.start {
            work += data.count
            guard chained.length == data.count, work <= Self.chainCap else { throw ArchiveFailure.damaged }
            if Task.isCancelled { throw CancellationError() }
            queue.removeFirst()
            try Self.apply(chained, to: &data, at: position)
        }
        if queue.isEmpty { queue = [] }
        guard next >= first.start + first.length else { throw ArchiveFailure.damaged }
    }

    static func apply(_ block: Block, to data: inout [UInt8], at position: Int) throws {
        switch block.kind {
        case .e8:
            e8(&data, at: position, alsoE9: false)
        case .e8e9:
            e8(&data, at: position, alsoE9: true)
        case .itanium:
            itanium(&data, at: position)
        case .delta:
            try delta(&data, channels: Int(block.registers[0]))
        case .rgb:
            try rgb(&data, width: Int(block.registers[0]), start: Int(block.registers[1]))
        case .audio:
            try audio(&data, channels: Int(block.registers[0]))
        case nil:
            throw ArchiveFailure.damaged
        }
    }

    static func e8(_ data: inout [UInt8], at position: Int, alsoE9: Bool) {
        let base = UInt32(truncatingIfNeeded: position)
        var index = 0
        while index + 5 <= data.count {
            guard data[index] == 0xE8 || (alsoE9 && data[index] == 0xE9) else {
                index += 1
                continue
            }
            let current = base &+ UInt32(truncatingIfNeeded: index + 1)
            let address = word(data, at: index + 1)
            if Int32(bitPattern: address) < 0 {
                if current >= 0 &- address { setWord(&data, at: index + 1, address &+ fileSize) }
            } else if address < fileSize {
                setWord(&data, at: index + 1, address &- current)
            }
            index += 5
        }
    }

    static func itanium(_ data: inout [UInt8], at position: Int) {
        var offset = UInt32(truncatingIfNeeded: position) >> 4
        var bundle = 0
        while data.count - bundle > 21 {
            let template = Int(data[bundle] & 0x1F) - 0x10
            if template >= 0 {
                let mask = itaniumMasks[template]
                for slot in 0..<3 where mask & 1 << slot != 0 {
                    let bit = bundle * 8 + slot * 41 + 18
                    if field(data, at: bit + 24, count: 4) == 5 {
                        setField(&data, at: bit, count: 20, field(data, at: bit, count: 20) &- offset)
                    }
                }
            }
            offset &+= 1
            bundle += 16
        }
    }

    static func delta(_ data: inout [UInt8], channels: Int) throws {
        guard channels > 0 else { throw ArchiveFailure.damaged }
        var output = [UInt8](repeating: 0, count: data.count)
        var source = 0
        for channel in 0..<min(channels, data.count) {
            var last: UInt8 = 0
            for index in stride(from: channel, to: data.count, by: channels) {
                last = last &- data[source]
                source += 1
                output[index] = last
            }
        }
        data = output
    }

    static func rgb(_ data: inout [UInt8], width: Int, start: Int) throws {
        guard data.count >= 3, (3...data.count).contains(width), start <= 2 else { throw ArchiveFailure.damaged }
        var output = [UInt8](repeating: 0, count: data.count)
        var source = 0
        for channel in 0..<3 {
            var previous = 0
            for index in stride(from: channel, to: data.count, by: 3) {
                var predicted = previous
                if index >= width {
                    let upper = Int(output[index - width + 3])
                    let upperLeft = Int(output[index - width])
                    let guess = previous + upper - upperLeft
                    let left = abs(guess - previous)
                    let above = abs(guess - upper)
                    let corner = abs(guess - upperLeft)
                    if left > above || left > corner { predicted = above <= corner ? upper : upperLeft }
                }
                previous = (predicted - Int(data[source])) & 0xFF
                source += 1
                output[index] = UInt8(previous)
            }
        }
        for index in stride(from: start, to: data.count - 2, by: 3) {
            output[index] &+= output[index + 1]
            output[index + 2] &+= output[index + 1]
        }
        data = output
    }

    static func audio(_ data: inout [UInt8], channels: Int) throws {
        guard channels > 0 else { throw ArchiveFailure.damaged }
        var output = [UInt8](repeating: 0, count: data.count)
        var source = 0
        for channel in 0..<min(channels, data.count) {
            var last = 0
            var lastDelta = 0
            var count = 0
            var deltas = [0, 0, 0]
            var weights = [0, 0, 0]
            var errors = [Int](repeating: 0, count: 7)
            for index in stride(from: channel, to: data.count, by: channels) {
                let value = Int(Int8(bitPattern: data[source]))
                source += 1
                deltas[2] = deltas[1]
                deltas[1] = lastDelta - deltas[0]
                deltas[0] = lastDelta
                let predicted = (8 * last + weights[0] * deltas[0] + weights[1] * deltas[1] + weights[2] * deltas[2]) >> 3 & 0xFF
                let byte = (predicted - value) & 0xFF
                let error = value * 8
                errors[0] += abs(error)
                for k in 0..<3 {
                    errors[1 + 2 * k] += abs(error - deltas[k])
                    errors[2 + 2 * k] += abs(error + deltas[k])
                }
                lastDelta = Int(Int8(truncatingIfNeeded: byte - last))
                last = byte
                output[index] = UInt8(byte)
                if count & 0x1F == 0 {
                    var best = 0
                    for k in 1..<7 where errors[k] < errors[best] { best = k }
                    errors = [Int](repeating: 0, count: 7)
                    if best > 0 {
                        let k = (best - 1) / 2
                        if best % 2 == 1, weights[k] >= -16 { weights[k] -= 1 }
                        if best % 2 == 0, weights[k] < 16 { weights[k] += 1 }
                    }
                }
                count += 1
            }
        }
        data = output
    }

    static func word(_ data: [UInt8], at index: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(data[index + $1]) << ($1 * 8) }
    }

    static func setWord(_ data: inout [UInt8], at index: Int, _ value: UInt32) {
        for byte in 0..<4 { data[index + byte] = UInt8(truncatingIfNeeded: value >> (byte * 8)) }
    }

    static func field(_ data: [UInt8], at bit: Int, count: Int) -> UInt32 {
        word(data, at: bit / 8) >> (bit % 8) & (UInt32.max >> (32 - count))
    }

    static func setField(_ data: inout [UInt8], at bit: Int, count: Int, _ value: UInt32) {
        let mask = (UInt32.max >> (32 - count)) << (bit % 8)
        setWord(&data, at: bit / 8, word(data, at: bit / 8) & ~mask | (value << (bit % 8)) & mask)
    }

    struct Reader {
        let bytes: [UInt8]
        var bit = 8

        mutating func bits(_ count: Int) throws -> UInt32 {
            guard bit + count <= bytes.count * 8 else { throw ArchiveFailure.damaged }
            var value: UInt32 = 0
            for _ in 0..<count {
                value = value << 1 | UInt32(bytes[bit >> 3] >> (7 - bit & 7) & 1)
                bit += 1
            }
            return value
        }

        mutating func number() throws -> UInt32 {
            switch try bits(2) {
            case 0:
                return try bits(4)
            case 1:
                let value = try bits(8)
                guard value < 16 else { return value }
                return try 0xFFFF_FF00 | value << 4 | bits(4)
            case 2:
                return try bits(16)
            default:
                return try bits(32)
            }
        }
    }
}
