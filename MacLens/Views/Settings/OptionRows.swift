import Foundation
import SwiftUI

struct ToggleRow {
    let option: Option<Bool>
    let label: Text
    var inverted = false
    var item: SettingsItem?
    var enabledWhile: Option<Bool>?

    func shown(_ defaults: UserDefaults) -> Bool { option.read(defaults) != inverted }

    func write(_ on: Bool, to defaults: UserDefaults) {
        defaults.removeObject(forKey: option.key)
        defaults.set(on != inverted, forKey: option.key)
    }
}

struct SliderRow {
    let option: Option<Double>
    let label: Text
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    var item: SettingsItem?
    var enabledWhile: Option<Bool>?

    func shown(_ defaults: UserDefaults) -> Double { option.read(defaults) }

    func write(_ value: Double, to defaults: UserDefaults) {
        defaults.set(min(max(value, range.lowerBound), range.upperBound), forKey: option.key)
    }
}

struct ChoiceRow {
    struct Item {
        let raw: String
        let name: Text
    }

    var item: SettingsItem?
    let key: String
    let fallback: String
    let label: Text
    let items: [Item]
    private let accepts: (String) -> Bool

    init<Value: RawRepresentable & Sendable>(_ option: Option<Value>, _ label: Text, _ items: [(Value, Text)]) where Value.RawValue == String {
        key = option.key
        fallback = option.fallback.rawValue
        self.label = label
        self.items = items.map { Item(raw: $0.rawValue, name: $1) }
        accepts = { raw in Value(rawValue: raw).map(option.accepts) ?? false }
    }

    func shown(_ defaults: UserDefaults) -> String {
        guard let raw = defaults.string(forKey: key), accepts(raw) else { return fallback }
        return raw
    }

    func write(_ raw: String, to defaults: UserDefaults) { defaults.set(raw, forKey: key) }
}

enum OptionRow: Identifiable {
    case toggle(ToggleRow)
    case slider(SliderRow)
    case choice(ChoiceRow)

    var id: String { key }

    var item: SettingsItem? {
        switch self {
        case .toggle(let row): row.item
        case .slider(let row): row.item
        case .choice(let row): row.item
        }
    }

    var enabledWhile: Option<Bool>? {
        switch self {
        case .toggle(let row): row.enabledWhile
        case .slider(let row): row.enabledWhile
        case .choice: nil
        }
    }

    func isEnabled(_ defaults: UserDefaults) -> Bool { enabledWhile?.read(defaults) ?? true }

    var key: String {
        switch self {
        case .toggle(let row): row.option.key
        case .slider(let row): row.option.key
        case .choice(let row): row.key
        }
    }
}

extension OptionRow {
    static func toggle(item: SettingsItem, _ option: Option<Bool>, _ label: Text, inverted: Bool = false, enabledWhile: Option<Bool>? = nil) -> OptionRow {
        .toggle(ToggleRow(option: option, label: label, inverted: inverted, item: item, enabledWhile: enabledWhile))
    }

    static func slider(item: SettingsItem, _ option: Option<Double>, _ label: Text, in range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String, enabledWhile: Option<Bool>? = nil) -> OptionRow {
        .slider(SliderRow(option: option, label: label, range: range, step: step, format: format, item: item, enabledWhile: enabledWhile))
    }

    static func choice<Value: RawRepresentable & Sendable>(item: SettingsItem, _ option: Option<Value>, _ label: Text, _ items: [(Value, Text)]) -> OptionRow where Value.RawValue == String {
        var row = ChoiceRow(option, label, items)
        row.item = item
        return .choice(row)
    }
}

nonisolated enum SliderFormat {
    static func decimals(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) }

    static func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }

    static func percent(_ value: Double) -> String { (value / 100).formatted(.percent.precision(.fractionLength(0))) }

    static func seconds(_ value: Double) -> String {
        Duration.seconds(value).formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 2)))
    }
}

struct OptionSection {
    var header: Text?
    let rows: [OptionRow]
}

struct OptionForm: View {
    let sections: [OptionSection]
    let defaults: UserDefaults

