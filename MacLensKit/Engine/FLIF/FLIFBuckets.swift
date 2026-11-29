import Foundation
import MacLensInterface

struct FLIFBucket {
    var min = 10000
    var max = -10000
    var discrete = true
    var values: [Int] = []

    var isEmpty: Bool { min > max }

    func snap(_ color: Int) -> Int {
        if color <= min { return min }
        if color >= max { return max }
        guard discrete, !values.isEmpty else { return color }
        var best = 0
        var distance = abs(color - min)
        for index in values.indices.dropFirst() {
            if color == values[index] { return color }
            if abs(color - values[index]) < distance {
                best = index
                distance = abs(color - values[index])
            }
            if values[index] > color { break }
        }
        return values[best]
    }

    mutating func remove(_ color: Int) {
        if discrete {
            if let index = values.firstIndex(of: color) { values.remove(at: index) }
            guard let first = values.first, let last = values.last else {
                min = 10000
                max = -10000
                return
            }
            if color == min { min = first }
            if color == max { max = last }
            return
        }
        if color == min { min += 1 }
        if color == max { max -= 1 }
        guard color >= min, color <= max else { return }
        discrete = true
        values = (min...max).filter { $0 != color }
    }
}

final class FLIFBucketRanges: FLIFRanges {
    static let limits = [255, 510, 5, 255]

    let base: FLIFRanges
    let min0: Int
    let min1: Int
    var bucket0 = FLIFBucket()
    var bucket1: [FLIFBucket]
    var bucket2: [[FLIFBucket]]
    var bucket3 = FLIFBucket()

    init(base: FLIFRanges) {
        self.base = base
        min0 = base.min(0)
        min1 = base.min(1)
        bucket1 = Array(repeating: FLIFBucket(), count: base.max(0) - min0 + 1)
        bucket2 = Array(repeating: Array(repeating: FLIFBucket(), count: (base.max(1) - min1) / 4 + 1), count: base.max(0) - min0 + 1)
    }

    var planes: Int { base.planes }
    func min(_ plane: Int) -> Int { base.min(plane) }
    func max(_ plane: Int) -> Int { base.max(plane) }

    func bucket(_ plane: Int, _ previous: [Int]) -> FLIFBucket {
        switch plane {
        case 0: return bucket0
        case 1:
            let row = previous[0] - min0
            return bucket1.indices.contains(row) ? bucket1[row] : FLIFBucket()
        case 2:
            let row = previous[0] - min0
            guard bucket2.indices.contains(row) else { return FLIFBucket() }
            let column = (previous[1] - min1) / 4
            return bucket2[row].indices.contains(column) ? bucket2[row][column] : FLIFBucket()
        default: return bucket3
        }
    }

    func minmax(_ plane: Int, _ previous: [Int]) -> (min: Int, max: Int) {
        let found = bucket(plane, previous)
        return found.isEmpty ? (min(plane), max(plane)) : (found.min, found.max)
    }

    func snap(_ plane: Int, _ previous: [Int], _ value: Int) -> (min: Int, max: Int, value: Int) {
        let found = bucket(plane, previous)
        return found.isEmpty ? (min(plane), max(plane), min(plane)) : (found.min, found.max, found.snap(value))
    }

    func load(_ decoder: inout FLIFRangeDecoder) throws {
        var chances = Array(repeating: FLIFChances.initial, count: 6)
        var lower: [Int] = []
        var upper: [Int] = []
        bucket0 = try loadBucket(0, lower, upper, &chances, &decoder)
        lower = [min0]
        upper = [min0]
        for index in bucket1.indices {
            bucket1[index] = try loadBucket(1, lower, upper, &chances, &decoder)
            lower[0] += 1
            upper[0] += 1
        }
        if base.min(2) < base.max(2) {
            lower = [min0, min1]
            upper = [min0, min1 + 3]
            for row in bucket2.indices {
                lower[1] = min1
                upper[1] = min1 + 3
                for column in bucket2[row].indices {
                    bucket2[row][column] = try loadBucket(2, lower, upper, &chances, &decoder)
                    lower[1] += 4
                    upper[1] += 4
                }
                lower[0] += 1
                upper[0] += 1
            }
        }
        if base.planes > 3 { bucket3 = try loadBucket(3, lower, upper, &chances, &decoder) }
        guard base.min(2) < base.max(2) else { return }
        for row in bucket2.indices {
            for column in bucket2[row].indices where bucket2[row][column].isEmpty {
                for color in (min1 + 4 * column)...(min1 + 4 * column + 3) {
                    bucket1[row].remove(color)
                    bucket1[row].remove(color)
                }
            }
        }
    }

