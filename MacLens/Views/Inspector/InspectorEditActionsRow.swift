import SwiftUI

struct InspectorEditActionsRow: View {
    @ObservedObject var edit: EditModel
    @ObservedObject private var viewer: ViewerModel
    let actions: FileActionsModel?

    init(edit: EditModel, actions: FileActionsModel?) {
        self.edit = edit
        self.actions = actions
        viewer = edit.viewer
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Color.clear.frame(width: 112, height: 1)
            TagFlowLayout(spacing: 8, stretchesLast: false) {
                Button { edit.adjustSize() } label: { Text("Adjust Size…", tableName: "Edit") }
                    .disabled(!edit.canStartAdjustSize)
                Button { edit.export() } label: { Text("Export…", tableName: "Edit") }
                    .disabled(!edit.canExport)
                Button { if let actions { edit.optimize(actions) } } label: { Text("Optimize", tableName: "Edit") }
                    .disabled(actions == nil || !edit.canOptimize)
                    .help(Text("Optimize works with PNG, GIF and JPEG images.", tableName: "Edit"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 4)
    }
}
