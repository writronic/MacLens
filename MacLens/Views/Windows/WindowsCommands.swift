import SwiftUI

struct WindowsCommands: Commands {
    let windows: ViewerWindows
    @FocusedObject private var menu: ViewerMenu?
    @AppStorage(WindowsOptions.floatsOnTop.key) private var floats = WindowsOptions.floatsOnTop.fallback

    private var model: ViewerModel? { menu?.model }

    var body: some Commands {
        CommandGroup(before: .newItem) {
            Button { windows.newWindow() } label: { Text("New Window", tableName: "Windows") }
                .shortcut(.newWindow)
            Button { windows.newTab() } label: { Text("New Tab", tableName: "Windows") }
                .shortcut(.newTab)
        }
        CommandGroup(before: .saveItem) {
            if !Availability.systemClosesTabGroups {
                Button { windows.closeKeyWindow() } label: { Text("Close Window", tableName: "Windows") }
                    .shortcut(.closeWindow)
                    .disabled(model == nil)
            }
        }
        CommandGroup(after: .toolbar) {
            Toggle(isOn: $floats) { Text("Float on Top", tableName: "Windows") }
                .shortcut(.floatOnTop)
            Toggle(isOn: Binding(get: { model?.windows.sideBySide == true }, set: { _ in model?.toggleSideBySide() })) { Text("Side by Side", tableName: "Windows") }
                .shortcut(.sideBySide)
                .disabled(model == nil || model?.isCropping == true)
        }
        CommandGroup(after: .windowSize) {
            Button { windows.fitKeyWindow() } label: { Text("Fit Window to Picture", tableName: "Windows") }
                .shortcut(.fitWindowToPicture)
                .disabled(model?.hasPicture != true)
            if !Availability.systemCentersWindows {
                Button { windows.centerKeyWindow() } label: { Text("Center", tableName: "Windows") }
                    .shortcut(.centerWindow)
                    .disabled(model == nil)
            }
        }
    }
}
