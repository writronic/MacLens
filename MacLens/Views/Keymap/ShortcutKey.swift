import Combine
import SwiftUI

struct ShortcutKey: ViewModifier {
    let action: Action
    @ObservedObject private var keymaps = StoredKeymap.shared

    init(_ action: Action) { self.action = action }

    func body(content: Content) -> some View {
        content.keyboardShortcut(keymaps.keymap.menuKey(action))
    }
}

extension View {
    func shortcut(_ action: Action) -> some View {
        modifier(ShortcutKey(action))
    }
}
