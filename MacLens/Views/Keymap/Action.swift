import SwiftUI

nonisolated protocol ActionKey: RawRepresentable<String>, CaseIterable, Sendable {
    var builtIn: [Trigger] { get }
    var inMenu: Bool { get }
    var title: String { get }
    var group: ActionGroup { get }
}

nonisolated enum ActionGroup: CaseIterable, Sendable {
    case file, edit, view, go, tools, window, app

    var title: String {
        switch self {
        case .file: String(localized: "File", table: "Settings")
        case .edit: String(localized: "Edit", table: "Settings")
        case .view: String(localized: "View", table: "Settings")
        case .go: String(localized: "Go", table: "Folders")
        case .tools: String(localized: "Tools", table: "ViewTools")
        case .window: String(localized: "Window", table: "Settings")
        case .app: String(localized: "MacLens")
        }
    }
}

nonisolated struct Action: RawRepresentable, Hashable, CaseIterable, Sendable {
    static let allCases: [Action] = [
        appActions,
        zoomActions,
        folderActions,
        scrollActions,
        viewToolsActions,
        fileActions,
        galleryActions,
        inspectorActions,
        playbackActions,
        printActions,
        editActions,
        archivesActions,
        windowsActions,
    ].flatMap(\.self)

    let rawValue: String
    private let key: any ActionKey

    init(_ key: some ActionKey) {
        rawValue = key.rawValue
        self.key = key
    }

    init?(rawValue: String) {
        guard let action = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = action
    }

    var builtIn: [Trigger] { key.builtIn }

    var inMenu: Bool { key.inMenu }

    var title: String { key.title }

    var group: ActionGroup { key.group }

    var isMenuOnly: Bool {
        [.settings, .newWindow, .newTab, .fitWindowToPicture, .centerWindow, .floatOnTop, .closeWindow].contains(self)
    }

    var isAvailable: Bool {
        switch self {
        case .centerWindow: !Availability.systemCentersWindows
        case .closeWindow: !Availability.systemClosesTabGroups
        default: true
        }
    }

    static func == (lhs: Action, rhs: Action) -> Bool { lhs.rawValue == rhs.rawValue }

    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
}

nonisolated enum AppAction: String, ActionKey {
    case open, settings

    var builtIn: [Trigger] {
        switch self {
        case .open: [.key("o", .command)]
        case .settings: [.key(",", .command)]
        }
    }

    var inMenu: Bool {
        switch self {
        case .open, .settings: true
        }
    }

    var title: String {
        switch self {
        case .open: String(localized: "Open…")
        case .settings: String(localized: "Settings…", table: "Settings")
        }
    }

    var group: ActionGroup {
        switch self {
        case .open: .file
        case .settings: .app
        }
    }
}

nonisolated extension Action {
    static let appActions: [Action] = AppAction.allCases.map { Action($0) }
    static let open = Action(AppAction.open)
    static let settings = Action(AppAction.settings)
}
