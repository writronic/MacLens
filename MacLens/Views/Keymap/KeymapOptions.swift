import AppKit
import Foundation

nonisolated enum KeymapOptions {
    nonisolated enum Scrolling: String, CaseIterable, Sendable {
        case automatic, trackpad, mouseWheel
    }

    static let scrolling = Option<Scrolling>("scrolling", .automatic)
}

nonisolated enum WheelSource: Equatable, Sendable {
    case trackpad, mouseWheel

    static func classify(precise: Bool, scrolling: KeymapOptions.Scrolling) -> WheelSource {
        switch scrolling {
        case .automatic: precise ? .trackpad : .mouseWheel
        case .trackpad: .trackpad
        case .mouseWheel: .mouseWheel
        }
    }
}

extension WheelSource {
    static func classify(_ event: NSEvent, scrolling: KeymapOptions.Scrolling) -> WheelSource {
        classify(precise: event.hasPreciseScrollingDeltas && !(event.phase.isEmpty && event.momentumPhase.isEmpty), scrolling: scrolling)
    }
}

struct WheelNotches {
    static let travel: CGFloat = 90
    static let pause: TimeInterval = 0.1

    private var total: CGFloat = 0
    private var taken = 0
    private var last: TimeInterval?

    mutating func takes(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.phase.isEmpty, event.momentumPhase.isEmpty else { return true }
        let across = event.scrollingDeltaX
        let along = event.scrollingDeltaY
        return takes(abs(across) > abs(along) ? across : along, at: event.timestamp)
    }

    mutating func takes(_ delta: CGFloat, at time: TimeInterval) -> Bool {
        guard delta != 0 else { return false }
        if last.map({ time - $0 > Self.pause }) ?? true || total * delta < 0 {
            total = 0
            taken = 0
        }
        last = time
        total += delta
        guard taken == 0 || abs(total) >= (CGFloat(taken) + 0.5) * Self.travel else { return false }
        taken += 1
        return true
    }
}

extension SettingsFile {
    static let keymapFields: [Field] = [
        Field(KeymapOptions.scrolling),
        Field(Keymap.option),
    ]
}
