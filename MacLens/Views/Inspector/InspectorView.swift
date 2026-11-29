import MacLensInterface
import SwiftUI

nonisolated enum InspectorLayout {
    static let wideAbove: CGFloat = 600
    static let inset: CGFloat = 16
    static let columnGap: CGFloat = 24

    static func columns(for width: CGFloat) -> Int { width > wideAbove ? 2 : 1 }
}

struct InspectorView: View {
    @ObservedObject var model: InspectorModel

    var body: some View {
        switch model.content {
        case .none:
            Text("No document", tableName: "Inspector")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .facts:
            sections(model, noting: false)
        case .loading, .failed:
            if let kept = model.kept {
                sections(kept, noting: model.content.isFailed)
            } else if case .failed(_, let reason) = model.content {
                Text(reason)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(InspectorLayout.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PlaceholderRows()
            }
        }
    }

    private func sections(_ shown: InspectorModel, noting: Bool) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if noting {
                        Text("Can’t read the information.", tableName: "Inspector")
                            .font(.subheadline)
                    }
                    columns(shown, InspectorLayout.columns(for: proxy.size.width))
                    Divider()
                    RemoveMetadataButton(model: shown)
                        .inspectorEditable(shown.canWrite(.removeAll))
                }
                .padding(EdgeInsets(top: 8, leading: InspectorLayout.inset, bottom: InspectorLayout.inset, trailing: InspectorLayout.inset))
                .controlSize(.small)
                .disabled(shown !== model)
            }
        }
    }

    @ViewBuilder
    private func columns(_ model: InspectorModel, _ count: Int) -> some View {
        if count == 1 {
            VStack(alignment: .leading, spacing: 12) {
                left(model)
                TagsSection(model: model)
                right(model)
            }
        } else {
            HStack(alignment: .top, spacing: InspectorLayout.columnGap) {
                VStack(alignment: .leading, spacing: 12) { left(model) }
                VStack(alignment: .leading, spacing: 12) {
                    right(model)
                    TagsSection(model: model)
                }
            }
        }
    }

    @ViewBuilder
    private func left(_ model: InspectorModel) -> some View {
        GeneralSection(model: model)
        RatingSection(model: model)
        DetailsSection(model: model)
    }

    @ViewBuilder
    private func right(_ model: InspectorModel) -> some View {
        CameraSection(model: model)
        LocationSection(model: model)
    }
}

private struct PlaceholderRows: View {
    private static let blocks: [(header: Int, rows: [(label: Int, value: Int)])] = [
        (7, [(9, 14), (13, 8), (5, 24), (9, 6), (10, 12)]),
        (6, [(6, 12)]),
        (7, [(5, 20), (8, 16), (7, 12), (9, 18), (8, 10)]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.blocks.indices, id: \.self) { block in
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.bar(Self.blocks[block].header)).font(.headline)
                    ForEach(Self.blocks[block].rows.indices, id: \.self) { row in
                        let sizes = Self.blocks[block].rows[row]
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(Self.bar(sizes.label)).frame(width: 112, alignment: .trailing)
                            Text(Self.bar(sizes.value)).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 8, leading: InspectorLayout.inset, bottom: InspectorLayout.inset, trailing: InspectorLayout.inset))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }

    private static func bar(_ length: Int) -> String { String(repeating: "x", count: length) }
}
