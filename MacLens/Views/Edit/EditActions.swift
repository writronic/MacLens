import Foundation
import SwiftUI

nonisolated enum EditAction: String, ActionKey {
    case save, saveAs, export, adjustColor, crop

    var builtIn: [Trigger] {
        switch self {
        case .save: [.key("s", .command)]
        case .saveAs: [.key("s", [.command, .shift, .option])]
        case .export: []
        case .adjustColor: [.key("e", [.command, .shift])]
        case .crop: [.key("k", .command)]
        }
    }

    var inMenu: Bool {
        switch self {
        case .save, .saveAs, .export, .adjustColor, .crop: true
        }
    }

    var title: String {
        switch self {
        case .save: String(localized: "Save", table: "Edit")
        case .saveAs: String(localized: "Save As…", table: "Edit")
        case .export: String(localized: "Export…", table: "Edit")
        case .adjustColor: String(localized: "Adjust Color…", table: "Edit")
        case .crop: String(localized: "Crop", table: "Edit")
        }
    }

    var group: ActionGroup {
        self == .adjustColor || self == .crop ? .tools : .file
    }
}

nonisolated extension Action {
    static let editActions: [Action] = EditAction.allCases.map { Action($0) }
    static let save = Action(EditAction.save)
    static let saveAs = Action(EditAction.saveAs)
    static let export = Action(EditAction.export)
    static let adjustColor = Action(EditAction.adjustColor)
    static let crop = Action(EditAction.crop)
}
