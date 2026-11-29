import Foundation

struct RARHuffman {
    static let longest = 15
    static let quickBits = 10

    private var limit = [Int](repeating: 0, count: longest + 1)
    private var first = [Int](repeating: 0, count: longest + 1)
    private var symbols: [Int] = []
    private var quick = [Int](repeating: 0, count: 1 << quickBits)

    init() {}

    init(_ lengths: ArraySlice<UInt8>) throws {
        var counts = [Int](repeating: 0, count: Self.longest + 1)
        for length in lengths where length > 0 {
            guard Int(length) <= Self.longest else { throw ArchiveFailure.damaged }
            counts[Int(length)] += 1
        }
        for length in 1...Self.longest {
            limit[length] = limit[length - 1] + counts[length] << (Self.longest - length)
            first[length] = first[length - 1] + counts[length - 1]
        }
        guard limit[Self.longest] <= 1 << Self.longest else { throw ArchiveFailure.damaged }
        var next = first
        symbols = [Int](repeating: 0, count: first[Self.longest] + counts[Self.longest])
        for (symbol, length) in lengths.enumerated() where length > 0 {
            symbols[next[Int(length)]] = symbol
            next[Int(length)] += 1
        }
        for index in quick.indices {
            let code = index << (Self.longest - Self.quickBits)
            guard let length = (1...Self.quickBits).first(where: { code < limit[$0] }) else { continue }
            quick[index] = symbol(code, length) << 4 | length
        }
    }

    func decode(_ bits: inout RARBits) throws -> Int {
        let code = Int(try bits.peek(Self.longest))
        let fast = quick[code >> (Self.longest - Self.quickBits)]
        if fast != 0 {
            bits.consume(fast & 0xF)
            return fast >> 4
        }
        guard let length = (Self.quickBits + 1...Self.longest).first(where: { code < limit[$0] }) else { throw ArchiveFailure.damaged }
        bits.consume(length)
        return symbol(code, length)
    }

    private func symbol(_ code: Int, _ length: Int) -> Int {
        symbols[first[length] + (code - limit[length - 1]) >> (Self.longest - length)]
    }
}
