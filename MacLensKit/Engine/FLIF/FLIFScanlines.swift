import Foundation
import MacLensInterface

extension FLIFDecoder {
    func scanlineRanges(_ plane: Int) -> [(min: Int, max: Int)] {
        let low = ranges.min(plane)
        let high = ranges.max(plane)
        var list: [(min: Int, max: Int)] = []
        if plane < 3 {
            for previous in 0..<plane { list.append((ranges.min(previous), ranges.max(previous))) }
            if planes > 3 { list.append((ranges.min(3), ranges.max(3))) }
        }
        list.append((low, high))
        list.append((0, 2))
        list += Array(repeating: (min: low - high, max: high - low), count: 5)
        return list
    }

    func decodeScanlines() throws {
        var trees: [FLIFTree] = []
        for plane in 0..<planes {
            var tree = FLIFTree()
            if ranges.min(plane) < ranges.max(plane) { tree = try FLIFTree.read(scanlineRanges(plane), limit: treeLimit(), &decoder) }
            trees.append(tree)
        }
        for plane in [4, 3, 0, 1, 2] where plane < planes && ranges.min(plane) < ranges.max(plane) {
            var coder = FLIFPixelCoder(tree: trees[plane], table: table)
            var properties = Array(repeating: 0, count: scanlineRanges(plane).count)
            let grey = (ranges.min(plane) + ranges.max(plane)) / 2
            for row in 0..<height {
                try Task.checkCancellation()
                for index in frames.indices {
                    try scanlineRow(plane, index, row, grey, &coder, &properties)
                }
            }
        }
    }

    private func scanlineRow(
        _ plane: Int, _ index: Int, _ row: Int, _ grey: Int, _ coder: inout FLIFPixelCoder, _ properties: inout [Int]
    ) throws {
        let frame = frames[index]
        if frame.seenBefore >= 0 {
            let source = frames[frame.seenBefore]
            for column in 0..<width { frame.set(plane, row, column, source.value(plane, row, column)) }
            return
        }
        let invisible = alphaZero && plane < 3
        let (begin, end) = index > 0 ? frame.span(row) : (0, width)
        if index > 0 { fillOutside(frame, index, plane, row, 0..<begin, grey) }
        for column in begin..<end {
            if invisible, frame.value(3, row, column) == 0 {
                frame.set(plane, row, column, hiddenGuess(frame, plane, row, column, grey))
                continue
            }
            if lookback, plane < 4 {
                let back = frame.value(4, row, column)
                if back > 0 {
                    guard back <= index else { throw MacLensError.damaged }
                    frame.set(plane, row, column, frames[index - back].value(plane, row, column))
                    continue
                }
            }
            var predicted = guess(frame, plane, row, column, &properties)
            if lookback, plane == 4, predicted.max > index { predicted.max = index }
            let value = try coder.read(properties, predicted.min - predicted.value, predicted.max - predicted.value, &decoder)
            frame.set(plane, row, column, value + predicted.value)
        }
        if index > 0 { fillOutside(frame, index, plane, row, end..<width, grey) }
    }

    private func fillOutside(_ frame: FLIFFrame<Sample>, _ index: Int, _ plane: Int, _ row: Int, _ columns: Range<Int>, _ grey: Int) {
        let invisible = alphaZero && plane < 3
        guard invisible || plane != 4 else { return }
        for column in columns {
            let hidden = invisible && frame.value(3, row, column) == 0
            frame.set(plane, row, column, hidden ? hiddenGuess(frame, plane, row, column, grey) : frames[index - 1].value(plane, row, column))
        }
    }

    private func hiddenGuess(_ frame: FLIFFrame<Sample>, _ plane: Int, _ row: Int, _ column: Int, _ grey: Int) -> Int {
        let left = column > 0 ? frame.value(plane, row, column - 1) : row > 0 ? frame.value(plane, row - 1, column) : grey
        let top = row > 0 ? frame.value(plane, row - 1, column) : left
        let topLeft = row > 0 && column > 0 ? frame.value(plane, row - 1, column - 1) : top
        return Self.median(left + top - topLeft, left, top)
    }

    private func guess(
        _ frame: FLIFFrame<Sample>, _ plane: Int, _ row: Int, _ column: Int, _ properties: inout [Int]
    ) -> (value: Int, min: Int, max: Int) {
        var next = 0
        if plane < 3 {
            for previous in 0..<plane {
                properties[next] = frame.value(previous, row, column)
                next += 1
            }
            if planes > 3 {
                properties[next] = frame.value(3, row, column)
                next += 1
            }
        }
        let value = { (r: Int, c: Int) in frame.value(plane, r, c) }
        let left = column > 0 ? value(row, column - 1) : row > 0 ? value(row - 1, column) : ranges.min(plane)
        let top = row > 0 ? value(row - 1, column) : left
        let topLeft = row > 0 && column > 0 ? value(row - 1, column - 1) : row > 0 ? top : left
        let gradient = left + top - topLeft
        let snapped = ranges.snap(plane, properties, Self.median(gradient, left, top))
        let predicted = snapped.value
        properties[next] = predicted
        properties[next + 1] = predicted == gradient ? 0 : predicted == left ? 1 : predicted == top ? 2 : 0
        properties[next + 2] = row > 0 && column > 0 ? left - topLeft : 0
        properties[next + 3] = row > 0 && column > 0 ? topLeft - top : 0
        properties[next + 4] = row > 0 && column + 1 < width ? top - value(row - 1, column + 1) : 0
        properties[next + 5] = row > 1 ? value(row - 2, column) - top : 0
        properties[next + 6] = column > 1 ? value(row, column - 2) - left : 0
        return (predicted, snapped.min, snapped.max)
    }
}
