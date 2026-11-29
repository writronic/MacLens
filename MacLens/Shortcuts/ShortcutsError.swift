import Foundation

nonisolated enum ShortcutsError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case cannotOpen(String, reason: String? = nil)
    case cannotWrite(String)
    case cannotEdit(String, reason: String? = nil)
    case cannotSetDesktop(reason: String? = nil)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .cannotOpen(let name, let reason): Self.adding(reason, to: LocalizedStringResource("MacLens can’t open “\(name)”."))
        case .cannotWrite(let format): LocalizedStringResource("This Mac can’t write \(format) files.", table: "Shortcuts")
        case .cannotEdit(let name, let reason): Self.adding(reason, to: LocalizedStringResource("MacLens can’t edit “\(name)”.", table: "Shortcuts"))
        case .cannotSetDesktop(let reason): Self.adding(reason, to: LocalizedStringResource("MacLens can’t set the desktop picture.", table: "DesktopPicture"))
        }
    }

    var errorDescription: String? { String(localized: localizedStringResource) }

    private static func adding(_ reason: String?, to sentence: LocalizedStringResource) -> LocalizedStringResource {
        guard let reason else { return sentence }
        return LocalizedStringResource("\(String(localized: sentence)) \(reason)", table: "Shortcuts")
    }
}
