import AppKit
import SwiftUI

struct EditCommands: Commands {
    @FocusedObject private var edit: EditModel?

    var body: some Commands {
        CommandGroup(after: .saveItem) {
            if let edit {
                SaveItems(edit: edit)
            } else {
                SaveItems.items(nil)
            }
        }
    }
}

struct SaveItems: View {
    @ObservedObject var edit: EditModel

    var body: some View { Self.items(edit) }

    @ViewBuilder static func items(_ edit: EditModel?) -> some View {
        Button { edit?.save() } label: { Text("Save", tableName: "Edit") }
            .shortcut(.save)
            .disabled(edit?.canSave != true && edit?.copiesOnSave != true)
        Button { edit?.saveAs() } label: { Text("Save As…", tableName: "Edit") }
            .shortcut(.saveAs)
            .disabled(edit?.canSaveAs != true || edit?.contactSheetShows == true)
        Button { edit?.export() } label: { Text("Export…", tableName: "Edit") }
            .shortcut(.export)
            .disabled(edit?.canExport != true)
        Button { edit?.revert() } label: { Text("Revert to Saved", tableName: "Edit") }
            .disabled(edit?.canRevert != true || edit?.isCropping == true)
    }
}

struct EditToolsItems: View {
    private let crop: CropItem
    private let adjustColor: AdjustColorItem
    private let adjustSize: AdjustSizeItem
    private let sampleColor: SampleColorItem
    private let optimize: OptimizeItem

    init(viewer: ViewerModel?, edit: EditModel?, zoom: ZoomModel?, actions: FileActionsModel?, gallery: GalleryModel?, find: FindModel?) {
        crop = CropItem(edit: edit, viewer: viewer)
        adjustColor = AdjustColorItem(edit: edit, viewer: viewer, focus: edit.map { AdjustColorFocus(edit: $0, zoom: zoom, actions: actions, gallery: gallery, find: find) })
        adjustSize = AdjustSizeItem(edit: edit, viewer: viewer)
        sampleColor = SampleColorItem(model: viewer)
        optimize = OptimizeItem(edit: edit, actions: actions, viewer: viewer)
    }

    var body: some View {
        Divider()
        crop
        adjustColor
        adjustSize
        sampleColor
        optimize
    }
}

struct CropItem: View {
    let edit: EditModel?
    private let enabled: Bool

    init(edit: EditModel?, viewer: ViewerModel?) {
        self.edit = edit
        enabled = viewer != nil && edit?.canCrop == true
    }

    var body: some View {
        Button { toggle() } label: { Text("Crop", tableName: "Edit") }
            .shortcut(.crop)
            .disabled(!enabled)
    }

    private func toggle() {
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        edit?.toggleCrop()
    }
}
