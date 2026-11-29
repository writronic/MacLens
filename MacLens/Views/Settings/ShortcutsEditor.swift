import AppKit
import Combine
import Foundation
import SwiftUI

final class ShortcutsEditor: ObservableObject {
    struct Cell: Hashable {
        let action: Action
        let slot: Int
    }

    struct Move: Equatable {
        let action: Action
        let from: Action
    }

    struct Group: Equatable {
        let group: ActionGroup
        let actions: [Action]
    }

    enum Escape: Equatable {
        case stopRecording, clearFilter, closeWindow
    }

    enum WheelChoice: CaseIterable {
        case nextAndPrevious, zoom, scroll
    }

    static let cellsPerRow = 2
    private static let wheelUp = Trigger.mouse(.scrollUp, [])
    private static let wheelDown = Trigger.mouse(.scrollDown, [])

    @Published private(set) var recording: Cell?
    @Published private(set) var refusal: Keymap.Refusal?
    @Published private(set) var moved: Move?
    @Published private(set) var opened: Keymap
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var filter = ""

    let undoManager: UndoManager
    let keymaps: StoredKeymap
    var focused: Cell?
    var hovered: Cell?
    private let defaults: UserDefaults
    private let recorder: ShortcutRecorder
    private var watches: [AnyCancellable] = []
    private var seen: String

    init(keymaps: StoredKeymap, defaults: UserDefaults, undoManager: UndoManager = UndoManager(), recorder: ShortcutRecorder = ShortcutRecorder()) {
        self.keymaps = keymaps
        self.defaults = defaults
        self.undoManager = undoManager
        self.recorder = recorder
        opened = keymaps.keymap
        seen = defaults.string(forKey: Keymap.option.key) ?? Keymap.option.fallback
        let names: [Notification.Name] = [.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
        watches = names.map { name in
            NotificationCenter.default.publisher(for: name, object: undoManager).sink { [weak self] _ in self?.refreshUndo() }
        }
        watches.append(keymaps.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
        watches.append(defaults.changes { [weak self] in self?.reload() })
    }

    var keymap: Keymap { keymaps.keymap }

    var isRecording: Bool { recording != nil }

    var isListening: Bool { recorder.isListening }

    var canRevert: Bool { keymap != opened }

    var escape: Escape {
        if isRecording { return .stopRecording }
        return filter.isEmpty ? .closeWindow : .clearFilter
    }

    var groups: [Group] { Self.groups(of: Action.allCases.filter { $0.isAvailable && Self.matches($0, filter, in: keymap) }) }

    static func groups(of shown: [Action]) -> [Group] {
        ActionGroup.allCases.compactMap { group in
            let actions = shown.filter { $0.group == group }
            return actions.isEmpty ? nil : Group(group: group, actions: actions)
        }
    }

    func trigger(in cell: Cell) -> Trigger? {
        let triggers = keymap[cell.action]
        return cell.slot < triggers.count ? triggers[cell.slot] : nil
    }

    func extraTriggers(of action: Action) -> [Trigger] {
        Array(keymap[action].dropFirst(Self.cellsPerRow))
    }

    func paneOpened() {
        reload()
        opened = keymap
    }

    func reload() {
        let stored = defaults.string(forKey: Keymap.option.key) ?? Keymap.option.fallback
        guard stored != seen else { return }
        seen = stored
        let table = Keymap(rawValue: stored)
        guard table != keymap else { return }
        keymaps.keymap = table
        undoManager.removeAllActions(withTarget: self)
        refreshUndo()
    }

    func pressed(_ cell: Cell, clicks: Int?) {
        guard isRecording || (clicks ?? 2) >= 2 else { return }
        record(cell)
    }

    func record(_ cell: Cell) {
        refusal = nil
        recording = cell
        if !recorder.isListening {
            recorder.start(in: NSApp.keyWindow, handle: { [weak self] event in
                guard let self else { return event }
                return self.received(event)
            }, lost: { [weak self] in self?.stopRecording() })
        }
    }

    func stopRecording() {
        recorder.stop()
        recording = nil
        refusal = nil
    }

    func received(_ event: NSEvent) -> NSEvent? {
        if event.type == .scrollWheel {
            let source = WheelSource.classify(event, scrolling: KeymapOptions.scrolling.read(defaults))
            guard source == .mouseWheel, hovered == recording else { return event }
        }
        let trigger = Trigger(event)
        if event.type == .keyDown || trigger != nil {
            take(trigger)
            return nil
        }
        return event
    }

    func take(_ trigger: Trigger?) {
        guard let cell = recording, let trigger else { return }
        if trigger == .key(KeyEquivalent.escape.character, []) { return stopRecording() }
        if let reason = Keymap.refusal(trigger, for: cell.action) {
            refusal = reason
            return
        }
        stopRecording()
        guard self.trigger(in: cell) != trigger else { return }
        var new = keymap
        let owner = new.assign(trigger, to: cell.action, slot: cell.slot)
        write(new, moved: owner.map { Move(action: cell.action, from: $0) })
    }

    func remove(_ cell: Cell) {
        guard cell.slot < keymap[cell.action].count else { return }
        var new = keymap
        new[cell.action].remove(at: cell.slot)
        write(new)
    }

    func revert() { write(opened) }

    func restoreDefaults() { write(Keymap()) }

    var wheelChoice: WheelChoice? {
        switch (keymap.action(for: Self.wheelUp), keymap.action(for: Self.wheelDown)) {
        case (.previous, .next): .nextAndPrevious
        case (.zoomIn, .zoomOut): .zoom
        case (nil, nil): .scroll
        default: nil
        }
    }

    func pick(_ choice: WheelChoice) {
        var new = keymap
        switch choice {
        case .nextAndPrevious:
            _ = new.assign(Self.wheelUp, to: .previous, slot: new[.previous].count)
            _ = new.assign(Self.wheelDown, to: .next, slot: new[.next].count)
        case .zoom:
            _ = new.assign(Self.wheelUp, to: .zoomIn, slot: new[.zoomIn].count)
            _ = new.assign(Self.wheelDown, to: .zoomOut, slot: new[.zoomOut].count)
        case .scroll:
            for trigger in [Self.wheelUp, Self.wheelDown] {
                if let owner = new.action(for: trigger) { new[owner] = new[owner].filter { $0 != trigger } }
            }
        }
        write(new)
    }

    static func matches(_ action: Action, _ filter: String, in keymap: Keymap) -> Bool {
        guard !filter.isEmpty else { return true }
        let needle = folded(filter)
        return folded(action.title).contains(needle) || keymap[action].contains { folded($0.label).contains(needle) }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private func write(_ new: Keymap, moved: Move? = nil) {
        let old = keymap
        let owns = undoManager.groupingLevel == 0 && !undoManager.isUndoing && !undoManager.isRedoing
        let byEvent = undoManager.groupsByEvent
        if owns {
            undoManager.groupsByEvent = false
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { $0.write(old) }
        undoManager.setActionName(String(localized: "Keyboard Shortcuts", table: "Settings"))
        if owns {
            undoManager.endUndoGrouping()
            undoManager.groupsByEvent = byEvent
        }
        keymaps.keymap = new
        seen = new.rawValue
        defaults.set(seen, forKey: Keymap.option.key)
        self.moved = moved
        refreshUndo()
    }

    private func refreshUndo() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }
}
