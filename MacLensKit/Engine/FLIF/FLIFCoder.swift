import Foundation
import MacLensInterface

struct FLIFChanceTable {
    let next: [UInt16]

    static let standard = FLIFChanceTable(cut: 2, alpha: 0xFFFF_FFFF / 19)

    init(cut: Int, alpha: UInt64) {
        let size = 4096
        let top = size - cut
        let one: UInt64 = 1 << 32
        var ones = [UInt16](repeating: 0, count: size)
        var last = 0
        var p = one / 2
        for _ in 0..<(size / 2) {
            var scaled = Int((UInt64(size) * p + one / 2) >> 32)
            if scaled <= last { scaled = last + 1 }
            if last != 0, last < size, scaled <= top { ones[last] = UInt16(scaled) }
            p += ((one - p) * alpha + one / 2) >> 32
            last = scaled
        }
        if size - top <= top {
            for state in (size - top)...top where ones[state] == 0 {
                var q = (UInt64(state) * one + UInt64(size / 2)) / UInt64(size)
                q += ((one - q) * alpha + one / 2) >> 32
                var scaled = Int((UInt64(size) * q + one / 2) >> 32)
                if scaled <= state { scaled = state + 1 }
                if scaled > top { scaled = top }
                ones[state] = UInt16(scaled)
            }
        }
        var zeros = [UInt16](repeating: 0, count: size)
        for state in 1..<size { zeros[state] = UInt16(size - Int(ones[size - state])) }
        next = zeros + ones
    }
}

enum FLIFChances {
    static let zero = 0
    static let sign = 1
    static let exponent = 2
    static let mantissa = 36

    static let initial: [UInt16] = {
        let exponents: [UInt16] = [1000, 1200, 1500, 1750, 2000, 2300, 2800, 2400, 2300, 2048, 2048, 2048, 2048, 2048, 2048, 2048, 2048]
        let mantissas: [UInt16] = [1900, 1850, 1800, 1750, 1650, 1600, 1600, 2048, 2048, 2048, 2048, 2048, 2048, 2048, 2048, 2048, 2048, 2048]
        return [1000, 2048] + exponents.flatMap { [$0, $0] } + mantissas
    }()
}

struct FLIFRangeDecoder {
    private let bytes: [UInt8]
    private var position: Int
    private var range: UInt64 = 1 << 24
    private var low: UInt64 = 0

    init(_ bytes: [UInt8], at position: Int) throws {
        self.bytes = bytes
        self.position = position
        for _ in 0..<3 {
            let next = try byte()
            low = low << 8 | next
        }
    }

    private mutating func byte() throws -> UInt64 {
        guard position < bytes.count else { throw MacLensError.damaged }
        position += 1
        return UInt64(bytes[position - 1])
    }

    private mutating func normalize() throws {
        while range <= 1 << 16 {
            let next = try byte()
            low = low << 8 | next
            range <<= 8
        }
        guard low < range else { throw MacLensError.damaged }
    }

    private mutating func decide(_ chance: UInt64) -> Bool {
        if low >= range - chance {
            low -= range - chance
            range = chance
            return true
        }
        range -= chance
        return false
    }

    mutating func bit() throws -> Bool {
        try normalize()
        return decide(range >> 1)
    }

    mutating func bit(_ chances: inout [UInt16], _ index: Int, _ table: FLIFChanceTable) throws -> Bool {
        try normalize()
        let state = chances[index]
        let bit = decide((range * UInt64(state) + 0x800) >> 12)
        chances[index] = table.next[(bit ? 4096 : 0) + Int(state)]
        return bit
    }

    mutating func uniform(_ low: Int, _ high: Int) throws -> Int {
        guard low <= high else { throw MacLensError.damaged }
        var min = low
        var length = high - low
        while length > 0 {
            let half = length / 2
            if try bit() {
                min += half + 1
                length -= half + 1
            } else {
                length = half
            }
        }
        return min
    }

    mutating func symbol(_ min: Int, _ max: Int, _ chances: inout [UInt16], _ table: FLIFChanceTable) throws -> Int {
        guard min <= max else { throw MacLensError.damaged }
        if min == max { return min }
        if try bit(&chances, FLIFChances.zero, table) { return 0 }
        var positive = min >= 0
        if min < 0, max > 0 { positive = try bit(&chances, FLIFChances.sign, table) }
        let limit = positive ? max : -min
        let top = Int.bitWidth - 1 - limit.leadingZeroBitCount
        var exponent = 0
        while exponent < top {
            let index = FLIFChances.exponent + exponent << 1 + (positive ? 1 : 0)
            guard index < FLIFChances.mantissa else { throw MacLensError.damaged }
            if try bit(&chances, index, table) { break }
            exponent += 1
        }
        var have = 1 << exponent
        var left = have - 1
        var position = exponent
        while position > 0 {
            left >>= 1
            position -= 1
            let withOne = have | 1 << position
            if withOne > limit { continue }
            if have | left >= 1 {
                if try bit(&chances, FLIFChances.mantissa + position, table) { have = withOne }
            } else {
                have = withOne
            }
        }
        return positive ? have : -have
    }

    mutating func shifted(_ min: Int, _ max: Int, _ chances: inout [UInt16], _ table: FLIFChanceTable) throws -> Int {
        if min > 0 { return try symbol(0, max - min, &chances, table) + min }
        if max < 0 { return try symbol(min - max, 0, &chances, table) + max }
        return try symbol(min, max, &chances, table)
    }
}
