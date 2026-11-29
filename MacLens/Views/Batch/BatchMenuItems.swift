import SwiftUI

struct BatchMenuItems: View {
    let model: ViewerModel?

    var body: some View {
        Divider()
        Button { MacLensApp.batch.show(prefill: Self.picture(in: model)) } label: { Text("Batch Resize…", tableName: "Batch") }
    }

    static func picture(in model: ViewerModel?) -> URL? {
        guard let model, model.hasPicture, !model.inArchive, !model.isUntitled, model.files.indices.contains(model.index) else { return nil }
        return model.files[model.index]
    }
}
