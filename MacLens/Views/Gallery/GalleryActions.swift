import SwiftUI

nonisolated enum GalleryAction: String, ActionKey {
    case hideSidebar, thumbnails, contactSheet

    var builtIn: [Trigger] {
        switch self {
        case .hideSidebar: [.key("1", [.option, .command])]
        case .thumbnails: [.key("2", [.option, .command])]
        case .contactSheet: [.key("6", [.option, .command])]
        }
    }

    var inMenu: Bool {
        switch self {
        case .hideSidebar, .thumbnails, .contactSheet: true
        }
    }

    var title: String {
        switch self {
        case .hideSidebar: String(localized: "Hide Sidebar", table: "Gallery")
        case .thumbnails: String(localized: "Thumbnails", table: "Gallery")
        case .contactSheet: String(localized: "Contact Sheet", table: "Settings")
        }
    }

    var group: ActionGroup {
        .view
    }
}

nonisolated extension Action {
    static let galleryActions: [Action] = GalleryAction.allCases.map { Action($0) }
    static let hideSidebar = Action(GalleryAction.hideSidebar)
    static let thumbnails = Action(GalleryAction.thumbnails)
    static let contactSheet = Action(GalleryAction.contactSheet)
}
