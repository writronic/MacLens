import SwiftUI

struct PrintCommands: Commands {
    let printing: Printing
    @FocusedObject private var menu: ViewerMenu?
    @FocusedObject private var edit: EditModel?

    private var viewer: ViewerModel? { menu?.model }

    var body: some Commands {
        CommandGroup(replacing: .printItem) {
            Button {
                if let viewer, let edit { printing.printPicture(viewer: viewer, edit: edit) }
            } label: {
                Text("Print…", tableName: "Print")
            }
            .shortcut(.printPicture)
            .disabled(!ready)
        }
        CommandGroup(after: .importExport) {
            Button {
                if let viewer, let edit { printing.exportPDF(viewer: viewer, edit: edit) }
            } label: {
                Text("Export as PDF…", tableName: "Print")
            }
            .disabled(!ready)
        }
    }

    private var ready: Bool { Printing.canPrint(viewer) && edit?.contactSheetShows == false }
}