    private func loadBucket(
        _ plane: Int, _ lower: [Int], _ upper: [Int], _ chances: inout [[UInt16]], _ decoder: inout FLIFRangeDecoder
    ) throws -> FLIFBucket {
        var bucket = FLIFBucket()
        if plane < 3 {
            for previous in 0..<plane where !exists(previous, lower, upper) { return bucket }
        }
        let range = span(plane, lower, upper)
        let table = FLIFChanceTable.standard
        guard try decoder.shifted(0, 1, &chances[0], table) == 1 else { return bucket }
        if range.min == range.max {
            bucket.min = range.min
            bucket.max = range.min
            bucket.discrete = false
            return bucket
        }
        bucket.min = try decoder.shifted(range.min, range.max, &chances[1], table)
        bucket.max = try decoder.shifted(bucket.min, range.max, &chances[2], table)
        if bucket.max - bucket.min < 2 {
            bucket.discrete = false
            return bucket
        }
        bucket.discrete = try decoder.shifted(0, 1, &chances[3], table) == 1
        guard bucket.discrete else { return bucket }
        let count = try decoder.shifted(2, Swift.min(Self.limits[plane], bucket.max - bucket.min), &chances[4], table)
        bucket.values = [bucket.min]
        var value = bucket.min
        if count > 2 {
            for index in 1..<(count - 1) {
                value = try decoder.shifted(value + 1, bucket.max + 1 - count + index, &chances[5], table)
                bucket.values.append(value)
            }
        }
        bucket.values.append(bucket.max)
        return bucket
    }

    private func span(_ plane: Int, _ lower: [Int], _ upper: [Int]) -> (min: Int, max: Int) {
        var pixel = lower
        switch plane {
        case 1:
            var result = (min: 10000, max: -10000)
            for first in lower[0]...upper[0] {
                pixel[0] = first
                let range = base.minmax(plane, pixel)
                result = (Swift.min(result.min, range.min), Swift.max(result.max, range.max))
            }
            return result
        case 2:
            var result = (min: 10000, max: -10000)
            for first in lower[0]...upper[0] {
                for second in lower[1]...upper[1] {
                    pixel[0] = first
                    pixel[1] = second
                    let range = base.minmax(plane, pixel)
                    result = (Swift.min(result.min, range.min), Swift.max(result.max, range.max))
                }
            }
            return result
        default: return base.minmax(plane, pixel)
        }
    }

    private func exists(_ plane: Int, _ lower: [Int], _ upper: [Int]) -> Bool {
        var pixel = lower
        switch plane {
        case 0:
            for first in lower[0]...upper[0] {
                pixel[0] = first
                if exists(plane, pixel) { return true }
            }
        case 1:
            for first in lower[0]...upper[0] {
                for second in lower[1]...upper[1] {
                    pixel[0] = first
                    pixel[1] = second
                    if exists(plane, pixel) { return true }
                }
            }
        default: break
        }
        return false
    }

    private func exists(_ plane: Int, _ pixel: [Int]) -> Bool {
        if plane > 0, pixel[0] < min0 || pixel[0] > base.max(0) { return false }
        if plane > 1, pixel[1] < min1 || pixel[1] > base.max(1) { return false }
        guard base.snap(plane, pixel, pixel[plane]).value == pixel[plane] else { return false }
        return bucket(plane, pixel).snap(pixel[plane]) == pixel[plane]
    }
}
