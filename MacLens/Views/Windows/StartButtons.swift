import SwiftUI

struct StartButtons: View {
    let model: ViewerModel
    let actions: FileActionsModel
    @ObservedObject var keymaps: StoredKeymap
    @AppStorage(WindowsOptions.showsOpenLastFileButton.key) private var showsOpenLastFile = WindowsOptions.showsOpenLastFileButton.fallback
    @AppStorage(WindowsOptions.showsPasteButton.key) private var showsPaste = WindowsOptions.showsPasteButton.fallback
    @AppStorage(FileActionsOptions.keepsRecentFiles.key) private var keepsRecentFiles = FileActionsOptions.keepsRecentFiles.fallback

    init(model: ViewerModel, actions: FileActionsModel, keymaps: StoredKeymap) {
        self.model = model
        self.actions = actions
        self.keymaps = keymaps
    }

    var body: some View {
        let openLast = showsOpenLastFile && keepsRecentFiles
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button("Open…") { model.choose() }
                    .keyboardShortcut(.defaultAction)
                if let trigger = keymaps.keymap.menuTrigger(.open) {
                    ShortcutHint(trigger: trigger)
                }
            }
            if openLast || showsPaste {
                OptionalStartButtons(actions: actions, openLast: openLast, paste: showsPaste)
            }
        }
    }
}

private struct OptionalStartButtons: View {
    @StateObject private var start: StartActions
    let openLast: Bool
    let paste: Bool

    init(actions: FileActionsModel, openLast: Bool, paste: Bool) {
        _start = StateObject(wrappedValue: StartActions(actions: actions))
        self.openLast = openLast
        self.paste = paste
    }

    var body: some View {
        HStack(spacing: 12) {
            if openLast {
                Button { start.openLast() } label: { Text("Open Last File", tableName: "Windows") }
                    .disabled(start.lastFile == nil)
            }
            if paste {
                Button { start.paste() } label: { Text("Paste", tableName: "FileActions") }
                    .disabled(!start.canPaste)
            }
        }
        .onAppear { start.refresh() }
    }
}

private struct ShortcutHint: View {
    let trigger: Trigger

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("or", tableName: "Windows")
            Text(verbatim: trigger.label)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary, lineWidth: 1))
                .accessibilityLabel(trigger.spoken)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}
