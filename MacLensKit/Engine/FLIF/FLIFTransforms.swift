import Foundation
import MacLensInterface

enum FLIFTransform {
    case compact([[Int]])
    case ycocg([Int])
    case permute([Int], subtract: Bool, FLIFRanges)
    case palette([[Int]], alpha: Bool)
    case lookback(flat: Bool, gray: Bool)
}

extension FLIFDecoder {
    func loadTransform(_ index: Int) throws {
        let source = ranges
        var chances = FLIFChances.initial
        let standard = FLIFChanceTable.standard
        switch index {
        case 0:
            guard source.planes <= 4 else { throw MacLensError.damaged }
            var palettes: [[Int]] = []
            for plane in 0..<source.planes {
                let count = try decoder.symbol(0, source.max(plane) - source.min(plane), &chances, standard) + 1
                var low = source.min(plane)
                var palette: [Int] = []
                for remaining in stride(from: count - 1, through: 0, by: -1) {
                    let value = try decoder.symbol(0, source.max(plane) - low - remaining, &chances, standard) + low
                    palette.append(value)
                    low = value + 1
                }
                palettes.append(palette)
            }
            transforms.append(.compact(palettes))
            ranges = FLIFCompactRanges(counts: palettes.map { $0.count - 1 }, base: source)
        case 1:
            guard source.planes >= 3, (0..<3).allSatisfy({ source.min($0) >= 0 && source.min($0) < source.max($0) }) else {
                throw MacLensError.damaged
            }
            let maxima = (0..<3).map { source.max($0) }
            transforms.append(.ycocg(maxima))
            ranges = FLIFYCoCgRanges(par: (maxima.max() ?? 0) / 4 + 1, base: source)
        case 3:
            guard source.planes >= 3, (0..<3).allSatisfy({ source.min($0) >= 0 }) else { throw MacLensError.damaged }
            let subtract = try decoder.shifted(0, 1, &chances, standard) == 1
            var order: [Int] = []
            for _ in 0..<source.planes {
                let target = try decoder.shifted(0, source.planes - 1, &chances, standard)
                order.append(target)
            }
            guard Set(order).count == source.planes else { throw MacLensError.damaged }
            transforms.append(.permute(order, subtract: subtract, source))
            ranges = FLIFPermuteRanges(order: order, subtract: subtract, base: source)
        case 4:
            guard source.planes <= 4 else { throw MacLensError.damaged }
            var bounds: [(min: Int, max: Int)] = []
            for plane in 0..<source.planes {
                let low = try decoder.shifted(source.min(plane), source.max(plane), &chances, standard)
                let high = try decoder.shifted(low, source.max(plane), &chances, standard)
                guard low <= high, low >= source.min(plane), high <= source.max(plane) else { throw MacLensError.damaged }
                bounds.append((low, high))
            }
            ranges = source.isStatic ? FLIFStaticRanges(bounds) : FLIFBoundsRanges(bounds: bounds, base: source)
        case 5:
            guard source.planes >= 4, source.min(3) < source.max(3) else { throw MacLensError.damaged }
            let colors = try loadPalette(source, alpha: true, skipInvisible: alphaZero)
            transforms.append(.palette(colors, alpha: true))
            alphaZero = false
            ranges = FLIFPaletteRanges(colors: colors.count, alpha: true, base: source)
        case 6:
            guard source.planes >= 3,
                  !(source.max(0) == 0 && source.max(2) == 0 && source.planes > 3 && source.min(3) == 1 && source.max(3) == 1),
                  source.min(1) < source.max(1) || source.min(2) < source.max(2) else { throw MacLensError.damaged }
            let colors = try loadPalette(source, alpha: false, skipInvisible: false)
            transforms.append(.palette(colors, alpha: false))
            ranges = FLIFPaletteRanges(colors: colors.count, alpha: false, base: source)
        case 7:
            let widths = (0..<3).map { source.max($0) - source.min($0) }
            guard source.planes >= 3, widths[1] > 0,
                  !(source.min(0) == 0 && source.max(0) == 0 && source.min(2) == 0 && source.max(2) == 0),
                  widths.allSatisfy({ $0 <= 1023 }) else { throw MacLensError.damaged }
            let buckets = FLIFBucketRanges(base: source)
            try buckets.load(&decoder)
            ranges = buckets
        case 10:
            guard frames.count > 1 else { throw MacLensError.damaged }
            for index in frames.indices.dropFirst() {
                frames[index].seenBefore = try decoder.symbol(-1, index - 1, &chances, standard)
            }
        case 11:
            let unique = frames.dropFirst().filter { $0.seenBefore < 0 }
            guard frames.count > 1, !unique.isEmpty else { throw MacLensError.damaged }
            let count = unique.count * height
            var begins: [Int] = []
            for _ in 0..<count {
                let begin = try decoder.symbol(0, width, &chances, standard)
                begins.append(begin)
            }
            var ends: [Int] = []
            for begin in begins {
                let trimmed = try decoder.symbol(0, width - begin, &chances, standard)
                let end = width - trimmed
                guard end <= width, end >= begin, end > 0 else { throw MacLensError.damaged }
                ends.append(end)
            }
            for (number, frame) in unique.enumerated() {
                frame.columnBegin = Array(begins[(number * height)..<((number + 1) * height)])
                frame.columnEnd = Array(ends[(number * height)..<((number + 1) * height)])
            }
        case 12:
            guard frames.count > 1, source.planes <= 4 else { throw MacLensError.damaged }
            let reach = try decoder.shifted(1, frames.count - 1, &chances, standard)
            transforms.append(.lookback(flat: source.planes < 4, gray: source.planes < 2))
            let alpha = source.planes == 4 ? (min: source.min(3), max: source.max(3)) : (min: 1, max: 1)
            ranges = FLIFLookbackRanges(frames: Swift.min(frames.count - 1, reach), alpha: alpha, base: source)
        default:
            throw MacLensError.damaged
        }
    }

