import Foundation
import SwiftUI

struct ResetRow: View {
    let defaults: UserDefaults
    let reopen: @MainActor () throws -> Void
    @State private var confirming = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("All settings and keyboard shortcuts return to their defaults. You can’t undo this action.", tableName: "Settings")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(role: .destructive) { confirming = true } label: { Text("Reset Settings…", tableName: "Settings") }
            }
            if failed {
                ErrorLine(Text("MacLens could not reset. Try again.", tableName: "Settings"))
            }
        }
        .alert(Text("Reset all settings?", tableName: "Settings"), isPresented: $confirming) {
            Button(role: .destructive) { run() } label: { Text("Reset", tableName: "Settings") }
            Button(role: .cancel) {} label: { Text("Cancel", tableName: "Settings") }
        } message: {
            Text("All settings and keyboard shortcuts return to their defaults. You can’t undo this action.", tableName: "Settings")
        }
    }

    private func run() {
        failed = Relaunch.failed {
            try Relaunch.reset(defaults: defaults, domain: Bundle.main.bundleIdentifier ?? "com.writronic.maclens", relaunch: reopen)
        }
    }
}
