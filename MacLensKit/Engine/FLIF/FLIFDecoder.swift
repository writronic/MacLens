import Foundation
import MacLensInterface

final class FLIFDecoder<Sample: FLIFSample> {
    let header: FLIFPicture.Header
    var decoder: FLIFRangeDecoder
    private var entry: FLIFRangeDecoder
    var frames: [FLIFFrame<Sample>]
    var ranges: FLIFRanges
    var transforms: [FLIFTransform] = []
    var alphaZero: Bool
    var invisiblePredictor = 0
    var table = FLIFChanceTable.standard
    var done = 0
    var todo = 0
    private(set) var maximum = 255
    private(set) var narrow = true
    private(set) var base = 0
    private(set) var stop = 0

    var width: Int { header.width }
    var height: Int { header.height }
    var interlaced: Bool { header.interlaced }
    var planes: Int { ranges.planes }
    var lookback: Bool { ranges.planes == 5 }

    init(_ bytes: [UInt8], at position: Int, header: FLIFPicture.Header) throws {
        guard header.frames <= 50000 else { throw MacLensError.damaged }
        self.header = header
        decoder = try FLIFRangeDecoder(bytes, at: position)
        entry = decoder
        frames = (0..<header.frames).map { _ in FLIFFrame(width: header.width) }
        ranges = FLIFStaticRanges([])
        alphaZero = false
        switch header.depth {
        case UInt8(ascii: "2"): maximum = 65535
        case UInt8(ascii: "0"):
            var widest = 0
            for _ in 0..<header.channels {
                let bits = try decoder.uniform(1, 16)
                widest = Swift.max(widest, (1 << bits) - 1)
            }
            maximum = widest
        default: maximum = 255
        }
        var alphaHeader = false
        if header.channels > 3 { alphaHeader = try decoder.uniform(0, 1) == 1 }
        alphaZero = alphaHeader
        if header.frames > 1 {
            _ = try decoder.uniform(0, 100)
            for _ in frames { _ = try decoder.uniform(0, 60000) }
        }
        if try decoder.uniform(0, 1) == 1 {
            let cut = try decoder.uniform(1, 128)
            let divisor = try decoder.uniform(2, 128)
            let alpha = 0xFFFF_FFFF / UInt64(divisor)
            guard try decoder.uniform(0, 1) == 0 else { throw MacLensError.damaged }
            table = FLIFChanceTable(cut: cut, alpha: alpha)
        }
        ranges = FLIFStaticRanges(Array(repeating: (min: 0, max: maximum), count: header.channels))
        narrow = ranges.fitsInt16
        var previous = -1
        while try decoder.bit() {
            let index = try decoder.uniform(0, 13)
            guard index > previous else { throw MacLensError.damaged }
            previous = index
            try loadTransform(index)
            narrow = narrow && ranges.fitsInt16
        }
        if alphaHeader, planes > 3, ranges.min(3) <= 0, interlaced {
            invisiblePredictor = try decoder.uniform(0, 2)
        }
        if planes > 3, ranges.min(3) > 0 || ranges.max(3) == 0 { alphaZero = false }
        var bits = 0
        for plane in 0..<planes where ranges.max(plane) > ranges.min(plane) {
            let span = (ranges.max(plane) - ranges.min(plane)) * 2 - 1
            bits = Swift.max(bits, Int.bitWidth - span.leadingZeroBitCount)
        }
        guard bits <= 18 else { throw MacLensError.damaged }
        entry = decoder
    }

    func decode(base: Int = 0, stop: Int = 0) throws {
        self.base = base
        self.stop = stop
        decoder = entry
        done = 0
        todo = 0
        let count = header.rows(base) * header.columns(base)
        for frame in frames {
            frame.planes = (0..<planes).map { plane in
                let constant = plane < 4 && ranges.min(plane) >= ranges.max(plane) ? ranges.min(plane) : 0
                return Array(repeating: Sample(wrapping: constant), count: count)
            }
        }
        var stopped = false
        if interlaced { stopped = try decodeInterlaced() } else { try decodeScanlines() }
        if !stopped, try decoder.uniform(0, 1) == 1 {
            _ = try decoder.uniform(0, 65535)
            _ = try decoder.uniform(0, 65535)
        }
    }

    func finish() throws {
        frames.removeSubrange(1...)
        if stop > base {
            let frame = frames[0]
            let shift = stop / 2 - base / 2
            let stride = header.columns(base)
            let rows = header.rows(stop)
            let columns = header.columns(stop)
            frame.planes = try frame.planes.map { plane in
                var level: [Sample] = []
                level.reserveCapacity(rows * columns)
                for row in 0..<rows {
                    try Task.checkCancellation()
                    for column in 0..<columns { level.append(plane[(row << shift) * stride + (column << shift)]) }
                }
                return level
            }
        }
        for transform in transforms.reversed() { invert(transform) }
    }

    func treeLimit() -> Int {
        Swift.max(4096, 2 * Swift.min(width * height * frames.count, RasterPicture.maxPixels) + 1)
    }

    static func median(_ a: Int, _ b: Int, _ c: Int) -> Int {
        if a < b { return b < c ? b : a < c ? c : a }
        return a < c ? a : b < c ? c : b
    }
}
