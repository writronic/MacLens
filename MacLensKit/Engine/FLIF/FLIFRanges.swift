import Foundation

protocol FLIFRanges: AnyObject {
    var planes: Int { get }
    var isStatic: Bool { get }
    func min(_ plane: Int) -> Int
    func max(_ plane: Int) -> Int
    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int)
    func snap(_ plane: Int, _ previous: [Int], _ value: Int) -> (min: Int, max: Int, value: Int)
}

extension FLIFRanges {
    var isStatic: Bool { false }

    var fitsInt16: Bool {
        let span = Int(Int16.min)...Int(Int16.max)
        return (0..<planes).allSatisfy { span.contains(min($0)) && span.contains(max($0)) }
    }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        (min(plane), max(plane))
    }

    func snap(_ plane: Int, _ previous: [Int], _ value: Int) -> (min: Int, max: Int, value: Int) {
        let range = minmax(plane, previous)
        let high = Swift.max(range.min, range.max)
        return (range.min, high, Swift.min(Swift.max(value, range.min), high))
    }
}

final class FLIFStaticRanges: FLIFRanges {
    let bounds: [(min: Int, max: Int)]
    init(_ bounds: [(min: Int, max: Int)]) { self.bounds = bounds }
    var planes: Int { bounds.count }
    var isStatic: Bool { true }
    func min(_ plane: Int) -> Int { plane < bounds.count ? bounds[plane].min : 0 }
    func max(_ plane: Int) -> Int { plane < bounds.count ? bounds[plane].max : 0 }
}

final class FLIFYCoCgRanges: FLIFRanges {
    let par: Int
    let base: FLIFRanges
    init(par: Int, base: FLIFRanges) {
        self.par = par
        self.base = base
    }
    var planes: Int { base.planes }
    func min(_ plane: Int) -> Int { plane == 0 ? 0 : plane < 3 ? 1 - 4 * par : base.min(plane) }
    func max(_ plane: Int) -> Int { plane < 3 ? 4 * par - 1 : base.max(plane) }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        switch plane {
        case 0: (0, 4 * par - 1)
        case 1: (minCo(previous[0]), maxCo(previous[0]))
        case 2: (minCg(previous[0], previous[1]), maxCg(previous[0], previous[1]))
        default: base.minmax(plane, previous)
        }
    }

    private func minCo(_ y: Int) -> Int {
        y < par - 1 ? -3 - 4 * y : y >= 3 * par ? 4 * (1 + y - 4 * par) : 1 - 4 * par
    }

    private func maxCo(_ y: Int) -> Int {
        y < par - 1 ? 3 + 4 * y : y >= 3 * par ? 4 * par - 4 * (1 + y - 3 * par) : 4 * par - 1
    }

    private func minCg(_ y: Int, _ co: Int) -> Int {
        guard co >= minCo(y), co <= maxCo(y) else { return 8 * par }
        if y < par - 1 { return -(2 * y + 1) }
        if y >= 3 * par { return -(2 * (4 * par - 1 - y) - ((1 + abs(co)) / 2) * 2) }
        return -Swift.min(2 * par - 1 + (y - par + 1) * 2, 2 * par + (3 * par - 1 - y) * 2 - ((1 + abs(co)) / 2) * 2)
    }

    private func maxCg(_ y: Int, _ co: Int) -> Int {
        guard co >= minCo(y), co <= maxCo(y) else { return -8 * par }
        if y < par - 1 { return 1 + 2 * y - (abs(co) / 2) * 2 }
        if y >= 3 * par { return 2 * (4 * par - 1 - y) }
        return -Swift.max(-4 * par + (1 + y - 2 * par) * 2, -2 * par - (y - par) * 2 - 1 + (abs(co) / 2) * 2)
    }
}

final class FLIFPermuteRanges: FLIFRanges {
    let order: [Int]
    let subtract: Bool
    let base: FLIFRanges
    init(order: [Int], subtract: Bool, base: FLIFRanges) {
        self.order = order
        self.subtract = subtract
        self.base = base
    }
    var planes: Int { base.planes }

    func min(_ plane: Int) -> Int {
        guard subtract, plane == 1 || plane == 2 else { return base.min(order[plane]) }
        return base.min(order[plane]) - base.max(order[0])
    }

