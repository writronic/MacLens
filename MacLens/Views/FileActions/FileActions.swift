import SwiftUI

nonisolated enum FileAction: String, ActionKey {
    case showInFinder, moveToTrash, deleteImmediately, trashWithDelete, rename, duplicate
    case cut, copy, paste, selectAll, copyImage, copyPathname
    case stopDownload
    case favorite1, favorite2, favorite3, favorite4, favorite5, favorite6, favorite7, favorite8, favorite9, favorite10

    static let favorites: [FileAction] = [
        .favorite1, .favorite2, .favorite3, .favorite4, .favorite5, .favorite6, .favorite7, .favorite8, .favorite9, .favorite10,
    ]

    var slot: Int? { Self.favorites.firstIndex(of: self).map { $0 + 1 } }

    var builtIn: [Trigger] {
        switch self {
        case .showInFinder: [.key("r", [.option, .command])]
        case .moveToTrash: [.key(KeyEquivalent.delete.character, .command)]
        case .deleteImmediately: [.key(KeyEquivalent.delete.character, [.option, .command])]
        case .trashWithDelete: [.key(KeyEquivalent.delete.character, [])]
        case .rename: [.key("r", [.shift, .command])]
        case .duplicate: [.key("s", [.shift, .command])]
        case .cut: [.key("x", .command)]
        case .copy: [.key("c", .command)]
        case .paste: [.key("v", .command)]
        case .selectAll: [.key("a", .command)]
        case .copyImage: [.key("c", [.shift, .command])]
        case .copyPathname: [.key("c", [.option, .command])]
        case .stopDownload: [.key(".", .command)]
        case .favorite1, .favorite2, .favorite3, .favorite4, .favorite5, .favorite6, .favorite7, .favorite8, .favorite9, .favorite10:
            [.key(Character(String((slot ?? 0) % 10)), [.control, .command])]
        }
    }

    var inMenu: Bool {
        switch self {
        case .trashWithDelete: false
        default: true
        }
    }
}

nonisolated extension FileAction {
    var title: String {
        switch self {
        case .showInFinder: String(localized: "Show in Finder", table: "FileActions")
        case .moveToTrash: String(localized: "Move to Trash", table: "FileActions")
        case .deleteImmediately: String(localized: "Delete Immediately…", table: "FileActions")
        case .trashWithDelete: String(localized: "Delete", table: "FileActions")
        case .rename: String(localized: "Rename…", table: "FileActions")
        case .duplicate: String(localized: "Duplicate", table: "FileActions")
        case .cut: String(localized: "Cut", table: "FileActions")
        case .copy: String(localized: "Copy", table: "FileActions")
        case .paste: String(localized: "Paste", table: "FileActions")
        case .selectAll: String(localized: "Select All", table: "FileActions")
        case .copyImage: String(localized: "Copy Image", table: "FileActions")
        case .copyPathname: String(localized: "Copy as Pathname", table: "FileActions")
        case .stopDownload: String(localized: "Stop Downloading", table: "FileActions")
        default: "\(String(localized: "Favorites", table: "FileActions")) \(slot ?? 0)"
        }
    }

    var group: ActionGroup {
        switch self {
        case .showInFinder, .rename, .duplicate, .stopDownload: .file
        case .favorite1, .favorite2, .favorite3, .favorite4, .favorite5, .favorite6, .favorite7, .favorite8, .favorite9, .favorite10: .go
        case .moveToTrash, .deleteImmediately, .trashWithDelete, .cut, .copy, .paste, .selectAll, .copyImage, .copyPathname: .edit
        }
    }
}

nonisolated extension Action {
    static let fileActions: [Action] = FileAction.allCases.map { Action($0) }
    static let showInFinder = Action(FileAction.showInFinder)
    static let moveToTrash = Action(FileAction.moveToTrash)
    static let deleteImmediately = Action(FileAction.deleteImmediately)
    static let trashWithDelete = Action(FileAction.trashWithDelete)
    static let rename = Action(FileAction.rename)
    static let duplicate = Action(FileAction.duplicate)
    static let cut = Action(FileAction.cut)
    static let copy = Action(FileAction.copy)
    static let paste = Action(FileAction.paste)
    static let selectAll = Action(FileAction.selectAll)
    static let copyImage = Action(FileAction.copyImage)
    static let copyPathname = Action(FileAction.copyPathname)
    static let stopDownload = Action(FileAction.stopDownload)

    static func favorite(_ slot: Int) -> Action { Action(FileAction.favorites[slot - 1]) }
}
