import AppKit
import SwiftUI

nonisolated enum MouseTrigger: String, CaseIterable, Sendable {
    case middle, button4, button5, scrollUp, scrollDown
}

nonisolated enum Trigger: Hashable, Sendable {
    case key(Character, EventModifiers)
    case mouse(MouseTrigger, EventModifiers)

    static let glyphs: [(modifier: EventModifiers, glyph: Character)] = [
        (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"), (.numericPad, "⌨"),
    ]

    private static let eventFlags: [(flag: NSEvent.ModifierFlags, modifier: EventModifiers)] = [
        (.control, .control), (.option, .option), (.shift, .shift), (.command, .command),
    ]

    private static let buttons: [Int: MouseTrigger] = [2: .middle, 3: .button4, 4: .button5]

    init?(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            guard let text = event.charactersIgnoringModifiers?.lowercased(), text.count == 1, let key = text.first else { return nil }
            var modifiers = Self.modifiers(event.modifierFlags)
            if event.modifierFlags.contains(.numericPad), event.specialKey == nil { modifiers.insert(.numericPad) }
            self = .key(key == "\u{7F}" ? KeyEquivalent.delete.character : key, modifiers)
        case .otherMouseDown:
            guard let button = Self.buttons[event.buttonNumber] else { return nil }
            self = .mouse(button, Self.modifiers(event.modifierFlags))
        case .scrollWheel:
            let delta = event.scrollingDeltaY
            guard delta != 0, abs(delta) >= abs(event.scrollingDeltaX) else { return nil }
            self = .mouse(delta > 0 ? .scrollUp : .scrollDown, Self.modifiers(event.modifierFlags))
        default:
            return nil
        }
    }

    init?(text: String) {
        var modifiers: EventModifiers = []
        var rest = Substring(text)
        while rest.count > 1, let glyph = Self.glyphs.first(where: { $0.glyph == rest.first }) {
            modifiers.insert(glyph.modifier)
            rest = rest.dropFirst()
        }
        if let button = MouseTrigger(rawValue: String(rest)) {
            self = .mouse(button, modifiers)
        } else if rest.count == 1, let key = rest.first, String(key) == key.lowercased() {
            self = .key(key, modifiers)
        } else {
            return nil
        }
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> EventModifiers {
        var modifiers: EventModifiers = []
        for pair in Self.eventFlags where flags.contains(pair.flag) { modifiers.insert(pair.modifier) }
        return modifiers
    }

    var modifiers: EventModifiers {
        switch self {
        case .key(_, let modifiers), .mouse(_, let modifiers): modifiers
        }
    }

    var text: String {
        let glyphs = String(Self.glyphs.filter { modifiers.contains($0.modifier) }.map(\.glyph))
        return switch self {
        case .key(let key, _): glyphs + String(key)
        case .mouse(let button, _): glyphs + button.rawValue
        }
    }

    var isBare: Bool { modifiers.isDisjoint(with: [.command, .option, .control]) }

    var isFunctionKey: Bool {
        guard case .key(let key, _) = self, let value = key.unicodeScalars.first?.value else { return false }
        return (NSF1FunctionKey...NSF35FunctionKey).contains(Int(value))
    }

    var isMenuKey: Bool {
        guard case .key = self else { return false }
        return !isBare || isFunctionKey
    }

    func shortcut(localization: KeyboardShortcut.Localization) -> KeyboardShortcut? {
        guard case .key(let key, let modifiers) = self else { return nil }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers, localization: localization)
    }

    func hash(into hasher: inout Hasher) {
        switch self {
        case .key(let key, let modifiers):
            hasher.combine(0)
            hasher.combine(key)
            hasher.combine(modifiers.rawValue)
        case .mouse(let button, let modifiers):
            hasher.combine(1)
            hasher.combine(button)
            hasher.combine(modifiers.rawValue)
        }
    }
}
