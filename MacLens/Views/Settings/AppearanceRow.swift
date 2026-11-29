import AppKit
import Foundation
import SwiftUI

enum AppearanceMode: String, CaseIterable, Sendable {
    case system, light, dark

    static let option = Option<AppearanceMode>("appearance", .system)

    var name: Text {
        switch self {
        case .system: Text("System", tableName: "Settings")
        case .light: Text("Light", tableName: "Settings")
        case .dark: Text("Dark", tableName: "Settings")
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    static func applyToApp(_ appearance: NSAppearance?) { NSApplication.shared.appearance = appearance }

    static func applyStored(from defaults: UserDefaults, apply: (NSAppearance?) -> Void = { AppearanceMode.applyToApp($0) }) {
        apply(option.read(defaults).appearance)
    }
}

struct AppearanceRow: View {
    let defaults: UserDefaults
    let apply: (NSAppearance?) -> Void
    @State private var mode: AppearanceMode

    init(defaults: UserDefaults, apply: @escaping (NSAppearance?) -> Void = { AppearanceMode.applyToApp($0) }) {
        self.defaults = defaults
        self.apply = apply
        _mode = State(initialValue: AppearanceMode.option.read(defaults))
    }

    var body: some View {
        Picker(selection: Binding(get: { mode }, set: { choose($0) })) {
            ForEach(AppearanceMode.allCases, id: \.self) { $0.name.tag($0) }
        } label: {
            Text("Appearance", tableName: "Settings")
        }
        .pickerStyle(.segmented)
    }

    private func choose(_ new: AppearanceMode) {
        mode = new
        defaults.set(new.rawValue, forKey: AppearanceMode.option.key)
        apply(new.appearance)
    }
}
