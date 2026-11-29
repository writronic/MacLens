import Foundation
import MacLensInterface

struct FLIFRestart: Error {}

extension FLIFDecoder {
    func interlacedRanges(_ plane: Int) -> [(min: Int, max: Int)] {
        let low = ranges.min(plane)
        let high = ranges.max(plane)
        let spread = (min: low - high, max: high - low)
        var list: [(min: Int, max: Int)] = []
        if plane < 3 {
            for previous in 0..<plane { list.append((ranges.min(previous), ranges.max(previous))) }
            if planes > 3 { list.append((ranges.min(3), ranges.max(3))) }
        }
        list.append((0, 2))
        if plane == 1 || plane == 2 { list.append((ranges.min(0) - ranges.max(0), ranges.max(0) - ranges.min(0))) }
        list += Array(repeating: spread, count: 4)
        list.append((low, high))
        if plane != 2 { list += [spread, spread] }
        return list
    }

    func decodeInterlaced() throws -> Bool {
        let top = header.zooms
        let rough = try decoder.uniform(0, top)
        todo = width * height * (0..<planes).filter { ranges.min($0) < ranges.max($0) }.count
        if todo == 0 {
            todo = 1
            done = 1
        }
        var trees = Array(repeating: FLIFTree(), count: planes)
        if try interlacedPass(trees, from: top, to: rough + 1) { return true }
        if done >= todo, todo > 1 { return false }
        for plane in 0..<planes where ranges.min(plane) < ranges.max(plane) {
            trees[plane] = try FLIFTree.read(interlacedRanges(plane), limit: treeLimit(), &decoder)
        }
        return try interlacedPass(trees, from: rough, to: 0)
    }

    private func interlacedPass(_ trees: [FLIFTree], from begin: Int, to end: Int) throws -> Bool {
        var coders = trees.map { FLIFPixelCoder(tree: $0, table: table) }
        if begin == header.zooms, end > 0 {
            for plane in 0..<planes where ranges.min(plane) < ranges.max(plane) {
                for frame in frames {
                    let value = try decoder.uniform(ranges.min(plane), ranges.max(plane))
                    frame.set(plane, 0, 0, value)
                }
                done += 1
            }
        }
        let defaultOrder = try decoder.uniform(0, 1) == 1
        var predictors: [Int] = []
        for _ in 0..<planes {
            let predictor = try decoder.uniform(-1, 2)
            predictors.append(predictor)
        }
        guard defaultOrder || base == 0 else { throw FLIFRestart() }
        var levels = Array(repeating: begin, count: planes)
        for step in 0..<(planes * (begin - end + 1)) {
            if reached(levels) { return true }
            let plane: Int
            if defaultOrder {
                plane = nextPlane(from: begin, to: end, step: step)
            } else {
                plane = try decoder.uniform(0, planes - 1)
                if planes > 3, alphaZero, plane < 3, levels[plane] <= levels[3] { throw MacLensError.damaged }
                if planes > 4, plane < 4, levels[plane] <= levels[4] { throw MacLensError.damaged }
            }
            let zoom = levels[plane]
            guard zoom >= 0 else { throw MacLensError.damaged }
            if end == 0, done > todo { throw MacLensError.damaged }
            if ranges.min(plane) < ranges.max(plane) {
                var predictor = predictors[plane]
                if predictor < 0 { predictor = try decoder.uniform(0, 2) }
                var properties = Array(repeating: 0, count: interlacedRanges(plane).count)
                let horizontal = zoom % 2 == 0
                for row in stride(from: horizontal ? 1 : 0, to: header.rows(zoom), by: horizontal ? 2 : 1) {
                    try Task.checkCancellation()
                    done += horizontal ? header.columns(zoom) : header.columns(zoom) / 2
                    for index in frames.indices {
                        try zoomRow(plane, index, zoom, row, horizontal, predictor, &coders[plane], &properties)
                    }
                }
            }
            levels[plane] -= 1
        }
        return reached(levels)
    }

    private func reached(_ levels: [Int]) -> Bool {
        stop > 0 && (0..<planes).allSatisfy { ranges.min($0) >= ranges.max($0) || levels[$0] < stop }
    }

    private func nextPlane(from begin: Int, to end: Int, step: Int) -> Int {
        var behind = [0, 2, 4, 0, 0]
        if ranges.min(0) >= ranges.max(0) {
            behind[1] = 0
            behind[2] = 1
        }
        var current = Array(repeating: begin + 1, count: planes)
        let first = planes >= 5 ? 4 : planes >= 4 ? 3 : 0
        var next = first
        var left = step
        while left >= 0 {
            current[next] -= 1
            left -= 1
            if left < 0 { break }
            next = first
            for plane in 0..<planes where current[plane] > current[first] + behind[plane] { next = plane }
            while current[next] <= end { next = (next + 1) % planes }
        }
        return next
    }
}
