import SwiftUI

nonisolated enum FolderAction: String, ActionKey {
    case next, previous, first, last, next10, previous10, next100, previous100, nextFolder, previousFolder, back, forward, find, goToFolder, randomItem, goToItem

    var builtIn: [Trigger] {
        switch self {
        case .next: [.key(KeyEquivalent.rightArrow.character, []), .key(KeyEquivalent.downArrow.character, [])]
        case .previous: [.key(KeyEquivalent.leftArrow.character, []), .key(KeyEquivalent.upArrow.character, [])]
        case .first: [.key(KeyEquivalent.home.character, []), .key(KeyEquivalent.leftArrow.character, .command)]
        case .last: [.key(KeyEquivalent.end.character, []), .key(KeyEquivalent.rightArrow.character, .command)]
        case .next10: [.key(KeyEquivalent.rightArrow.character, .option)]
        case .previous10: [.key(KeyEquivalent.leftArrow.character, .option)]
        case .next100, .previous100, .randomItem: []
        case .nextFolder: [.key(KeyEquivalent.rightArrow.character, [.shift, .command])]
        case .previousFolder: [.key(KeyEquivalent.leftArrow.character, [.shift, .command])]
        case .back: [.key("[", .command), .mouse(.button4, [])]
        case .forward: [.key("]", .command), .mouse(.button5, [])]
        case .find: [.key("f", .command)]
        case .goToFolder: [.key("g", [.command, .shift])]
        case .goToItem: [.key("g", [.option, .command])]
        }
    }

    var inMenu: Bool {
        switch self {
        case .first, .last, .next10, .previous10, .nextFolder, .previousFolder, .back, .forward, .find, .goToFolder, .randomItem, .goToItem: true
        case .next, .previous, .next100, .previous100: false
        }
    }

    var title: String {
        switch self {
        case .next: String(localized: "Next Item", table: "ViewTools")
        case .previous: String(localized: "Previous Item", table: "ViewTools")
        case .first: String(localized: "First Item", table: "ViewTools")
        case .last: String(localized: "Last Item", table: "ViewTools")
        case .next10: String(localized: "Next 10 Items", table: "Folders")
        case .previous10: String(localized: "Previous 10 Items", table: "Folders")
        case .next100: String(localized: "Next 100 Items", table: "Folders")
        case .previous100: String(localized: "Previous 100 Items", table: "Folders")
        case .nextFolder: String(localized: "Next Folder", table: "Folders")
        case .previousFolder: String(localized: "Previous Folder", table: "Folders")
        case .back: String(localized: "Back", table: "Folders")
        case .forward: String(localized: "Forward", table: "Folders")
        case .find: String(localized: "Find…", table: "Folders")
        case .goToFolder: String(localized: "Go to Folder…", table: "Folders")
        case .randomItem: String(localized: "Random Item", table: "Folders")
        case .goToItem: String(localized: "Go to Item…", table: "Folders")
        }
    }

    var group: ActionGroup {
        switch self {
        case .find: .edit
        case .next, .previous, .first, .last, .next10, .previous10, .next100, .previous100, .nextFolder, .previousFolder, .back, .forward, .goToFolder, .randomItem, .goToItem: .go
        }
    }
}

nonisolated extension Action {
    static let folderActions: [Action] = FolderAction.allCases.map { Action($0) }
    static let next = Action(FolderAction.next)
    static let previous = Action(FolderAction.previous)
    static let first = Action(FolderAction.first)
    static let last = Action(FolderAction.last)
    static let next10 = Action(FolderAction.next10)
    static let previous10 = Action(FolderAction.previous10)
    static let next100 = Action(FolderAction.next100)
    static let previous100 = Action(FolderAction.previous100)
    static let nextFolder = Action(FolderAction.nextFolder)
    static let previousFolder = Action(FolderAction.previousFolder)
    static let back = Action(FolderAction.back)
    static let forward = Action(FolderAction.forward)
    static let find = Action(FolderAction.find)
    static let goToFolder = Action(FolderAction.goToFolder)
    static let randomItem = Action(FolderAction.randomItem)
    static let goToItem = Action(FolderAction.goToItem)
}
