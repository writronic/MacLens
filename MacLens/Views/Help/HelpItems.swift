import AppKit
import SwiftUI

struct HelpItems: View {
    static let page = URL(string: "https://github.com/writronic/MacLens")!

    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    let showShortcuts: () -> Void

    var body: some View {
        Button { open(Self.page) } label: { Text("MacLens Help", tableName: "Settings") }
        Button(action: showShortcuts) { Text("Keyboard Shortcuts", tableName: "Settings") }
    }
}
