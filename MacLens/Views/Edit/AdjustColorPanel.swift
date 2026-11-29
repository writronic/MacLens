import AppKit
import MacLensInterface
import SwiftUI

enum AdjustColumns {
    static let label = min(132, widest((AdjustSection.light.sliders + AdjustSection.color.sliders + AdjustSection.effects.sliders).map(\.title)))
    static let low = widest(AdjustSection.balance.sliders.compactMap(\.ends?.low))
    static let high = widest(AdjustSection.balance.sliders.compactMap(\.ends?.high))

    private static func widest(_ words: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 11)
        return ceil(words.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0)
    }
}

struct AdjustColorRoot: View {
    let model: AdjustColorModel
    let focus: AdjustColorFocus?

    var body: some View {
        if let focus {
            AdjustColorPanel(model: model, edit: focus.edit, viewer: focus.edit.viewer)
                .focusedSceneObject(focus.edit)
                .focusedSceneObject(focus.edit.viewer.menu)
                .focusedSceneObject(focus.zoom?.menu)
                .focusedSceneObject(focus.actions?.menu)
                .focusedSceneObject(focus.gallery)
                .focusedSceneObject(focus.find)
        } else {
            AdjustColorContent(model: model).disabled(true)
        }
    }
}

struct AdjustColorPanel: View {
    let model: AdjustColorModel
    @ObservedObject var edit: EditModel
    @ObservedObject var viewer: ViewerModel

    var body: some View {
        AdjustColorContent(model: model).disabled(!edit.canEditPicture)
    }
}

struct AdjustColorContent: View {
    @ObservedObject var model: AdjustColorModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section(.light)
                Divider()
                section(.color)
                Divider()
                effects
                Divider()
                balance
                Divider()
                filters
                Divider()
                footer
            }
        }
        .frame(width: 320)
    }

    private func section(_ section: AdjustSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(section)
            rows(section.sliders)
        }
        .padding(.bottom, 8)
    }

    private var effects: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(.effects)
            rows(AdjustSection.effects.sliders)
            VStack(alignment: .leading, spacing: 0) {
                toggle(\.blackAndWhite, Text("Black & White", tableName: "Edit"))
                toggle(\.negative, Text("Negative", tableName: "Edit"))
                toggle(\.oldMovie, Text("Old Movie", tableName: "Edit"))
            }
            .padding(.top, 4)
        }
        .padding(.bottom, 8)
    }

    private var balance: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(.balance)
            ForEach(AdjustSection.zones, id: \.title) { zone in
                Text(zone.title)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(height: 20)
                    .padding(.horizontal, 16)
                rows(zone.sliders)
            }
        }
        .padding(.bottom, 8)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdjustHeader(title: AdjustSection.filters.title, moved: model.canClearFilter) { model.clearFilter() }
            Picker(selection: Binding(get: { model.filter }, set: { if let filter = $0 { model.choose(filter) } })) {
                ForEach(AdjustFilter.allCases) { Text($0.title).tag(Optional($0)) }
            } label: {
                Text(AdjustSection.filters.title)
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button { model.resetAll() } label: { Text("Reset All", tableName: "Edit") }
                .disabled(model.adjustments == Adjustments())
        }
        .padding(.top, 12)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func header(_ section: AdjustSection) -> some View {
        AdjustHeader(title: section.title, moved: model.isMoved(section)) { model.reset(section) }
    }

    private func rows(_ sliders: [AdjustSlider]) -> some View {
        ForEach(sliders) { slider in
            AdjustSliderRow(model: model, slider: slider, value: model.value(of: slider))
        }
    }

    private func toggle(_ field: WritableKeyPath<Adjustments, Bool>, _ title: Text) -> some View {
        Toggle(isOn: Binding(get: { model.adjustments[keyPath: field] }, set: { model.set(field, to: $0) })) {
            title.font(.system(size: 11))
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, 3)
        .padding(.horizontal, 16)
    }
}

struct AdjustHeader: View {
    let title: String
    let moved: Bool
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            AdjustReset(title: title, moved: moved, reset: reset)
        }
        .frame(height: 32)
        .padding(.horizontal, 16)
    }
}

struct AdjustReset: View {
    let title: String
    let moved: Bool
    let reset: () -> Void

    var body: some View {
        Button(String(localized: "Reset \(title)", table: "Edit"), systemImage: "arrow.counterclockwise") { reset() }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(moved ? HierarchicalShapeStyle.secondary : .quaternary)
            .frame(width: 14, height: 14)
            .disabled(!moved)
    }
}

struct AdjustSliderRow: View {
    let model: AdjustColorModel
    let slider: AdjustSlider
    let value: Double

    var body: some View {
        HStack(spacing: 0) {
            if let ends = slider.ends {
                word(ends.low, width: AdjustColumns.low).padding(.trailing, 8)
                control
                word(ends.high, width: AdjustColumns.high).padding(.leading, 8)
            } else {
                word(slider.title, width: AdjustColumns.label).padding(.trailing, 8)
                control
                Text(slider.text(value))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .frame(width: 32, alignment: .trailing)
                    .accessibilityHidden(true)
                    .padding(.leading, 8)
            }
            AdjustReset(title: slider.title, moved: value != slider.neutral) { model.reset(slider) }
                .padding(.leading, 6)
        }
        .frame(height: 24)
        .padding(.horizontal, 16)
    }

    private var control: some View {
        Availability.slider(
            value: Binding(get: { value }, set: { model.set(slider, to: $0) }), in: slider.range, neutral: slider.neutral,
            label: Text(slider.title), onEditingChanged: { model.setEditing($0) }
        )
        .labelsHidden()
        .accessibilityValue(slider.text(value))
    }

    private func word(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 11))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: width, alignment: .leading)
            .help(text)
            .accessibilityHidden(true)
    }
}
