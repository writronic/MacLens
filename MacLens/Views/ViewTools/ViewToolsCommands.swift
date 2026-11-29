import Foundation
import SwiftUI

@MainActor
enum ViewTools {
    static let angles = [0, 90, 180, 270]

    static func resetZoomAndRotation(model: ViewerModel, zoom: ZoomModel) {
        zoom.zoomToFit()
        model.resetRotation()
    }

    static func toggleToolbar(in defaults: UserDefaults) {
        defaults.set(!ViewToolsOptions.showsToolbar.read(defaults), forKey: ViewToolsOptions.showsToolbar.key)
    }

    static func toggleStatusBar(in defaults: UserDefaults) {
        defaults.set(!ViewToolsOptions.showsStatusBar.read(defaults), forKey: ViewToolsOptions.showsStatusBar.key)
    }
}

struct ToolsItems: View {
    let model: ViewerModel?
    let zoom: ZoomModel?
    private let canTurn: Bool
    private let flipped: Bool
    private let degrees: Int
    private let edits: EditToolsItems
    private let inspector: InspectorToolsItems
    private let desktop: DesktopPictureMenuItems

    init(model: ViewerModel?, zoom: ZoomModel?, gallery: GalleryModel?, edit: EditModel?, actions: FileActionsModel?, find: FindModel?) {
        self.model = model
        self.zoom = zoom
        let sheetShows = gallery?.showsContactSheet == true
        canTurn = Self.canTurn(model, sheetShows: sheetShows)
        flipped = model?.orientation.flipped ?? false
        degrees = model?.orientation.degrees ?? 0
        edits = EditToolsItems(viewer: model, edit: edit, zoom: zoom, actions: actions, gallery: gallery, find: find)
        inspector = InspectorToolsItems(sheetShows: sheetShows)
        desktop = DesktopPictureMenuItems(model: model, edit: edit)
    }

    var body: some View {
        Button { model?.rotateLeft() } label: { Text("Rotate Left", tableName: "ViewTools") }
            .shortcut(.rotateLeft)
            .disabled(!canTurn)
        Button { model?.rotateRight() } label: { Text("Rotate Right", tableName: "ViewTools") }
            .shortcut(.rotateRight)
            .disabled(!canTurn)
        Toggle(isOn: Binding(get: { flipped }, set: { _ in model?.flip() })) {
            Text("Flip Horizontal", tableName: "ViewTools")
        }
        .shortcut(.flipHorizontal)
        .disabled(!canTurn)
        Button { model?.flipVertically() } label: { Text("Flip Vertical", tableName: "ViewTools") }
            .shortcut(.flipVertical)
            .disabled(!canTurn)
        Menu {
            Picker(selection: Binding(get: { degrees }, set: { model?.turn(to: $0) })) {
                ForEach(ViewTools.angles, id: \.self) { angle in
                    Text(Measurement(value: Double(angle), unit: UnitAngle.degrees), format: .measurement(width: .narrow, usage: .asProvided))
                }
            } label: {
                Text("Rotation", tableName: "ViewTools")
            }
            .pickerStyle(.inline)
        } label: {
            Text("Rotation", tableName: "ViewTools")
        }
        .disabled(!canTurn)
        Divider()
        Button { reset() } label: { Text("Reset Zoom and Rotation", tableName: "ViewTools") }
            .shortcut(.resetZoomAndRotation)
            .disabled(!canTurn)
        edits
        BatchMenuItems(model: model)
        inspector
        desktop
    }

    static func canTurn(_ model: ViewerModel?, sheetShows: Bool) -> Bool {
        model?.hasPicture == true && model?.isCropping != true && !sheetShows
    }

    private func reset() {
        guard let model, let zoom else { return }
        ViewTools.resetZoomAndRotation(model: model, zoom: zoom)
    }
}

struct BackgroundItems: View {
    @AppStorage(ViewToolsOptions.background.key) private var background = ViewToolsOptions.background.fallback
    @AppStorage(ViewToolsOptions.backgroundFillsPictureOnly.key) private var fillsPictureOnly = ViewToolsOptions.backgroundFillsPictureOnly.fallback

    var body: some View {
        Menu {
            Picker(selection: $background) {
                ForEach(PictureBackground.allCases, id: \.self) { $0.name.tag($0) }
            } label: {
                Text("Background", tableName: "ViewTools")
            }
            .pickerStyle(.inline)
        } label: {
            Text("Background", tableName: "ViewTools")
        }
        Button { PictureBackground.advance(in: .standard) } label: { Text("Next Background", tableName: "ViewTools") }
            .shortcut(.nextBackground)
        Toggle(isOn: $fillsPictureOnly) { Text("Fill Picture Area Only", tableName: "ViewTools") }
    }
}

struct InterfaceItem: View {
    @AppStorage(ViewToolsOptions.interfaceHidden.key) private var hidden = ViewToolsOptions.interfaceHidden.fallback

    var body: some View {
        Button { hidden.toggle() } label: {
            hidden ? Text("Show Interface", tableName: "ViewTools") : Text("Hide Interface", tableName: "ViewTools")
        }
        .shortcut(.hideInterface)
    }
}

struct ViewToolsCommands: Commands {
    @FocusedObject private var menu: ViewerMenu?
    @FocusedObject private var zoomMenu: ZoomMenu?
    @FocusedObject private var gallery: GalleryModel?
    @FocusedObject private var edit: EditModel?
    @FocusedObject private var fileMenu: FileMenu?
    @FocusedObject private var find: FindModel?

    private var model: ViewerModel? { menu?.model }

    var body: some Commands {
        let _ = SubmenuParent.rotation.enable(ToolsItems.canTurn(model, sheetShows: gallery?.showsContactSheet == true))
        let _ = SubmenuParent.wallpaperOptions.enable(DesktopPictureMenuItems.ready(model, edit))
        let _ = RatingParent.shared.sheet(shows: gallery?.showsContactSheet == true)
        CommandMenu(Text("Tools", tableName: "ViewTools")) {
            ToolsItems(model: model, zoom: zoomMenu?.zoom, gallery: gallery, edit: edit, actions: fileMenu?.actions, find: find)
        }
        CommandGroup(after: .toolbar) {
            BackgroundItems()
            InterfaceItem()
        }
    }
}

struct BarCommands: Commands {
    @FocusedObject private var menu: ViewerMenu?
    @FocusedObject private var customizer: BarCustomizer?

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button { if let defaults = menu?.model?.defaults { ViewTools.toggleToolbar(in: defaults) } } label: {
                menu?.state.showsToolbar == false ? Text("Show Toolbar", tableName: "ViewTools") : Text("Hide Toolbar", tableName: "ViewTools")
            }
            .keyboardShortcut("t", modifiers: [.option, .command])
            .disabled(menu?.model == nil)
            Button { if let defaults = menu?.model?.defaults { ViewTools.toggleStatusBar(in: defaults) } } label: {
                menu?.state.showsStatusBar == false ? Text("Show Status Bar", tableName: "ViewTools") : Text("Hide Status Bar", tableName: "ViewTools")
            }
            .shortcut(.toggleStatusBar)
            .disabled(menu?.model == nil)
            Button { customizer?.open() } label: { Text("Customize Toolbar…", tableName: "ViewTools") }
                .disabled(customizer == nil)
        }
    }
}
