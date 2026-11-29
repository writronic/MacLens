import SwiftUI

struct ArchiveMenuItems: View {
    let enabled: Bool
    let steps: ArchiveSteps?

    var body: some View {
        Divider()
        Button { steps?.step(forward: true) } label: { Text("Next Archive", tableName: "Archives") }
            .shortcut(.nextArchive)
            .disabled(!enabled)
        Button { steps?.step(forward: false) } label: { Text("Previous Archive", tableName: "Archives") }
            .shortcut(.previousArchive)
            .disabled(!enabled)
    }
}
