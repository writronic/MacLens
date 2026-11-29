import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Sendable {
    case system, en, tr, de, fr, es, ru, nl, ja, zhHans = "zh-Hans", ar, pl

    static let option = Option<AppLanguage>("appLanguage", .system)
    static let appleKey = "AppleLanguages"

    var name: Text {
        switch self {
        case .system: Text("System Default", tableName: "Settings")
        case .en: Text(verbatim: "English")
        case .tr: Text(verbatim: "Türkçe")
        case .de: Text(verbatim: "Deutsch")
        case .fr: Text(verbatim: "Français")
        case .es: Text(verbatim: "Español")
        case .ru: Text(verbatim: "Русский")
        case .nl: Text(verbatim: "Nederlands")
        case .ja: Text(verbatim: "日本語")
        case .zhHans: Text(verbatim: "简体中文")
        case .ar: Text(verbatim: "العربية")
        case .pl: Text(verbatim: "Polski")
        }
    }

    static func pick(_ language: AppLanguage, in defaults: UserDefaults, launched: AppLanguage) -> Bool {
        defaults.set(language.rawValue, forKey: option.key)
        if language == .system {
            defaults.removeObject(forKey: appleKey)
        } else {
            defaults.set([language.rawValue], forKey: appleKey)
        }
        return language != launched
    }
}

struct LanguageRow: View {
    let defaults: UserDefaults
    let launched: AppLanguage
    let reopen: @MainActor () throws -> Void
    @State private var selection: AppLanguage
    @State private var asking = false
    @State private var failed = false

    init(defaults: UserDefaults, launched: AppLanguage, reopen: @escaping @MainActor () throws -> Void) {
        self.defaults = defaults
        self.launched = launched
        self.reopen = reopen
        _selection = State(initialValue: AppLanguage.option.read(defaults))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(selection: Binding(get: { selection }, set: { choose($0) })) {
                ForEach(AppLanguage.allCases, id: \.self) { $0.name.tag($0) }
            } label: {
                Text("Language", tableName: "Settings")
            }
            if selection != launched {
                Text("The language change will take effect after restarting MacLens.", tableName: "Settings")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if failed {
                ErrorLine(Text("MacLens could not reopen. The settings are saved and take effect when you quit and reopen MacLens.", tableName: "Settings"))
            }
        }
        .alert(Text("Restart MacLens?", tableName: "Settings"), isPresented: $asking) {
            Button { restart() } label: { Text("Restart Now", tableName: "Settings") }
            Button(role: .cancel) {} label: { Text("Later", tableName: "Settings") }
        } message: {
            Text("The language change will take effect after restarting MacLens.", tableName: "Settings")
        }
    }

    private func choose(_ new: AppLanguage) {
        selection = new
        asking = AppLanguage.pick(new, in: defaults, launched: launched)
    }

    private func restart() {
        failed = Relaunch.failed(reopen)
    }
}
