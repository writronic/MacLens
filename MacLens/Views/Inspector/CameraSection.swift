import SwiftUI

struct CameraSection: View {
    @ObservedObject var model: InspectorModel

    var body: some View {
        if let url = model.content.url, !model.camera.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Camera", tableName: "Inspector").font(.headline)
                ForEach(model.camera) { CameraRowView(row: $0, url: url, model: model) }
            }
            .id(url)
        }
    }
}

struct CameraRowView: View {
    let row: CameraRow
    let url: URL
    let model: InspectorModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.title)
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .trailing)
                .accessibilityHidden(true)
            control.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var control: some View {
        switch row.control {
        case .plain:
            Text(row.words)
                .textSelection(.enabled)
                .accessibilityLabel(row.label)
                .accessibilityValue(row.words)
        case .text, .number:
            InspectorField(label: row.label, shown: row.draft, commits: model.commitsTyping) { [row, url, model] in model.commit($0, of: row, in: url) }
                .help(row.words)
                .disabled(!model.canWrite([]))
        case .table(let choices):
            Picker(row.label, selection: Binding(get: { row.code ?? 0 }, set: { model.choose($0, for: row, in: url) })) {
                ForEach(choices, id: \.code) { Text($0.title).tag($0.code) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .disabled(!model.canWrite([]))
            .accessibilityLabel(row.label)
        }
    }
}
