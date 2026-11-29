import AppKit
import SwiftUI

struct ShortcutsPane: View {
    @ObservedObject var editor: ShortcutsEditor
    @FocusState private var focus: ShortcutsEditor.Cell?

    var body: some View {
        Form {
            if editor.keymap.unreadable {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("Some saved shortcuts could not be read. MacLens uses the standard keys for them.", tableName: "Settings")
                    }
                }
            }
            Section {
                HStack(spacing: 8) {
                    FilterField(text: $editor.filter)
                    Button { editor.undoManager.undo() } label: { Text("Undo", tableName: "Settings") }
                        .disabled(!editor.canUndo)
                    Button { editor.undoManager.redo() } label: { Text("Redo", tableName: "Settings") }
                        .disabled(!editor.canRedo)
                }
                .settingsAnchor(.keyboardShortcuts)
            }
            ForEach(editor.groups, id: \.group) { group in
                Section {
                    ForEach(group.actions, id: \.self) { ShortcutRow(editor: editor, action: $0, focus: $focus) }
                } header: {
                    Text(verbatim: group.group.title).font(.headline)
                }
            }
            Section {
                HStack(spacing: 8) {
                    Spacer()
                    Button { editor.revert() } label: { Text("Revert", tableName: "Settings") }
                        .disabled(!editor.canRevert)
                    Button { confirmRestore() } label: { Text("Restore Defaults", tableName: "Settings") }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { editor.paneOpened() }
        .onDisappear { editor.stopRecording() }
        .onChange(of: focus) { editor.focused = $0 }
    }

    private func confirmRestore() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Restore the default shortcuts?", table: "Settings")
        alert.addButton(withTitle: String(localized: "Restore", table: "Settings"))
        alert.addButton(withTitle: String(localized: "Cancel", table: "Settings"))
        if alert.runModal() == .alertFirstButtonReturn { editor.restoreDefaults() }
    }
}

private struct ShortcutRow: View {
    @ObservedObject var editor: ShortcutsEditor
    let action: Action
    let focus: FocusState<ShortcutsEditor.Cell?>.Binding

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: action.title).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(0..<ShortcutsEditor.cellsPerRow, id: \.self) { slot in
                    KeyCell(editor: editor, cell: ShortcutsEditor.Cell(action: action, slot: slot), focus: focus)
                }
            }
            .help(Text(verbatim: editor.extraTriggers(of: action).map(\.label).joined(separator: ", ")))
            caption
        }
    }

    @ViewBuilder private var caption: some View {
        if editor.recording?.action == action {
            switch editor.refusal {
            case .system: ErrorLine(Text("macOS uses this shortcut.", tableName: "Settings"))
            case .needsModifier: ErrorLine(Text("Use a key with Command, Option or Control.", tableName: "Settings"))
            case nil:
                Text("Press a key or a mouse button", tableName: "Settings")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let moved = editor.moved, moved.action == action {
            Text("Was used by \(moved.from.title)", tableName: "Settings")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct KeyCell: View {
    private static let size = CGSize(width: 140, height: 24)
    private static let radius: CGFloat = 6
    private static let ring: CGFloat = 3

    @ObservedObject var editor: ShortcutsEditor
    let cell: ShortcutsEditor.Cell
    let focus: FocusState<ShortcutsEditor.Cell?>.Binding

    private var isRecording: Bool { editor.recording == cell }
    private var trigger: Trigger? { editor.trigger(in: cell) }

    var body: some View {
        Button { editor.pressed(cell, clicks: Self.mouseClicks) } label: { face }
            .buttonStyle(.plain)
            .focused(focus, equals: cell)
            .onHover { inside in
                if inside {
                    editor.hovered = cell
                } else if editor.hovered == cell {
                    editor.hovered = nil
                }
            }
            .accessibilityLabel(Text(verbatim: "\(cell.action.title), \(cell.slot + 1)"))
            .accessibilityValue(value)
            .accessibilityAction(named: Text("Add Shortcut", tableName: "Settings")) { editor.record(cell) }
            .accessibilityAction(named: Text("Remove Shortcut", tableName: "Settings")) { editor.remove(cell) }
            .contextMenu {
                if trigger == nil {
                    Button { editor.record(cell) } label: { Text("Add Shortcut", tableName: "Settings") }
                } else {
                    Button { editor.remove(cell) } label: { Text("Remove Shortcut", tableName: "Settings") }
                }
            }
    }

    private static var mouseClicks: Int? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp else { return nil }
        return event.clickCount
    }

    private var value: Text {
        if isRecording { return Text("Press a key or a mouse button", tableName: "Settings") }
        guard let trigger else { return Text("None", tableName: "Settings") }
        let extras = cell.slot == ShortcutsEditor.cellsPerRow - 1 ? editor.extraTriggers(of: cell.action) : []
        return Text(verbatim: ([trigger] + extras).map(\.spoken).joined(separator: ", "))
    }

    private var face: some View {
        Group {
            if isRecording {
                Color.clear
            } else if let trigger {
                Text(verbatim: trigger.label)
            } else {
                Text("None", tableName: "Settings").foregroundStyle(.tertiary)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: Self.radius).fill(Color(nsColor: .quinaryLabelColor)))
        .overlay(RoundedRectangle(cornerRadius: Self.radius).strokeBorder(Color(nsColor: .quaternaryLabelColor)))
        .overlay {
            if isRecording {
                RoundedRectangle(cornerRadius: Self.radius + Self.ring)
                    .strokeBorder(Color.accentColor.opacity(0.5), lineWidth: Self.ring)
                    .padding(-Self.ring)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct FilterField: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = String(localized: "Filter", table: "Settings")
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        @objc func changed(_ sender: NSSearchField) { text.wrappedValue = sender.stringValue }
    }
}
