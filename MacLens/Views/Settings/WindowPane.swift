import SwiftUI

struct WindowPane: View {
    let defaults: UserDefaults

    static let sections: [OptionSection] = [
        OptionSection(rows: [
            .toggle(item: .fitsWindow, WindowsOptions.fitsWindow, Text("Fit the window to each image", tableName: "Settings")),
            .slider(item: .windowMargin, WindowsOptions.windowMargin, Text("Screen margin", tableName: "Settings"), in: 0...100, step: 1, format: SliderFormat.whole, enabledWhile: WindowsOptions.fitsWindow),
            .toggle(item: .keepsWindowCentered, WindowsOptions.keepsWindowCentered, Text("Keep the window centered", tableName: "Settings"), enabledWhile: WindowsOptions.fitsWindow),
        ]),
        OptionSection(rows: [
            .toggle(item: .floatsOnTop, WindowsOptions.floatsOnTop, Text("Float on Top", tableName: "Settings")),
            .toggle(item: .showsFullPath, WindowsOptions.showsFullPath, Text("Show the full path in the title", tableName: "Settings")),
        ]),
    ]

    var body: some View { OptionForm(sections: Self.sections, defaults: defaults) }
}
