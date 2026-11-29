import SwiftUI

struct WheelActionRow: View {
    @ObservedObject var editor: ShortcutsEditor

    var body: some View {
        Picker(selection: Binding(get: { editor.wheelChoice }, set: { if let choice = $0 { editor.pick(choice) } })) {
            Text("Next and Previous Image", tableName: "Settings").tag(ShortcutsEditor.WheelChoice?.some(.nextAndPrevious))
            Text("Zoom", tableName: "Settings").tag(ShortcutsEditor.WheelChoice?.some(.zoom))
            Text("Scroll", tableName: "Settings").tag(ShortcutsEditor.WheelChoice?.some(.scroll))
        } label: {
            Text("Scroll wheel", tableName: "Settings")
        }
    }
}
