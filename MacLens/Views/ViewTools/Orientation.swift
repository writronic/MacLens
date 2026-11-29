import CoreGraphics
import Foundation
import QuartzCore

nonisolated struct Orientation: Equatable, Sendable {
    private static let cosines = [1, 0, -1, 0]
    private static let sines = [0, 1, 0, -1]

    private(set) var turns = 0
    private(set) var flipped = false

    init(turns: Int = 0, flipped: Bool = false) {
        self.turns = (turns % 4 + 4) % 4
        self.flipped = flipped
    }

    var degrees: Int { (flipped ? (4 - turns) % 4 : turns) * 90 }

    var swapsSides: Bool { turns % 2 == 1 }

    var upright: Orientation { Orientation(turns: 0, flipped: flipped) }

    func rotatedRight() -> Orientation { Orientation(turns: flipped ? turns - 1 : turns + 1, flipped: flipped) }

    func rotatedLeft() -> Orientation { Orientation(turns: flipped ? turns + 1 : turns - 1, flipped: flipped) }

    func flippedOver() -> Orientation { Orientation(turns: turns, flipped: !flipped) }

    func flippedVertically() -> Orientation { Orientation(turns: turns + 2, flipped: !flipped) }

    func turned(to degrees: Int) -> Orientation {
        let quarters = ((degrees / 90) % 4 + 4) % 4
        return Orientation(turns: flipped ? 4 - quarters : quarters, flipped: flipped)
    }

    static func quarters(forClockwiseDegrees angle: Double) -> Int {
        Int((angle / 90).rounded())
    }

    var transform: CATransform3D {
        var turn = CATransform3DIdentity
        turn.m11 = CGFloat(Self.cosines[turns])
        turn.m12 = CGFloat(Self.sines[turns])
        turn.m21 = CGFloat(-Self.sines[turns])
        turn.m22 = CGFloat(Self.cosines[turns])
        return CATransform3DConcat(turn, CATransform3DMakeScale(flipped ? -1 : 1, 1, 1))
    }

    func screenPoint(ofPicturePoint point: CGPoint) -> CGPoint {
        var mapped = point
        for _ in 0..<turns { mapped = CGPoint(x: 1 - mapped.y, y: mapped.x) }
        if flipped { mapped.x = 1 - mapped.x }
        return mapped
    }

    func picturePoint(ofScreenPoint point: CGPoint) -> CGPoint {
        var mapped = point
        if flipped { mapped.x = 1 - mapped.x }
        for _ in 0..<turns { mapped = CGPoint(x: mapped.y, y: 1 - mapped.x) }
        return mapped
    }

    func carrying(_ screenPoint: CGPoint, to other: Orientation) -> CGPoint {
        guard other != self else { return screenPoint }
        return other.screenPoint(ofPicturePoint: picturePoint(ofScreenPoint: screenPoint))
    }
}
