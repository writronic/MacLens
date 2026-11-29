import AppKit
import Foundation

struct GalleryWheel {
    enum Move: Equatable {
        case pass
        case scroll(CGFloat)
        case step(Int)
    }

    static let line: CGFloat = 40

    private var stepped = false
    private var notches = WheelNotches()

    mutating func move(for event: NSEvent, wheel: GalleryOptions.Wheel, scrolling: KeymapOptions.Scrolling, horizontal: Bool) -> Move {
        let across = event.scrollingDeltaX
        let along = event.scrollingDeltaY
        let delta = abs(across) > abs(along) ? across : along
        switch wheel {
        case .scrolls:
            let source = WheelSource.classify(event, scrolling: scrolling)
            guard horizontal, source == .mouseWheel, delta != 0 else { return .pass }
            return .scroll(-delta * (event.hasPreciseScrollingDeltas ? 1 : Self.line))
        case .steps:
            if event.phase == .began { stepped = false }
            guard event.momentumPhase.isEmpty, delta != 0 else { return .step(0) }
            if !event.phase.isEmpty {
                guard !stepped else { return .step(0) }
                stepped = true
            } else if !notches.takes(event) {
                return .step(0)
            }
            return .step(delta < 0 ? 1 : -1)
        }
    }
}
