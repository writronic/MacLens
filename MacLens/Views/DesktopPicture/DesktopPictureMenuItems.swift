import AppKit
import Foundation
import SwiftUI

struct DesktopPictureMenuItems: View {
    let model: ViewerModel?
    let edit: EditModel?
    private let desktop: DesktopPicture
    private let ready: Bool
    @AppStorage private var shows: Bool
    @AppStorage private var style: DesktopPictureOptions.Style

    init(model: ViewerModel?, edit: EditModel?, desktop: DesktopPicture = DesktopPicture(), defaults: UserDefaults = .standard) {
        self.model = model
        self.edit = edit
        self.desktop = desktop
        _shows = AppStorage(wrappedValue: DesktopPictureOptions.showsMenuItems.fallback, DesktopPictureOptions.showsMenuItems.key, store: defaults)
        _style = AppStorage(wrappedValue: DesktopPictureOptions.option.fallback, DesktopPictureOptions.option.key, store: defaults)
        ready = Self.ready(model, edit)
    }

    static func ready(_ model: ViewerModel?, _ edit: EditModel?) -> Bool {
        model?.hasPicture == true && edit?.contactSheetShows == false
    }

    var body: some View {
        if shows {
            Divider()
            Button { set(allDisplays: false) } label: { Text("Set Desktop Picture", tableName: "DesktopPicture") }
                .disabled(!ready)
            Button { set(allDisplays: true) } label: { Text("Set Desktop Picture for All Displays", tableName: "DesktopPicture") }
                .disabled(!ready)
            Menu {
                Picker(selection: $style) {
                    ForEach(DesktopPictureOptions.Style.allCases, id: \.self) { $0.name.tag($0) }
                } label: {
                    Text("Wallpaper Options", tableName: "DesktopPicture")
                }
                .pickerStyle(.inline)
            } label: {
                Text("Wallpaper Options", tableName: "DesktopPicture")
            }
            .disabled(!ready)
        }
    }

    private func set(allDisplays: Bool) {
        guard let model, let edit, model.hasPicture, let url = model.current else { return }
        let screens = allDisplays ? desktop.screens() : [edit.window?.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main].compactMap { $0 }
        let picture = edit.turnedEdit()
        let style = style
        let desktop = desktop
        let temporary = model.inArchive || model.isUntitled
        let page = model.page
        model.settingDesktop?.cancel()
        model.settingDesktop = Task {
            await desktop.set(
                url, edit: picture, style: style, on: screens, editor: edit.editor, loader: model.cache, temporary: temporary, page: page
            )
        }
    }
}

extension DesktopPictureOptions.Style {
    var name: Text {
        switch self {
        case .fill: Text("Fill Screen", tableName: "DesktopPicture")
        case .fit: Text("Fit to Screen", tableName: "DesktopPicture")
        case .stretch: Text("Stretch to Fill Screen", tableName: "DesktopPicture")
        case .center: Text("Center", tableName: "DesktopPicture")
        case .tile: Text("Tile", tableName: "DesktopPicture")
        }
    }
}