    var body: some View {
        Form {
            ForEach(sections.indices, id: \.self) { index in
                if let header = sections[index].header {
                    Section { rows(sections[index]) } header: { header }
                } else {
                    Section { rows(sections[index]) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func rows(_ section: OptionSection) -> some View {
        ForEach(section.rows) { OptionRowView(row: $0, defaults: defaults) }
    }
}

struct OptionRowView: View {
    let row: OptionRow
    let defaults: UserDefaults

    var body: some View {
        Group {
            if let gate = row.enabledWhile {
                GatedRowView(gate: gate, row: row, defaults: defaults) { content }
            } else {
                content
            }
        }
        .settingsAnchor(row.item)
    }

    @ViewBuilder private var content: some View {
        switch row {
        case .toggle(let row): ToggleRowView(row: row, defaults: defaults)
        case .slider(let row): SliderRowView(row: row, defaults: defaults)
        case .choice(let row): ChoiceRowView(row: row, defaults: defaults)
        }
    }
}

private struct GatedRowView<Content: View>: View {
    let row: OptionRow
    let defaults: UserDefaults
    let content: Content
    @AppStorage private var stored: Bool

    init(gate: Option<Bool>, row: OptionRow, defaults: UserDefaults, @ViewBuilder content: () -> Content) {
        self.row = row
        self.defaults = defaults
        self.content = content()
        _stored = AppStorage(wrappedValue: gate.fallback, gate.key, store: defaults)
    }

    var body: some View {
        let _ = stored
        content.disabled(!row.isEnabled(defaults))
    }
}

private struct ToggleRowView: View {
    let row: ToggleRow
    let defaults: UserDefaults
    @AppStorage private var stored: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(row: ToggleRow, defaults: UserDefaults) {
        self.row = row
        self.defaults = defaults
        _stored = AppStorage(wrappedValue: row.option.fallback, row.option.key, store: defaults)
    }

    var body: some View {
        let _ = stored
        Toggle(isOn: Binding(get: { row.shown(defaults) }, set: { row.write($0, to: defaults) })) {
            row.label.foregroundStyle(isEnabled ? .primary : .tertiary)
        }
        .toggleStyle(.switch)
    }
}

private struct SliderRowView: View {
    let row: SliderRow
    let defaults: UserDefaults
    @AppStorage private var stored: Double
    @Environment(\.isEnabled) private var isEnabled

    init(row: SliderRow, defaults: UserDefaults) {
        self.row = row
        self.defaults = defaults
        _stored = AppStorage(wrappedValue: row.option.fallback, row.option.key, store: defaults)
    }

    var body: some View {
        let _ = stored
        let value = row.shown(defaults)
        let text = row.format(value)
        LabeledContent {
            HStack(spacing: SettingsWindow.Metrics.sliderGap) {
                Slider(value: Binding(get: { value }, set: { row.write($0, to: defaults) }), in: row.range, step: row.step) { row.label }
                    .labelsHidden()
                    .frame(width: SettingsWindow.Metrics.sliderTrack)
                    .accessibilityValue(Text(verbatim: text))
                Text(verbatim: text)
                    .foregroundStyle(isEnabled ? .secondary : .tertiary)
                    .monospacedDigit()
                    .frame(width: SettingsWindow.Metrics.sliderValue, alignment: .trailing)
            }
        } label: { row.label.foregroundStyle(isEnabled ? .primary : .tertiary) }
    }
}

private struct ChoiceRowView: View {
    let row: ChoiceRow
    let defaults: UserDefaults
    @AppStorage private var stored: String

    init(row: ChoiceRow, defaults: UserDefaults) {
        self.row = row
        self.defaults = defaults
        _stored = AppStorage(wrappedValue: row.fallback, row.key, store: defaults)
    }

    var body: some View {
        let _ = stored
        Picker(selection: Binding(get: { row.shown(defaults) }, set: { row.write($0, to: defaults) })) {
            ForEach(row.items, id: \.raw) { $0.name.tag($0.raw) }
        } label: { row.label }
    }
}
