import AppKit
import CoreGraphics
import Foundation
import MacLensInterface

nonisolated enum SwipeStep {
    static func offset(completed amount: CGFloat) -> Int? {
        if amount <= -1 { return 1 }
        if amount >= 1 { return -1 }
        return nil
    }

    static func offset(swipeDeltaX deltaX: CGFloat, invertedFromDevice inverted: Bool) -> Int? {
        offset(completed: inverted ? -deltaX : deltaX)
    }
}

nonisolated enum ClickHalves {
    static let ignoredModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    static func offset(x: CGFloat, width: CGFloat) -> Int {
        x < width / 2 ? -1 : 1
    }

    static func counts(_ event: NSEvent) -> Bool {
        event.type == .leftMouseDown && event.clickCount == 1 && event.modifierFlags.intersection(ignoredModifiers).isEmpty
    }
}

struct SideSteps {
    static let travel: CGFloat = 50

    enum Take: Equatable {
        case pass
        case tail
        case step(Int)
    }

    private var notches = WheelNotches()
    private var armed = false
    private var stepped = false
    private var across: CGFloat = 0
    private var along: CGFloat = 0

    mutating func take(_ event: NSEvent, free: () -> Bool) -> Take {
        let phase = event.phase
        let began = phase.contains(.began)
        if began || phase.contains(.mayBegin) { (armed, stepped, across, along) = (false, false, 0, 0) }
        if stepped, !phase.isEmpty || !event.momentumPhase.isEmpty { return .tail }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), event.momentumPhase.isEmpty else { return .pass }
        guard !phase.isEmpty else {
            guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), free(), notches.takes(event) else { return .pass }
            return .step(event.scrollingDeltaX < 0 ? 1 : -1)
        }
        if began { armed = free() }
        guard armed else { return .pass }
        across += event.scrollingDeltaX
        along += event.scrollingDeltaY
        let reached = max(abs(across), abs(along)) >= Self.travel
        if reached || !phase.isDisjoint(with: [.ended, .cancelled]) { armed = false }
        guard reached, abs(across) > abs(along) else { return .pass }
        stepped = true
        return .step(across < 0 ? 1 : -1)
    }
}

final class PointerNavigation {
    var clicksStep = false
    var delay = Duration.seconds(NSEvent.doubleClickInterval)
    private(set) var pending: Task<Void, Never>?
    private var press: (point: NSPoint, url: URL, page: Int)?
    private var sides = SideSteps()

    func swiped(_ event: NSEvent, on scroller: PictureScroller) -> Bool {
        swiped(event, when: { scroller.shown != nil && !scroller.canPan }) { [weak scroller] in scroller?.stepPicture($0) }
    }

    func swiped(_ event: NSEvent, when free: () -> Bool = { true }, step: @escaping @MainActor (Int) -> Void) -> Bool {
        switch sides.take(event, free: free) {
        case .pass: return false
        case .tail: return true
        case .step(let offset):
            step(offset)
            return true
        }
    }

    func pressed(_ event: NSEvent, on scroller: PictureScroller) {
        cancel()
        guard clicksStep, ClickHalves.counts(event), !scroller.canPan, let shown = scroller.shown else { return }
        press = (scroller.convert(event.locationInWindow, from: nil), shown.url, shown.page)
    }

    func dragged() {
        press = nil
    }

    func released(_ event: NSEvent, on scroller: PictureScroller) {
        guard let press, event.type == .leftMouseUp else { return }
        self.press = nil
        guard stillSteps(scroller, from: press) else { return }
        let offset = ClickHalves.offset(x: press.point.x, width: scroller.bounds.width)
        guard scroller.options.doubleClick != .nothing else { return scroller.stepPicture(offset) }
        pending = Task { [weak self, weak scroller, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let scroller, self.stillSteps(scroller, from: press) else { return }
            scroller.stepPicture(offset)
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        press = nil
    }

    private func stillSteps(_ scroller: PictureScroller, from press: (point: NSPoint, url: URL, page: Int)) -> Bool {
        clicksStep && !scroller.canPan && scroller.shown?.url == press.url && scroller.shown?.page == press.page
    }
}
