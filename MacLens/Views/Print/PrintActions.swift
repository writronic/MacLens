import SwiftUI

nonisolated enum PrintAction: String, ActionKey {
    case printPicture

    var builtIn: [Trigger] { [.key("p", .command)] }

    var inMenu: Bool { true }

    var title: String { String(localized: "Print…", table: "Print") }

    var group: ActionGroup { .file }
}

nonisolated extension Action {
    static let printActions: [Action] = PrintAction.allCases.map { Action($0) }
    static let printPicture = Action(PrintAction.printPicture)
}
