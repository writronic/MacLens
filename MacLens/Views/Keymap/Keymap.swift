import Combine
import Foundation
import os
import SwiftUI

nonisolated struct Keymap: RawRepresentable, Equatable, Sendable {
    nonisolated enum Refusal: Equatable, Sendable {
        case system
        case needsModifier
    }

    static let option = Option<String>("keymap", "{}", accepts: { !Keymap(rawValue: $0).unreadable })

    static let reserved: [Trigger] = [
        .key("q", .command), .key("q", [.control, .command]), .key("q", [.shift, .command]), .key("q", [.option, .shift, .command]),
        .key("h", .command), .key("h", [.option, .command]), .key("m", .command),
        .key("\t", .command), .key("`", .command), .key("f", [.control, .command]), .key("t", [.option, .command]),
        .key(" ", .command), .key(" ", [.option, .command]), .key(" ", [.control, .command]), .key(" ", [.shift, .command]),
        .key(" ", .control), .key(" ", [.control, .option]),
        .key(KeyEquivalent.escape.character, []), .key(KeyEquivalent.escape.character, [.option, .command]),
        .key(KeyEquivalent.upArrow.character, .control), .key(KeyEquivalent.downArrow.character, .control),
        .key(KeyEquivalent.leftArrow.character, .control), .key(KeyEquivalent.rightArrow.character, .control),
    ]

    private(set) var overrides: [Action: [Trigger]] = [:]
    private(set) var unreadable = false
    private var index: [Trigger: Action]

    init() {
        index = Self.indexed([:])
    }

    init(rawValue: String) {
        index = Self.indexed([:])
        guard let stored = try? JSONDecoder().decode([String: [String]].self, from: Data(rawValue.utf8)) else {
            unreadable = true
            return
        }
        var overrides: [Action: [Trigger]] = [:]
        for (id, texts) in stored {
            let triggers = texts.compactMap(Trigger.init(text:))
            guard let action = Action(rawValue: id), triggers.count == texts.count else {
                unreadable = true
                return
            }
            overrides[action] = triggers
        }
        self.overrides = overrides
        index = Self.indexed(overrides)
    }

    var rawValue: String {
        let stored = Dictionary(uniqueKeysWithValues: overrides.map { ($0.key.rawValue, $0.value.map(\.text)) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(stored)).flatMap { String(data: $0, encoding: .utf8) } ?? Self.option.fallback
    }

    subscript(action: Action) -> [Trigger] {
        get { overrides[action] ?? action.builtIn }
        set {
            overrides[action] = newValue == action.builtIn ? nil : newValue
            index = Self.indexed(overrides)
            unreadable = false
        }
    }

    func action(for trigger: Trigger) -> Action? {
        index[trigger]
    }

    func menuTrigger(_ action: Action) -> Trigger? {
        self[action].first { $0.isMenuKey && index[$0] == action }
    }

    func menuKey(_ action: Action) -> KeyboardShortcut? {
        menuTrigger(action)?.shortcut(localization: overrides[action] == nil ? .automatic : .custom)
    }

    mutating func assign(_ trigger: Trigger, to action: Action, slot: Int) -> Action? {
        let owner = self.action(for: trigger)
        for other in Action.allCases where other != action && self[other].contains(trigger) {
            self[other] = self[other].filter { $0 != trigger }
        }
        var triggers = self[action]
        let kept = min(slot, triggers.count)
        if slot < triggers.count { triggers[slot] = trigger } else { triggers.append(trigger) }
        self[action] = triggers.enumerated().filter { $0.offset == kept || $0.element != trigger }.map(\.element)
        return owner == action ? nil : owner
    }

    static func refusal(_ trigger: Trigger, for action: Action) -> Refusal? {
        if reserved.contains(trigger) { return .system }
        if action.isMenuOnly, !trigger.isMenuKey { return .needsModifier }
        return nil
    }

    private static func indexed(_ overrides: [Action: [Trigger]]) -> [Trigger: Action] {
        var index: [Trigger: Action] = [:]
        for action in Action.allCases where action.isAvailable {
            for trigger in overrides[action] ?? action.builtIn where index[trigger] == nil { index[trigger] = action }
        }
        return index
    }
}

@MainActor
final class StoredKeymap: ObservableObject {
    static let shared = StoredKeymap(defaults: .standard)
    @Published var keymap = Keymap()
    private(set) var decodes = 0

    init(defaults: UserDefaults) {
        keymap = Keymap(rawValue: defaults.string(forKey: Keymap.option.key) ?? Keymap.option.fallback)
        decodes += 1
        if keymap.unreadable {
            Logger(subsystem: "com.writronic.maclens", category: "keymap").error("The stored keymap does not decode; every built-in key stays.")
        }
    }
}