    func max(_ plane: Int) -> Int {
        guard subtract, plane == 1 || plane == 2 else { return base.max(order[plane]) }
        return base.max(order[plane]) - base.min(order[0])
    }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        guard subtract, plane == 1 || plane == 2 else { return (min(plane), max(plane)) }
        return (base.min(order[plane]) - previous[0], base.max(order[plane]) - previous[0])
    }
}

final class FLIFBoundsRanges: FLIFRanges {
    let bounds: [(min: Int, max: Int)]
    let base: FLIFRanges
    init(bounds: [(min: Int, max: Int)], base: FLIFRanges) {
        self.bounds = bounds
        self.base = base
    }
    var planes: Int { bounds.count }
    func min(_ plane: Int) -> Int { Swift.max(base.min(plane), bounds[plane].min) }
    func max(_ plane: Int) -> Int { Swift.min(base.max(plane), bounds[plane].max) }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        if plane == 0 || plane == 3 { return bounds[plane] }
        return clamped(base.minmax(plane, previous), plane)
    }

    func snap(_ plane: Int, _ previous: [Int], _ value: Int) -> (min: Int, max: Int, value: Int) {
        guard plane != 0, plane != 3 else {
            return (bounds[plane].min, bounds[plane].max, Swift.min(Swift.max(value, bounds[plane].min), bounds[plane].max))
        }
        let snapped = base.snap(plane, previous, value)
        let range = clamped((snapped.min, snapped.max), plane)
        return (range.min, range.max, Swift.min(Swift.max(snapped.value, range.min), range.max))
    }

    private func clamped(_ range: (min: Int, max: Int), _ plane: Int) -> (min: Int, max: Int) {
        let low = Swift.max(range.min, bounds[plane].min)
        let high = Swift.min(range.max, bounds[plane].max)
        return low > high ? bounds[plane] : (min: low, max: high)
    }
}

final class FLIFPaletteRanges: FLIFRanges {
    let colors: Int
    let alpha: Bool
    let base: FLIFRanges
    init(colors: Int, alpha: Bool, base: FLIFRanges) {
        self.colors = colors
        self.alpha = alpha
        self.base = base
    }
    var planes: Int { base.planes }
    func min(_ plane: Int) -> Int { plane < 3 ? 0 : plane == 3 && alpha ? 1 : base.min(plane) }
    func max(_ plane: Int) -> Int { plane == 1 ? colors - 1 : plane < 3 ? 0 : plane == 3 && alpha ? 1 : base.max(plane) }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        plane < 3 || plane == 3 && alpha ? (min(plane), max(plane)) : base.minmax(plane, previous)
    }
}

final class FLIFCompactRanges: FLIFRanges {
    let counts: [Int]
    let base: FLIFRanges
    init(counts: [Int], base: FLIFRanges) {
        self.counts = counts
        self.base = base
    }
    var planes: Int { base.planes }
    var isStatic: Bool { true }
    func min(_ plane: Int) -> Int { 0 }
    func max(_ plane: Int) -> Int { plane < counts.count ? counts[plane] : 0 }
}

final class FLIFLookbackRanges: FLIFRanges {
    let frames: Int
    let alpha: (min: Int, max: Int)
    let base: FLIFRanges
    init(frames: Int, alpha: (min: Int, max: Int), base: FLIFRanges) {
        self.frames = frames
        self.alpha = alpha
        self.base = base
    }
    var planes: Int { 5 }
    func min(_ plane: Int) -> Int { plane < 3 ? base.min(plane) : plane == 3 ? alpha.min : 0 }
    func max(_ plane: Int) -> Int { plane < 3 ? base.max(plane) : plane == 3 ? alpha.max : frames }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        plane >= 3 ? (min(plane), max(plane)) : base.minmax(plane, previous)
    }

    func snap(_ plane: Int, _ previous: [Int], _ value: Int) -> (min: Int, max: Int, value: Int) {
        guard plane < 3 else {
            let high = Swift.max(min(plane), max(plane))
            return (min(plane), high, Swift.min(Swift.max(value, min(plane)), high))
        }
        return base.snap(plane, previous, value)
    }
}
