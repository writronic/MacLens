import Foundation

struct RARLZ {
    enum Step: Equatable {
        case literal(UInt8)
        case match(distance: Int, length: Int)
        case nothing
        case newTable
        case endOfFile(newTable: Bool)
        case filter
    }

    static let mainSize = 299
    static let offsetSize = 60
    static let lowSize = 17
    static let lengthSize = 28
    static let tableSize = mainSize + offsetSize + lowSize + lengthSize
    static let preSize = 20

    static let lengthBase = [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224]
    static let lengthBits = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5]
    static let offsetBase = [
        0, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048, 3072, 4096, 6144, 8192, 12288,
        16384, 24576, 32768, 49152, 65536, 98304, 131072, 196608, 262144, 327680, 393216, 458752, 524288, 589824, 655360, 720896,
        786432, 851968, 917504, 983040, 1048576, 1310720, 1572864, 1835008, 2097152, 2359296, 2621440, 2883584, 3145728, 3407872,
        3670016, 3932160,
    ]
    static let offsetBits = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18,
    ]
    static let shortBase = [0, 4, 8, 16, 32, 64, 128, 192]
    static let shortBits = [2, 2, 3, 4, 5, 6, 6, 6]

    private(set) var lengths = [UInt8](repeating: 0, count: tableSize)
    private var main = RARHuffman()
    private var offset = RARHuffman()
    private var low = RARHuffman()
    private var length = RARHuffman()
    private(set) var distances = [0, 0, 0, 0]
    private(set) var lastLength = 0
    private(set) var lowOffset = 0
    private(set) var lowRepeats = 0

    mutating func reset() {
        lengths = [UInt8](repeating: 0, count: Self.tableSize)
        distances = [0, 0, 0, 0]
        lastLength = 0
    }

    mutating func readTables(_ bits: inout RARBits) throws {
        lowOffset = 0
        lowRepeats = 0
        if try bits.bits(1) == 0 {
            lengths = [UInt8](repeating: 0, count: Self.tableSize)
        }
        var pre = [UInt8](repeating: 0, count: Self.preSize)
        var index = 0
        while index < Self.preSize {
            let value = UInt8(try bits.bits(4))
            if value == 0xF {
                let zeros = Int(try bits.bits(4))
                if zeros > 0 {
                    index += zeros + 2
                    continue
                }
            }
            pre[index] = value
            index += 1
        }
        let code = try RARHuffman(pre[...])
        index = 0
        while index < Self.tableSize {
            let value = try code.decode(&bits)
            switch value {
            case 0..<16:
                lengths[index] = (lengths[index] + UInt8(value)) & 0xF
                index += 1
            case 16, 17:
                guard index > 0 else { throw ArchiveFailure.damaged }
                let count = value == 16 ? Int(try bits.bits(3)) + 3 : Int(try bits.bits(7)) + 11
                for _ in 0..<min(count, Self.tableSize - index) {
                    lengths[index] = lengths[index - 1]
                    index += 1
                }
            default:
                let count = value == 18 ? Int(try bits.bits(3)) + 3 : Int(try bits.bits(7)) + 11
                for _ in 0..<min(count, Self.tableSize - index) {
                    lengths[index] = 0
                    index += 1
                }
            }
        }
        var start = 0
        main = try table(&start, Self.mainSize)
        offset = try table(&start, Self.offsetSize)
        low = try table(&start, Self.lowSize)
        length = try table(&start, Self.lengthSize)
    }

    mutating func next(_ bits: inout RARBits) throws -> Step {
        let symbol = try main.decode(&bits)
        switch symbol {
        case 0..<256:
            return .literal(UInt8(symbol))
        case 256:
            if try bits.bits(1) == 1 { return .newTable }
            return .endOfFile(newTable: try bits.bits(1) == 1)
        case 257:
            return .filter
        case 258:
            guard lastLength > 0 else { return .nothing }
        case 259...262:
            let index = symbol - 259
            let distance = distances[index]
            distances.remove(at: index)
            distances.insert(distance, at: 0)
            lastLength = try lengthValue(try length.decode(&bits), &bits) + 2
        case 263...270:
            let index = symbol - 263
            remember(Self.shortBase[index] + 1 + Int(try bits.bits(Self.shortBits[index])))
            lastLength = 2
        default:
            var length = try lengthValue(symbol - 271, &bits) + 3
            let index = try offset.decode(&bits)
            var distance = Self.offsetBase[index] + 1
            let extra = Self.offsetBits[index]
            if extra >= 4 {
                distance += Int(try bits.bits(extra - 4)) << 4
                if lowRepeats > 0 {
                    lowRepeats -= 1
                    distance += lowOffset
                } else {
                    let lowSymbol = try low.decode(&bits)
                    if lowSymbol == 16 {
                        lowRepeats = 15
                        distance += lowOffset
                    } else {
                        distance += lowSymbol
                        lowOffset = lowSymbol
                    }
                }
            } else {
                distance += Int(try bits.bits(extra))
            }
            if distance >= 0x2000 { length += 1 }
            if distance >= 0x40000 { length += 1 }
            remember(distance)
            lastLength = length
        }
        return .match(distance: distances[0], length: lastLength)
    }

    private func lengthValue(_ index: Int, _ bits: inout RARBits) throws -> Int {
        Self.lengthBase[index] + Int(try bits.bits(Self.lengthBits[index]))
    }

    private mutating func remember(_ distance: Int) {
        distances.removeLast()
        distances.insert(distance, at: 0)
    }

    private mutating func table(_ start: inout Int, _ size: Int) throws -> RARHuffman {
        defer { start += size }
        return try RARHuffman(lengths[start..<start + size])
    }
}
