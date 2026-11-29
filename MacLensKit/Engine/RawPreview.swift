import Foundation
import ImageIO
import MacLensInterface
import UniformTypeIdentifiers

enum RawPreview {
    private static let maxIFDs = 32
    private static let maxDepth = 3

    private struct Candidate {
        let pixels: Int
        let offset: Int
        let length: Int
    }

    private struct Directory {
        var candidate: Candidate?
        var cut = false
        var children: [Int] = []
        var next = 0
    }

    static func jpeg(_ data: Data) throws -> Data {
        try data.withUnsafeBytes { raw -> Data in
            let (candidates, cut) = try raw.starts(with: Array("FOVb".utf8)) ? (x3f(ExifBytes.Source(data)), false) : tiff(raw)
            return try best(candidates, cut: cut) { Data(raw[$0..<$0 + $1]) }
        }
    }

    static func x3fJPEG(at url: URL) throws -> Data {
        try ExifBytes.withSource(at: url) { file in
            guard try file.bytes(0, 4).elementsEqual("FOVb".utf8) else { throw MacLensError.unsupportedFormat }
            return try best(x3f(file), cut: false) { try file.bytes($0, $1) }
        }
    }

    private static func best(_ candidates: [Candidate], cut: Bool, _ read: (Int, Int) throws -> Data) throws -> Data {
        for candidate in candidates.sorted(by: { ($0.pixels, $0.length) > ($1.pixels, $1.length) }) {
            let bytes = try read(candidate.offset, candidate.length)
            if isJPEG(bytes) { return bytes }
        }
        throw cut ? MacLensError.damaged : MacLensError.unsupportedFormat
    }

    static func orientation(_ data: Data) -> Int {
        data.withUnsafeBytes { raw in
            guard raw.count >= 8, raw[0] == raw[1], raw[0] == 0x49 || raw[0] == 0x4D else { return 1 }
            let bytes = RawBytes(bytes: raw, little: raw[0] == 0x49)
            guard let offset = try? bytes.u32(4), let count = try? bytes.u16(offset), (try? bytes.check(offset + 2, count * 12)) != nil else { return 1 }
            for entry in 0..<count where (try? bytes.u16(offset + 2 + entry * 12)) == 0x0112 {
                let value = (try? bytes.number(offset + 2 + entry * 12)) ?? 1
                return (1...8).contains(value) ? value : 1
            }
            return 1
        }
    }

    private static func isJPEG(_ bytes: Data) -> Bool {
        guard bytes.starts(with: [0xFF, 0xD8]),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source),
              UTType(type as String)?.conforms(to: .jpeg) == true else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    private static func pixels(_ width: Int, _ height: Int) -> Int {
        let (product, overflow) = width.multipliedReportingOverflow(by: height)
        return overflow ? Int.max : product
    }

    private static func tiff(_ raw: UnsafeRawBufferPointer) throws -> ([Candidate], Bool) {
        guard raw.count >= 8 else { throw MacLensError.damaged }
        let little: Bool
        switch (raw[0], raw[1]) {
        case (0x49, 0x49): little = true
        case (0x4D, 0x4D): little = false
        default: throw MacLensError.damaged
        }
        let bytes = RawBytes(bytes: raw, little: little)
        guard try bytes.u16(2) == 42 else { throw MacLensError.damaged }
        let root = try bytes.u32(4)
        var pending = [(offset: root, depth: 0)]
        var visited = Set<Int>()
        var found: [Candidate] = []
        var cut = false
        while visited.count < maxIFDs, let (offset, depth) = pending.popLast() {
            guard depth <= maxDepth, visited.insert(offset).inserted else { continue }
            let entry: Directory
            do {
                entry = try directory(bytes, at: offset)
            } catch {
                if offset == root, depth == 0 { throw error }
                continue
            }
            if let candidate = entry.candidate { found.append(candidate) }
            cut = cut || entry.cut
            pending += entry.children.map { ($0, depth + 1) }
            if entry.next != 0 { pending.append((entry.next, depth)) }
        }
        return (found, cut)
    }

    private static func directory(_ bytes: RawBytes, at offset: Int) throws -> Directory {
        guard offset >= 8 else { throw MacLensError.damaged }
        let count = try bytes.u16(offset)
        try bytes.check(offset + 2, count * 12 + 4)
        var width = 0
        var height = 0
        var start = 0
        var length = 0
        var found = Directory()
        for entry in 0..<count {
            let at = offset + 2 + entry * 12
            switch try bytes.u16(at) {
            case 0x0100: width = try bytes.number(at)
            case 0x0101: height = try bytes.number(at)
            case 0x0201: start = try bytes.number(at)
            case 0x0202: length = try bytes.number(at)
            case 0x8769: found.children.append(try bytes.u32(at + 8))
            case 0x014A:
                let total = try bytes.u32(at + 4)
                let list = try total == 1 ? at + 8 : bytes.u32(at + 8)
                guard total <= maxIFDs, (try? bytes.check(list, total * 4)) != nil else { continue }
                for index in 0..<total { found.children.append(try bytes.u32(list + index * 4)) }
            default: break
            }
        }
        if length > 0 {
            if (try? bytes.check(start, length)) != nil {
                found.candidate = Candidate(pixels: pixels(width, height), offset: start, length: length)
            } else {
                found.cut = true
            }
        }
        found.next = try bytes.u32(offset + 2 + count * 12)
        return found
    }

    private static func x3f(_ file: ExifBytes.Source) throws -> [Candidate] {
        func u32(_ at: Int) throws -> Int {
            try file.bytes(at, 4).reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        func has(_ at: Int, _ id: String) throws -> Bool {
            try file.bytes(at, 4).elementsEqual(id.utf8)
        }
        func check(_ at: Int, _ length: Int) throws {
            guard at >= 0, length >= 0, at <= file.size - length else { throw MacLensError.damaged }
        }
        let directory = try u32(file.size - 4)
        guard try has(directory, "SECd") else { throw MacLensError.damaged }
        let count = try u32(directory + 8)
        try check(directory + 12, count * 12)
        var found: [Candidate] = []
        for entry in 0..<count {
            let at = directory + 12 + entry * 12
            guard try has(at + 8, "IMAG") || has(at + 8, "IMA2") else { continue }
            let offset = try u32(at)
            let length = try u32(at + 4)
            try check(offset, length)
            guard length >= 28, try has(offset, "SECi") else { throw MacLensError.damaged }
            guard try u32(offset + 12) == 18 else { continue }
            let size = pixels(try u32(offset + 16), try u32(offset + 20))
            found.append(Candidate(pixels: size, offset: offset + 28, length: length - 28))
        }
        return found
    }
}

private struct RawBytes {
    let bytes: UnsafeRawBufferPointer
    let little: Bool

    func u16(_ at: Int) throws -> Int {
        try check(at, 2)
        let pair = (Int(bytes[at]), Int(bytes[at + 1]))
        return little ? pair.0 | pair.1 << 8 : pair.0 << 8 | pair.1
    }

    func u32(_ at: Int) throws -> Int {
        try check(at, 4)
        let value = bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self)
        return Int(little ? UInt32(littleEndian: value) : UInt32(bigEndian: value))
    }

    func number(_ at: Int) throws -> Int {
        switch try u16(at + 2) {
        case 3: try u16(at + 8)
        case 4: try u32(at + 8)
        default: 0
        }
    }

    func check(_ at: Int, _ length: Int) throws {
        guard at >= 0, length >= 0, at <= bytes.count, length <= bytes.count - at else { throw MacLensError.damaged }
    }
}
