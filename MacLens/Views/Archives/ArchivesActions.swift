import SwiftUI

nonisolated enum ArchivesAction: String, ActionKey {
    case nextArchive, previousArchive

    var builtIn: [Trigger] {
        switch self {
        case .nextArchive: [.key(KeyEquivalent.rightArrow.character, [.control, .command])]
        case .previousArchive: [.key(KeyEquivalent.leftArrow.character, [.control, .command])]
        }
    }

    var inMenu: Bool { true }

    var title: String {
        switch self {
        case .nextArchive: String(localized: "Next Archive", table: "Archives")
        case .previousArchive: String(localized: "Previous Archive", table: "Archives")
        }
    }

    var group: ActionGroup { .go }
}

nonisolated extension Action {
    static let archivesActions: [Action] = ArchivesAction.allCases.map { Action($0) }
    static let nextArchive = Action(ArchivesAction.nextArchive)
    static let previousArchive = Action(ArchivesAction.previousArchive)
}
