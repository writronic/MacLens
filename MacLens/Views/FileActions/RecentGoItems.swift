import SwiftUI

struct RecentGoItems: View {
    @FocusedObject private var menu: FileMenu?

    var body: some View {
        Divider()
        if let actions = menu?.actions {
            Walk(actions: actions, recents: actions.recents)
        } else {
            Button {} label: { Text("Next Recent File", tableName: "FileActions") }
                .disabled(true)
            Button {} label: { Text("Previous Recent File", tableName: "FileActions") }
                .disabled(true)
        }
    }

    struct Walk: View {
        @ObservedObject var actions: FileActionsModel
        @ObservedObject var recents: RecentsModel

        var body: some View {
            Button { actions.walkRecent(forward: true) } label: { Text("Next Recent File", tableName: "FileActions") }
                .disabled(recents.walkTarget(from: actions.viewer.documentURL, forward: true) == nil)
            Button { actions.walkRecent(forward: false) } label: { Text("Previous Recent File", tableName: "FileActions") }
                .disabled(recents.walkTarget(from: actions.viewer.documentURL, forward: false) == nil)
        }
    }
}
