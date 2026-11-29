import CoreGraphics
import Foundation
import MacLensInterface

enum SVGSegment: Sendable, Equatable {
    case move(CGPoint)
    case line(CGPoint)
    case quad(CGPoint, CGPoint)
    case cubic(CGPoint, CGPoint, CGPoint)
    case close
}

enum SVGPathData {
    static let kappa = 0.5522847498307936

    static func segments(_ text: String, budget: inout Int) throws -> [SVGSegment] {
        var joints: Set<Int> = []
        return try segments(text, budget: &budget, joints: &joints)
    }

    static func segments(_ text: String, budget: inout Int, joints: inout Set<Int>) throws -> [SVGSegment] {
        var scanner = SVGScanner(text)
        var path = Builder()
        var command: UInt8 = 0
        while true {
            scanner.skipSpaces()
            guard let byte = scanner.peek else { break }
            if Self.commands.contains(byte | 0x20) {
                command = byte
                scanner.index += 1
                scanner.skipSpaces()
            } else if command == 0 || command | 0x20 == UInt8(ascii: "z") {
                break
            }
            let lower = command | 0x20
            guard path.started || lower == UInt8(ascii: "m") else { break }
            let base = command == lower ? path.current : .zero
            switch lower {
            case UInt8(ascii: "m"):
                guard let point = point(&scanner) else { return path.segments }
                try path.move(to: point + base, budget: &budget)
                command = command == lower ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "z"):
                try path.close(budget: &budget)
            case UInt8(ascii: "l"):
                guard let point = point(&scanner) else { return path.segments }
                try path.add(.line(point + base), budget: &budget)
            case UInt8(ascii: "h"):
                guard let x = number(&scanner) else { return path.segments }
                try path.add(.line(CGPoint(x: x + base.x, y: path.current.y)), budget: &budget)
            case UInt8(ascii: "v"):
                guard let y = number(&scanner) else { return path.segments }
                try path.add(.line(CGPoint(x: path.current.x, y: y + base.y)), budget: &budget)
            case UInt8(ascii: "c"):
                guard let first = point(&scanner), let second = point(&scanner), let end = point(&scanner) else { return path.segments }
                try path.add(.cubic(first + base, second + base, end + base), budget: &budget)
            case UInt8(ascii: "s"):
                guard let second = point(&scanner), let end = point(&scanner) else { return path.segments }
                try path.add(.cubic(path.reflected(cubic: true), second + base, end + base), budget: &budget)
            case UInt8(ascii: "q"):
                guard let control = point(&scanner), let end = point(&scanner) else { return path.segments }
                try path.add(.quad(control + base, end + base), budget: &budget)
            case UInt8(ascii: "t"):
                guard let end = point(&scanner) else { return path.segments }
                try path.add(.quad(path.reflected(cubic: false), end + base), budget: &budget)
            case UInt8(ascii: "a"):
                guard let rx = number(&scanner), let ry = number(&scanner), let rotation = number(&scanner),
                      let large = flag(&scanner), let sweep = flag(&scanner), let end = point(&scanner) else { return path.segments }
                let pieces = arc(from: path.current, to: end + base, radii: CGSize(width: rx, height: ry), rotation: rotation,
                                 large: large, sweep: sweep)
                for (number, piece) in pieces.enumerated() {
                    try path.add(piece, budget: &budget)
                    if number > 0 { joints.insert(path.segments.count - 1) }
                }
                path.current = end + base
                path.cubicControl = nil
                path.quadControl = nil
            default:
                return path.segments
            }
            scanner.skipSeparator()
        }
        return path.segments
    }

    static func points(_ text: String, closed: Bool, budget: inout Int) throws -> [SVGSegment] {
        var scanner = SVGScanner(text)
        var path = Builder()
        scanner.skipSpaces()
        while let point = point(&scanner) {
            if path.started {
                try path.add(.line(point), budget: &budget)
            } else {
                try path.move(to: point, budget: &budget)
            }
        }
        if closed, path.started { try path.close(budget: &budget) }
        return path.segments
    }

    static func ellipse(center: CGPoint, rx: Double, ry: Double) -> [SVGSegment] {
        let (x, y, kx, ky) = (center.x, center.y, rx * kappa, ry * kappa)
        return [
            .move(CGPoint(x: x + rx, y: y)),
            .cubic(CGPoint(x: x + rx, y: y + ky), CGPoint(x: x + kx, y: y + ry), CGPoint(x: x, y: y + ry)),
            .cubic(CGPoint(x: x - kx, y: y + ry), CGPoint(x: x - rx, y: y + ky), CGPoint(x: x - rx, y: y)),
            .cubic(CGPoint(x: x - rx, y: y - ky), CGPoint(x: x - kx, y: y - ry), CGPoint(x: x, y: y - ry)),
            .cubic(CGPoint(x: x + kx, y: y - ry), CGPoint(x: x + rx, y: y - ky), CGPoint(x: x + rx, y: y)),
            .close,
        ]
    }

    static func rect(_ rect: CGRect, rx: Double, ry: Double) -> [SVGSegment] {
        let (left, top, right, bottom) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        guard rx > 0, ry > 0 else {
            return [.move(CGPoint(x: left, y: top)), .line(CGPoint(x: right, y: top)), .line(CGPoint(x: right, y: bottom)),
                    .line(CGPoint(x: left, y: bottom)), .close]
        }
        let (kx, ky) = (rx * (1 - kappa), ry * (1 - kappa))
        return [
            .move(CGPoint(x: left + rx, y: top)),
            .line(CGPoint(x: right - rx, y: top)),
            .cubic(CGPoint(x: right - kx, y: top), CGPoint(x: right, y: top + ky), CGPoint(x: right, y: top + ry)),
            .line(CGPoint(x: right, y: bottom - ry)),
            .cubic(CGPoint(x: right, y: bottom - ky), CGPoint(x: right - kx, y: bottom), CGPoint(x: right - rx, y: bottom)),
            .line(CGPoint(x: left + rx, y: bottom)),
            .cubic(CGPoint(x: left + kx, y: bottom), CGPoint(x: left, y: bottom - ky), CGPoint(x: left, y: bottom - ry)),
            .line(CGPoint(x: left, y: top + ry)),
            .cubic(CGPoint(x: left, y: top + ky), CGPoint(x: left + kx, y: top), CGPoint(x: left + rx, y: top)),
            .close,
        ]
    }

    static func arc(from start: CGPoint, to end: CGPoint, radii: CGSize, rotation: Double, large: Bool, sweep: Bool) -> [SVGSegment] {
        guard start != end else { return [] }
        var rx = abs(radii.width)
        var ry = abs(radii.height)
        guard rx > 0, ry > 0 else { return [.line(end)] }
        let phi = rotation * .pi / 180
        let (cosine, sine) = (cos(phi), sin(phi))
        let halfX = (start.x - end.x) / 2
        let halfY = (start.y - end.y) / 2
        let x1 = cosine * halfX + sine * halfY
        let y1 = -sine * halfX + cosine * halfY
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let root = (max(0, numerator / denominator)).squareRoot() * (large == sweep ? -1 : 1)
        let centerX1 = root * rx * y1 / ry
        let centerY1 = -root * ry * x1 / rx
        let center = CGPoint(x: cosine * centerX1 - sine * centerY1 + (start.x + end.x) / 2,
                             y: sine * centerX1 + cosine * centerY1 + (start.y + end.y) / 2)
        let startAngle = angle(1, 0, (x1 - centerX1) / rx, (y1 - centerY1) / ry)
        var delta = angle((x1 - centerX1) / rx, (y1 - centerY1) / ry, (-x1 - centerX1) / rx, (-y1 - centerY1) / ry)
        guard delta.isFinite, startAngle.isFinite, center.x.isFinite, center.y.isFinite else { return [.line(end)] }
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        let count = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = delta / Double(count)
        let k = 4 / 3 * tan(step / 4)
        func point(_ t: Double) -> CGPoint {
            CGPoint(x: center.x + rx * cos(t) * cosine - ry * sin(t) * sine, y: center.y + rx * cos(t) * sine + ry * sin(t) * cosine)
        }
        func tangent(_ t: Double) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cosine - ry * cos(t) * sine, y: -rx * sin(t) * sine + ry * cos(t) * cosine)
        }
        var pieces: [SVGSegment] = []
        var from = start
        for index in 0..<count {
            let t1 = startAngle + Double(index) * step
            let t2 = t1 + step
            let to = index == count - 1 ? end : point(t2)
            pieces.append(.cubic(from + tangent(t1) * k, to - tangent(t2) * k, to))
            from = to
        }
        return pieces
    }

    static func bounds(_ segments: [SVGSegment]) -> CGRect? {
        var box: CGRect?
        func add(_ point: CGPoint) {
            let dot = CGRect(origin: point, size: .zero)
            box = box?.union(dot) ?? dot
        }
        for segment in segments {
            switch segment {
            case .move(let point), .line(let point): add(point)
            case .quad(let control, let point): add(control); add(point)
            case .cubic(let first, let second, let point): add(first); add(second); add(point)
            case .close: break
            }
        }
        return box
    }

    static func lengthBound(_ segments: [SVGSegment]) -> Double {
        var total = 0.0
        var current = CGPoint.zero
        var start = CGPoint.zero
        func walk(_ points: CGPoint...) {
            for point in points {
                total += hypot(point.x - current.x, point.y - current.y)
                current = point
            }
        }
        for segment in segments {
            switch segment {
            case .move(let point):
                current = point
                start = point
            case .line(let point): walk(point)
            case .quad(let control, let point): walk(control, point)
            case .cubic(let first, let second, let point): walk(first, second, point)
            case .close: walk(start)
            }
        }
        return total
    }

    private static let commands = Set("mzlhvcsqta".utf8)

    private static func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
        atan2(ux * vy - uy * vx, ux * vx + uy * vy)
    }

    private static func number(_ scanner: inout SVGScanner) -> Double? {
        scanner.skipSpaces()
        guard let value = scanner.number() else { return nil }
        scanner.skipSeparator()
        return value
    }

    private static func point(_ scanner: inout SVGScanner) -> CGPoint? {
        let start = scanner.index
        guard let x = number(&scanner), let y = number(&scanner) else {
            scanner.index = start
            return nil
        }
        return CGPoint(x: x, y: y)
    }

    private static func flag(_ scanner: inout SVGScanner) -> Bool? {
        scanner.skipSpaces()
        guard let byte = scanner.peek, byte == UInt8(ascii: "0") || byte == UInt8(ascii: "1") else { return nil }
        scanner.index += 1
        scanner.skipSeparator()
        return byte == UInt8(ascii: "1")
    }

    private struct Builder {
        var segments: [SVGSegment] = []
        var current = CGPoint.zero
        var start = CGPoint.zero
        var started = false
        var reopen = false
        var cubicControl: CGPoint?
        var quadControl: CGPoint?

        func reflected(cubic: Bool) -> CGPoint {
            guard let control = cubic ? cubicControl : quadControl else { return current }
            return CGPoint(x: 2 * current.x - control.x, y: 2 * current.y - control.y)
        }

        mutating func move(to point: CGPoint, budget: inout Int) throws {
            try spend(&budget)
            segments.append(.move(point))
            current = point
            start = point
            started = true
            reopen = false
            cubicControl = nil
            quadControl = nil
        }

        mutating func close(budget: inout Int) throws {
            try spend(&budget)
            segments.append(.close)
            current = start
            reopen = true
            cubicControl = nil
            quadControl = nil
        }

        mutating func add(_ segment: SVGSegment, budget: inout Int) throws {
            if reopen { try move(to: start, budget: &budget) }
            try spend(&budget)
            segments.append(segment)
            cubicControl = nil
            quadControl = nil
            switch segment {
            case .line(let point):
                current = point
            case .quad(let control, let point):
                quadControl = control
                current = point
            case .cubic(_, let second, let point):
                cubicControl = second
                current = point
            case .move, .close:
                break
            }
        }

        private func spend(_ budget: inout Int) throws {
            guard budget > 0 else { throw MacLensError.tooLarge }
            budget -= 1
        }
    }
}

private func + (left: CGPoint, right: CGPoint) -> CGPoint { CGPoint(x: left.x + right.x, y: left.y + right.y) }
private func - (left: CGPoint, right: CGPoint) -> CGPoint { CGPoint(x: left.x - right.x, y: left.y - right.y) }
private func * (point: CGPoint, scale: Double) -> CGPoint { CGPoint(x: point.x * scale, y: point.y * scale) }