    private func loadPalette(_ source: FLIFRanges, alpha: Bool, skipInvisible: Bool) throws -> [[Int]] {
        let standard = FLIFChanceTable.standard
        var size = FLIFChances.initial
        var coders = Array(repeating: FLIFChances.initial, count: 4)
        let count = try decoder.shifted(1, 30000, &size, standard)
        let sorted = try decoder.shifted(0, 1, &size, standard) == 1
        let planes = alpha ? [3, 0, 1, 2] : [0, 1, 2]
        let coderOf = alpha ? [3, 0, 1, 2] : [0, 1, 2]
        var colors: [[Int]] = []
        var lowest = planes.map { source.min($0) }
        var previous: [Int]?
        for _ in 0..<count {
            var color: [Int] = []
            var known = [0, 0]
            for (slot, plane) in planes.enumerated() {
                var range = (min: source.min(plane), max: source.max(plane))
                if plane == 0 && !sorted { range = source.minmax(0, known) }
                if plane == 1 || plane == 2 { range = source.minmax(plane, known) }
                if sorted, slot == 0 { range.min = lowest[0] }
                if sorted, slot == 1, let previous, previous[0] == color[0] { range.min = previous[1] }
                let value = try decoder.shifted(range.min, range.max, &coders[coderOf[slot]], standard)
                color.append(value)
                if plane == 0 { known[0] = value }
                if plane == 1 { known[1] = value }
                if alpha, slot == 0, skipInvisible, value == 0 { break }
            }
            if color.count < planes.count {
                colors.append([0, 0, 0, 0])
                continue
            }
            colors.append(color)
            lowest[0] = color[0]
            previous = color
        }
        return colors
    }

    func invert(_ transform: FLIFTransform) {
        for frame in frames.prefix(1) {
            let count = header.rows(stop) * header.columns(stop)
            switch transform {
            case .compact(let palettes):
                for (plane, palette) in palettes.enumerated() where plane < frame.planes.count {
                    for index in 0..<count {
                        let entry = frame.planes[plane][index].int
                        frame.planes[plane][index] = Sample(wrapping: palette[palette.indices.contains(entry) ? entry : 0])
                    }
                }
            case .ycocg(let maxima):
                for index in 0..<count {
                    let y = frame.planes[0][index].int
                    let co = frame.planes[1][index].int
                    let cg = frame.planes[2][index].int
                    let green = y - ((-cg) >> 1)
                    let blue = y + ((1 - cg) >> 1) - (co >> 1)
                    let red = co + blue
                    frame.planes[0][index] = Sample(wrapping: Swift.min(Swift.max(red, 0), maxima[0]))
                    frame.planes[1][index] = Sample(wrapping: Swift.min(Swift.max(green, 0), maxima[1]))
                    frame.planes[2][index] = Sample(wrapping: Swift.min(Swift.max(blue, 0), maxima[2]))
                }
            case .permute(let order, let subtract, let source):
                var pixel = Array(repeating: 0, count: order.count)
                for index in 0..<count {
                    for plane in order.indices { pixel[plane] = frame.planes[plane][index].int }
                    for (plane, target) in order.enumerated() {
                        var value = pixel[plane]
                        if subtract, plane == 1 || plane == 2 {
                            value = Swift.min(Swift.max(value + pixel[0], source.min(target)), source.max(target))
                        }
                        frame.planes[target][index] = Sample(wrapping: value)
                    }
                }
            case .palette(let colors, let alpha):
                for index in 0..<count {
                    let entry = frame.planes[1][index].int
                    let color = colors[colors.indices.contains(entry) ? entry : 0]
                    let values = alpha ? [color[1], color[2], color[3], color[0]] : color
                    for (plane, value) in values.enumerated() { frame.planes[plane][index] = Sample(wrapping: value) }
                }
            case .lookback(let flat, let gray):
                frame.planes.removeLast()
                if flat { frame.planes.removeLast() }
                if gray { frame.planes.removeLast(2) }
            }
        }
    }
}
