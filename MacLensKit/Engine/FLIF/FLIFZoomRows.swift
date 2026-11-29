import Foundation
import MacLensInterface

extension FLIFDecoder {
    private struct Zoom {
        let frame: FLIFFrame<Sample>
        let stride: Int
        let rowShift: Int
        let columnShift: Int
        let rows: Int
        let columns: Int

        func at(_ plane: Int, _ row: Int, _ column: Int) -> Int {
            frame.planes[plane][(row << rowShift) * stride + (column << columnShift)].int
        }

        func set(_ plane: Int, _ row: Int, _ column: Int, _ value: Int) {
            frame.planes[plane][(row << rowShift) * stride + (column << columnShift)] = Sample(wrapping: value)
        }
    }

    private func zoom(_ frame: FLIFFrame<Sample>, _ level: Int) -> Zoom {
        Zoom(
            frame: frame, stride: header.columns(base), rowShift: (level + 1) / 2 - base / 2, columnShift: level / 2 - base / 2,
            rows: header.rows(level), columns: header.columns(level)
        )
    }

    func zoomRow(
        _ plane: Int, _ index: Int, _ level: Int, _ row: Int, _ horizontal: Bool, _ predictor: Int,
        _ coder: inout FLIFPixelCoder, _ properties: inout [Int]
    ) throws {
        let frame = frames[index]
        let view = zoom(frame, level)
        let first = horizontal ? 0 : 1
        let step = horizontal ? 1 : 2
        if frame.seenBefore >= 0 {
            let source = zoom(frames[frame.seenBefore], level)
            for column in stride(from: first, to: view.columns, by: step) { view.set(plane, row, column, source.at(plane, row, column)) }
            return
        }
        let invisible = alphaZero && plane < 3
        var begin = first
        var end = view.columns
        if index > 0 {
            let span = frame.span(row << ((level + 1) / 2))
            begin = span.begin >> (level / 2)
            end = 1 + (span.end - 1) >> (level / 2)
            if !horizontal {
                end |= 1
                if begin > 1, begin & 1 == 0 { begin -= 1 }
                if begin == 0 { begin = 1 }
            }
            let previous = zoom(frames[index - 1], level)
            if invisible {
                fillHidden(view, previous, plane, row, stride(from: first, to: begin, by: step), horizontal)
            } else if plane != 4 {
                for column in stride(from: first, to: begin, by: step) { view.set(plane, row, column, previous.at(plane, row, column)) }
                for column in stride(from: end, to: view.columns, by: step) { view.set(plane, row, column, previous.at(plane, row, column)) }
            }
        }
        for column in stride(from: begin, to: end, by: step) {
            if invisible, view.at(3, row, column) == 0 {
                view.set(plane, row, column, hiddenGuess(view, plane, row, column, horizontal))
                continue
            }
            if lookback, plane < 4 {
                let back = view.at(4, row, column)
                if back > 0 {
                    guard back <= index else { throw MacLensError.damaged }
                    view.set(plane, row, column, zoom(frames[index - back], level).at(plane, row, column))
                    continue
                }
            }
            var predicted = guess(view, plane, row, column, horizontal, predictor, &properties)
            if lookback, plane == 4, predicted.max > index { predicted.max = index }
            if lookback, predicted.value > predicted.max || predicted.value < predicted.min { predicted.value = predicted.min }
            let value = try coder.read(properties, predicted.min - predicted.value, predicted.max - predicted.value, &decoder)
            view.set(plane, row, column, value + predicted.value)
        }
        if index > 0, invisible {
            fillHidden(view, zoom(frames[index - 1], level), plane, row, stride(from: end, to: view.columns, by: step), horizontal)
        }
    }

    private func fillHidden(_ view: Zoom, _ previous: Zoom, _ plane: Int, _ row: Int, _ columns: StrideTo<Int>, _ horizontal: Bool) {
        for column in columns {
            let hidden = view.at(3, row, column) == 0
            view.set(plane, row, column, hidden ? hiddenGuess(view, plane, row, column, horizontal) : previous.at(plane, row, column))
        }
    }

