import Foundation

struct RARBits {
    static let chunk = 1 << 16
    static let padding = 8

    private let source: RARSource?
    private var next: UInt64
    private var left: UInt64
    private var bytes: [UInt8] = []
    private var index = 0
    private var padded = 0
    private var value: UInt64 = 0
    private var count = 0

    init(_ source: RARSource, at offset: UInt64, size: UInt64) {
        self.source = source
        next = offset
        left = size
    }

    init(_ bytes: [UInt8]) {
        source = nil
        next = 0
        left = 0
        self.bytes = bytes
    }

    mutating func bits(_ wanted: Int) throws -> UInt32 {
        let read = try peek(wanted)
        count -= wanted
        return read
    }

    mutating func peek(_ wanted: Int) throws -> UInt32 {
        while count < wanted {
            value = value << 8 | UInt64(try nextByte())
            count += 8
        }
        return UInt32(truncatingIfNeeded: (value >> (count - wanted)) & ((1 << wanted) - 1))
    }

    mutating func consume(_ used: Int) {
        count -= used
    }

    mutating func byte() throws -> UInt8 {
        UInt8(truncatingIfNeeded: try bits(8))
    }

    mutating func align() {
        count -= count % 8
    }

    private mutating func nextByte() throws -> UInt8 {
        if index == bytes.count {
            if left > 0, let source {
                let size = Int(min(left, UInt64(Self.chunk)))
                bytes = try source.bytes(at: next, count: size)
                next += UInt64(size)
                left -= UInt64(size)
                index = 0
            } else {
                padded += 1
                guard padded <= Self.padding else { throw ArchiveFailure.damaged }
                return 0
            }
        }
        defer { index += 1 }
        return bytes[index]
    }
}
