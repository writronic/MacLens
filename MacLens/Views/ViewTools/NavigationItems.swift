import SwiftUI

struct NavigationItems: View {
    let model: ViewerModel?
    let steps: ArchiveSteps?
    private let canStep: Bool
    private let canStepFolder: Bool
    private let canStepArchive: Bool

    init(model: ViewerModel?, steps: ArchiveSteps?) {
        self.model = model
        self.steps = steps.flatMap { $0.model === model ? $0 : nil }
        canStep = model?.canJump == true && model?.isCropping != true
        canStepFolder = model?.canStep == true && model?.isCropping != true
        canStepArchive = model?.canStepArchive == true && self.steps != nil
    }

    var body: some View {
        Button { model?.previous() } label: { Text("Previous Item", tableName: "ViewTools") }
            .disabled(!canStep)
        Button { model?.next() } label: { Text("Next Item", tableName: "ViewTools") }
            .disabled(!canStep)
        Divider()
        Button { model?.first() } label: { Text("First Item", tableName: "ViewTools") }
            .shortcut(.first)
            .disabled(!canStep)
        Button { model?.last() } label: { Text("Last Item", tableName: "ViewTools") }
            .shortcut(.last)
            .disabled(!canStep)
        Divider()
        Button { model?.next10() } label: { Text("Next 10 Items", tableName: "Folders") }
            .shortcut(.next10)
            .disabled(!canStep)
        Button { model?.previous10() } label: { Text("Previous 10 Items", tableName: "Folders") }
            .shortcut(.previous10)
            .disabled(!canStep)
        Button { model?.jump(by: 100) } label: { Text("Next 100 Items", tableName: "Folders") }
            .disabled(!canStep)
        Button { model?.jump(by: -100) } label: { Text("Previous 100 Items", tableName: "Folders") }
            .disabled(!canStep)
        Divider()
        Button { model?.nextFolder() } label: { Text("Next Folder", tableName: "Folders") }
            .shortcut(.nextFolder)
            .disabled(!canStepFolder)
        Button { model?.previousFolder() } label: { Text("Previous Folder", tableName: "Folders") }
            .shortcut(.previousFolder)
            .disabled(!canStepFolder)
        ArchiveMenuItems(enabled: canStepArchive, steps: steps)
    }
}