    private func hiddenGuess(_ view: Zoom, _ plane: Int, _ row: Int, _ column: Int, _ horizontal: Bool) -> Int {
        let at = { (r: Int, c: Int) in view.at(plane, r, c) }
        if horizontal {
            let top = at(row - 1, column)
            let bottom = row + 1 < view.rows ? at(row + 1, column) : top
            let left = column > 0 ? at(row, column - 1) : top
            switch invisiblePredictor {
            case 0: return (top + bottom) >> 1
            case 1:
                let topLeft = column > 0 ? at(row - 1, column - 1) : top
                let bottomLeft = column > 0 && row + 1 < view.rows ? at(row + 1, column - 1) : left
                return Self.median((top + bottom) >> 1, left + top - topLeft, left + bottom - bottomLeft)
            default: return Self.median(top, bottom, left)
            }
        }
        let left = at(row, column - 1)
        let right = column + 1 < view.columns ? at(row, column + 1) : left
        let top = row > 0 ? at(row - 1, column) : left
        switch invisiblePredictor {
        case 0: return (left + right) >> 1
        case 1:
            let topLeft = row > 0 ? at(row - 1, column - 1) : left
            let topRight = row > 0 && column + 1 < view.columns ? at(row - 1, column + 1) : top
            return Self.median((left + right) >> 1, left + top - topLeft, right + top - topRight)
        default: return Self.median(top, left, right)
        }
    }

    private func guess(
        _ view: Zoom, _ plane: Int, _ row: Int, _ column: Int, _ horizontal: Bool, _ predictor: Int, _ properties: inout [Int]
    ) -> (value: Int, min: Int, max: Int) {
        var next = 0
        func push(_ value: Int) {
            properties[next] = value
            next += 1
        }
        if plane < 3 {
            if plane > 0 { push(view.at(0, row, column)) }
            if plane > 1 { push(view.at(1, row, column)) }
            if planes > 3 { push(view.at(3, row, column)) }
        }
        let at = { (r: Int, c: Int) in view.at(plane, r, c) }
        let below = row + 1 < view.rows
        let right = column + 1 < view.columns
        let left: Int
        let top: Int
        let snapped: (min: Int, max: Int, value: Int)
        if horizontal {
            top = at(row - 1, column)
            left = column > 0 ? at(row, column - 1) : top
            let topLeft = column > 0 ? at(row - 1, column - 1) : top
            let topRight = right ? at(row - 1, column + 1) : top
            let bottomLeft = below && column > 0 ? at(row + 1, column - 1) : left
            let bottom = below ? at(row + 1, column) : left
            let average = (top + bottom) >> 1
            let gradient = left + top - topLeft
            let middle = Self.median(average, gradient, left + bottom - bottomLeft)
            push(middle == average ? 0 : middle == gradient ? 1 : 2)
            if plane == 1 || plane == 2 {
                push(view.at(0, row, column) - ((view.at(0, row - 1, column) + view.at(0, below ? row + 1 : row - 1, column)) >> 1))
            }
            snapped = ranges.snap(plane, properties, predictor == 0 ? average : predictor == 1 ? middle : Self.median(top, bottom, left))
            let bottomRight = right && below ? at(row + 1, column + 1) : bottom
            push(top - bottom)
            push(top - ((topLeft + topRight) >> 1))
            push(left - ((bottomLeft + topLeft) >> 1))
            push(bottom - ((bottomLeft + bottomRight) >> 1))
        } else {
            left = at(row, column - 1)
            top = row > 0 ? at(row - 1, column) : left
            let topLeft = row > 0 ? at(row - 1, column - 1) : left
            let topRight = row > 0 && right ? at(row - 1, column + 1) : top
            let bottomLeft = below ? at(row + 1, column - 1) : left
            let after = right ? at(row, column + 1) : top
            let average = (left + after) >> 1
            let gradient = left + top - topLeft
            let middle = Self.median(average, gradient, after + top - topRight)
            push(middle == average ? 0 : middle == gradient ? 1 : 2)
            if plane == 1 || plane == 2 {
                push(view.at(0, row, column) - ((view.at(0, row, column - 1) + view.at(0, row, right ? column + 1 : column - 1)) >> 1))
            }
            snapped = ranges.snap(plane, properties, predictor == 0 ? average : predictor == 1 ? middle : Self.median(top, left, after))
            let bottomRight = right && below ? at(row + 1, column + 1) : after
            push(left - after)
            push(left - ((bottomLeft + topLeft) >> 1))
            push(top - ((topLeft + topRight) >> 1))
            push(after - ((bottomRight + topRight) >> 1))
        }
        push(snapped.value)
        if plane != 2 {
            push(row > 1 ? at(row - 2, column) - top : 0)
            push(column > 1 ? at(row, column - 2) - left : 0)
        }
        return (snapped.value, snapped.min, snapped.max)
    }
}
