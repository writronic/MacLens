import SwiftUI

struct InterfacePane: View {
    let defaults: UserDefaults

    static let sections: [OptionSection] = [
        OptionSection(rows: [
            .toggle(item: .showToolbar, ViewToolsOptions.showsToolbar, Text("Show Toolbar", tableName: "Settings")),
            .toggle(item: .showStatusBar, ViewToolsOptions.showsStatusBar, Text("Show Status Bar", tableName: "Settings")),
            .toggle(item: .showInterface, ViewToolsOptions.interfaceHidden, Text("Show the interface", tableName: "Settings"), inverted: true),
            .toggle(item: .edgeArrows, ViewToolsOptions.showsEdgeArrows, Text("Show arrows at the edges", tableName: "Settings")),
            .toggle(item: .hoverBar, ViewToolsOptions.showsHoverBar, Text("Show the hover bar", tableName: "Settings")),
            .toggle(item: .escLeavesFullScreen, ViewToolsOptions.escLeavesFullScreen, Text("Esc leaves full screen", tableName: "Settings")),
            .toggle(item: .showsOpenLastFileButton, WindowsOptions.showsOpenLastFileButton, Text("Show Open Last File in the Empty Window", tableName: "Windows"), enabledWhile: FileActionsOptions.keepsRecentFiles),
            .toggle(item: .showsPasteButton, WindowsOptions.showsPasteButton, Text("Show Paste in the Empty Window", tableName: "Windows")),
            .toggle(item: .showsSetDesktopPicture, DesktopPictureOptions.showsMenuItems, Text("Show Set Desktop Picture in the Tools Menu", tableName: "Settings")),
        ]),
    ]

    var body: some View { OptionForm(sections: Self.sections, defaults: defaults) }
}
