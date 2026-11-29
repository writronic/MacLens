import AppKit
import SwiftUI

nonisolated extension Trigger {
    var label: String {
        let glyphs = String(Self.glyphs.filter { modifiers.contains($0.modifier) }.map(\.glyph))
        let key = Self.named(self)?.glyph ?? Self.plainKey(self).replacing("-", with: "\u{2212}")
        return glyphs + (isWordKey && !glyphs.isEmpty ? " " : "") + key
    }

    private var isWordKey: Bool {
        switch self {
        case .mouse: true
        case .key(let key, _): key == KeyEquivalent.space.character
        }
    }

    var spoken: String {
        let words = [
            (EventModifiers.control, String(localized: "Control", table: "Settings")),
            (.option, String(localized: "Option", table: "Settings")),
            (.shift, String(localized: "Shift", table: "Settings")),
            (.command, String(localized: "Command", table: "Settings")),
            (.numericPad, String(localized: "Keypad", table: "Settings")),
        ]
        let held = words.filter { modifiers.contains($0.0) }.map(\.1)
        return (held + [Self.named(self)?.spoken ?? Self.plainKey(self)]).joined(separator: " ")
    }

    private static func plainKey(_ trigger: Trigger) -> String {
        guard case .key(let key, _) = trigger else { return "" }
        if trigger.isFunctionKey, let value = key.unicodeScalars.first?.value { return "F\(Int(value) - NSF1FunctionKey + 1)" }
        return String(key).uppercased()
    }

    private static func named(_ trigger: Trigger) -> (glyph: String, spoken: String)? {
        switch trigger {
        case .mouse(let button, _):
            let name = name(of: button)
            return (name, name)
        case .key(let key, _):
            return named(key)
        }
    }

    private static func name(of button: MouseTrigger) -> String {
        switch button {
        case .middle: String(localized: "Middle Button", table: "Settings")
        case .button4: String(localized: "Button 4", table: "Settings")
        case .button5: String(localized: "Button 5", table: "Settings")
        case .scrollUp: String(localized: "Scroll Up", table: "Settings")
        case .scrollDown: String(localized: "Scroll Down", table: "Settings")
        }
    }

    private static func named(_ key: Character) -> (glyph: String, spoken: String)? {
        switch key {
        case KeyEquivalent.upArrow.character: ("↑", String(localized: "Up Arrow", table: "Settings"))
        case KeyEquivalent.downArrow.character: ("↓", String(localized: "Down Arrow", table: "Settings"))
        case KeyEquivalent.leftArrow.character: ("←", String(localized: "Left Arrow", table: "Settings"))
        case KeyEquivalent.rightArrow.character: ("→", String(localized: "Right Arrow", table: "Settings"))
        case KeyEquivalent.home.character: ("↖", String(localized: "Home", table: "Settings"))
        case KeyEquivalent.end.character: ("↘", String(localized: "End", table: "Settings"))
        case KeyEquivalent.pageUp.character: ("⇞", String(localized: "Page Up", table: "Settings"))
        case KeyEquivalent.pageDown.character: ("⇟", String(localized: "Page Down", table: "Settings"))
        case KeyEquivalent.delete.character: ("⌫", String(localized: "Delete", table: "Settings"))
        case KeyEquivalent.deleteForward.character: ("⌦", String(localized: "Forward Delete", table: "Settings"))
        case KeyEquivalent.tab.character: ("⇥", String(localized: "Tab", table: "Settings"))
        case KeyEquivalent.return.character: ("↩", String(localized: "Return", table: "Settings"))
        case "\u{3}": ("⌤", String(localized: "Enter", table: "Settings"))
        case KeyEquivalent.escape.character: ("⎋", String(localized: "Escape", table: "Settings"))
        case KeyEquivalent.clear.character: ("⌧", String(localized: "Clear", table: "Settings"))
        case KeyEquivalent.space.character:
            (String(localized: "Space", table: "Settings"), String(localized: "Space", table: "Settings"))
        default: nil
        }
    }
}
