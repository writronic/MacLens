import AppKit
import SwiftUI

struct DefaultViewerPane: View {
    @ObservedObject var model: DefaultViewerModel

    var body: some View {
        Form {
            ForEach(model.rows) { row in
                Section {
                    HStack {
                        icon(row.opens)
                        opens(row.opens)
                        Spacer()
                        Toggle(isOn: Binding(get: { row.isOn }, set: { on in Task { await model.turn(row.group, on: on) } })) {
                            Text("Open with MacLens", tableName: "Settings")
                        }
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(model.isWorking)
                    }
                    .settingsAnchor(item(row.group))
                    if let line = model.failures[row.group] {
                        ErrorLine(Text(line))
                    }
                } header: {
                    title(row.group)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refresh() }
    }

    private func item(_ group: DefaultViewerModel.Group) -> SettingsItem {
        switch group {
        case .common: SettingsItem.commonImages
        case .raw: SettingsItem.cameraRAW
        case .other: SettingsItem.otherImages
        case .archives: SettingsItem.archives
        }
    }

    private func title(_ group: DefaultViewerModel.Group) -> Text {
        switch group {
        case .common: Text("Common Images", tableName: "Settings")
        case .raw: Text("Camera RAW", tableName: "Settings")
        case .other: Text("Other Images", tableName: "Settings")
        case .archives: Text("Archives", tableName: "Settings")
        }
    }

    @ViewBuilder private func opens(_ opens: DefaultViewerModel.Opens) -> some View {
        switch opens {
        case .app(let url): Text("Opens with \(DefaultViewerModel.name(of: url))", tableName: "Settings")
        case .several: Text("Several Apps", tableName: "Settings")
        case .none: Text("None", tableName: "Settings")
        }
    }

    @ViewBuilder private func icon(_ opens: DefaultViewerModel.Opens) -> some View {
        switch opens {
        case .app(let url):
            Image(nsImage: model.icon(of: url)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
        default:
            Image(systemName: "app.dashed").resizable().scaledToFit().frame(width: 24, height: 24).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}
